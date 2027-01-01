import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/friends/application/friends_service.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:daily/features/friends/presentation/friends_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';
import '../../support/fake_friend_server.dart';

void main() {
  late FakeFriendServer server;
  late SettingsRepository settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    server = FakeFriendServer();
  });

  Future<void> open(WidgetTester tester, {bool account = true}) async {
    if (account) {
      await tester.runAsync(
        () => settings.saveGoogleAccount(
          const GoogleAccount(email: 'a@example.com'),
        ),
      );
    }
    final service = FriendsService(
      api: FriendsApi(
        Uri.parse('https://friends.test'),
        httpClient: server.client,
      ),
      settings: settings,
      googleAuth: FakeGoogleAuth(account ? 'a@example.com' : null),
      appleSignIn: AppleSignInService(
        settingsRepository: settings,
        targetPlatform: TargetPlatform.android,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [friendsServiceProvider.overrideWithValue(service)],
        child: const MaterialApp(
          locale: Locale('ko'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: FriendsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> signIn(WidgetTester tester) =>
      tap(tester, find.byKey(const ValueKey('friends-sign-in-google')));

  testWidgets('without an account it only says where to sign in', (
    tester,
  ) async {
    await open(tester, account: false);
    expect(find.textContaining('먼저 설정의 계정에서'), findsOneWidget);
    expect(find.byKey(const ValueKey('friends-sign-in-google')), findsNothing);
    expect(server.requests, isEmpty);
  });

  testWidgets('sign in, choose a nickname, ask a friend, take it back', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await open(tester);
    await signIn(tester);
    expect(find.byKey(const ValueKey('friends-add')), findsNothing);

    await tap(tester, find.byKey(const ValueKey('friends-set-nickname')));
    await tester.enterText(find.byType(TextField), ' 하늘 ');
    await tester.pump();
    await tap(tester, find.text('저장'));
    expect(find.text('하늘'), findsOneWidget);
    expect(find.text('ABCDE 23456'), findsOneWidget);

    await tap(tester, find.byTooltip('친구 코드 복사'));
    expect(copied, 'ABCDE23456');

    await tap(tester, find.byKey(const ValueKey('friends-add')));
    await tester.enterText(find.byType(TextField), 'WRONG');
    await tester.pump();
    await tap(tester, find.text('요청 보내기'));
    expect(find.textContaining('친구 코드를 찾을 수 없어요'), findsOneWidget);

    await tap(tester, find.byKey(const ValueKey('friends-add')));
    await tester.enterText(find.byType(TextField), 'FRNDC23456');
    await tester.pump();
    await tap(tester, find.text('요청 보내기'));
    expect(find.text('zoe 이름'), findsOneWidget);

    await tap(tester, find.byKey(const ValueKey('friends-cancel-zoe')));
    expect(find.text('zoe 이름'), findsNothing);
  });

  testWidgets('accept, decline, remove, block and unblock', (tester) async {
    server
      ..nickname = '하늘'
      ..incoming.addAll(['amy', 'bob', 'cat']);
    await open(tester);
    await signIn(tester);

    await tap(tester, find.byKey(const ValueKey('friends-accept-amy')));
    await tap(tester, find.byKey(const ValueKey('friends-accept-bob')));
    expect(server.friends, ['amy', 'bob']);
    expect(find.text('친구 2명'), findsOneWidget);

    await tap(tester, find.byKey(const ValueKey('friends-menu-cat')));
    await tap(tester, find.text('거절'));
    expect(server.incoming, isEmpty);

    await tap(tester, find.byKey(const ValueKey('friends-menu-amy')));
    await tap(tester, find.text('친구 삭제'));
    await tap(tester, find.text('취소'));
    expect(server.friends, ['amy', 'bob']);
    await tap(tester, find.byKey(const ValueKey('friends-menu-amy')));
    await tap(tester, find.text('친구 삭제'));
    await tap(tester, find.widgetWithText(TextButton, '삭제'));
    expect(server.friends, ['bob']);

    await tap(tester, find.byKey(const ValueKey('friends-menu-bob')));
    await tap(tester, find.text('차단'));
    await tap(tester, find.widgetWithText(TextButton, '차단'));
    expect(server.blocked, ['bob']);

    await tap(tester, find.byKey(const ValueKey('friends-blocked')));
    await tap(tester, find.byKey(const ValueKey('friends-unblock-bob')));
    expect(server.blocked, isEmpty);
    expect(find.text('차단한 사람이 없어요.'), findsOneWidget);
  });

  testWidgets('offline keeps the sign-in and can be tried again', (
    tester,
  ) async {
    server.nickname = '하늘';
    await open(tester);
    await signIn(tester);
    server.offline = true;
    await tap(tester, find.byTooltip('새로고침'));
    expect(find.textContaining('친구 서버에 연결하지 못했어요'), findsWidgets);
    server.offline = false;
    await tap(tester, find.byTooltip('새로고침'));
    expect(find.textContaining('친구 서버에 연결하지 못했어요'), findsNothing);
    expect(find.text('하늘'), findsOneWidget);
  });

  testWidgets('a refused session leads back to signing in', (tester) async {
    server.nickname = '하늘';
    await open(tester);
    await signIn(tester);
    server.sessions.clear();
    await tap(tester, find.byTooltip('새로고침'));
    expect(find.text('로그인이 풀렸어요. 다시 로그인해 주세요.'), findsOneWidget);
    await signIn(tester);
    expect(find.text('하늘'), findsOneWidget);
  });

  testWidgets('deleting the friend profile returns to the start', (
    tester,
  ) async {
    server.nickname = '하늘';
    await open(tester);
    await signIn(tester);
    await tap(tester, find.byKey(const ValueKey('friends-delete-profile')));
    await tap(tester, find.widgetWithText(TextButton, '삭제'));
    expect(server.profileExists, isFalse);
    expect(
      find.byKey(const ValueKey('friends-sign-in-google')),
      findsOneWidget,
    );
  });
}
