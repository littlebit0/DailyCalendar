import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kakao_flutter_sdk_share/kakao_flutter_sdk_share.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/friends_api.dart';
import 'friends_service.dart';

/// The Kakao native app key. The same key goes into `ios/Flutter/Kakao.xcconfig`
/// and `android/gradle.properties`, so that a tapped button opens Daily.
const _kakaoAppKey = String.fromEnvironment('DAILY_KAKAO_APP_KEY');

final _invite = RegExp(
  r'(?:/invite#|://invite/|://kakaolink\?(?:.*&)?invite=)([\w-]{22})(?![\w-])',
);

/// The token of an invitation in [text]: the link itself, a message around it,
/// or what opened the app. Null when there is none.
String? inviteTokenIn(String text) => _invite.firstMatch(text)?.group(1);

/// The links that open the app, starting with the one that launched it.
final openedLinksProvider = Provider<Stream<String>>(
  (_) => AppLinks().stringLinkStream,
);

/// The invitation the user opened, until it was used or refused. It waits here
/// while they still have to sign in.
final pendingInviteProvider = NotifierProvider<PendingInvite, String?>(
  PendingInvite.new,
);

class PendingInvite extends Notifier<String?> {
  @override
  String? build() {
    if (ref.watch(friendsServiceProvider) == null) return null;
    final links = ref.watch(openedLinksProvider).listen((link) {
      final token = inviteTokenIn(link);
      if (token != null) state = token;
    });
    ref.onDispose(links.cancel);
    return null;
  }

  /// Opening the same invitation again has to open the friend page again.
  @override
  bool updateShouldNotify(String? previous, String? next) => true;

  void finish(String token) {
    if (state == token) state = null;
  }
}

bool get _phone =>
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.android;

bool get canInviteByKakao => _kakaoAppKey.isNotEmpty && _phone;

bool get canInviteByMessage =>
    _phone || defaultTargetPlatform == TargetPlatform.macOS;

/// A KakaoTalk message with a button that opens Daily.
@visibleForTesting
TextTemplate kakaoInvite(
  FriendInvite invite, {
  required String text,
  required String button,
}) {
  final link = Link(
    // Where the app cannot be opened, such as KakaoTalk on a computer.
    webUrl: invite.link,
    mobileWebUrl: invite.link,
    androidExecutionParams: {'invite': invite.token},
    iosExecutionParams: {'invite': invite.token},
  );
  return TextTemplate(
    text: text,
    link: link,
    buttons: [Button(title: button, link: link)],
  );
}

Future<void> inviteByKakao(
  FriendInvite invite, {
  required String text,
  required String button,
}) => _send(() async {
  await KakaoSdk.init(nativeAppKey: _kakaoAppKey);
  final template = kakaoInvite(invite, text: text, button: button);
  if (await ShareClient.instance.isKakaoTalkSharingAvailable()) {
    await ShareClient.instance.shareDefault(template: template);
  } else {
    await _open(
      await WebSharerClient.instance.makeDefaultUrl(template: template),
    );
  }
});

/// Opens the message app with [text] written; the user picks who gets it.
Future<void> inviteByMessage(String text) {
  final separator = defaultTargetPlatform == TargetPlatform.android ? '?' : '&';
  final uri = Uri.parse('sms:${separator}body=${Uri.encodeComponent(text)}');
  return _send(() => _open(uri));
}

/// Whatever goes wrong here, copying the link still works.
Future<void> _send(Future<void> Function() send) async {
  try {
    await send();
  } on Object {
    throw const FriendsException(FriendsException.inviteNotSent);
  }
}

Future<void> _open(Uri uri) async {
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    throw StateError('nothing opens ${uri.scheme}');
  }
}
