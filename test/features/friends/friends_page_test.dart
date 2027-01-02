import 'dart:async';

import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/friends/application/friends_service.dart';
import 'package:daily/features/friends/application/invites.dart';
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

  final opened = StreamController<String>.broadcast();
  tearDownAll(opened.close);

  Future<void> open(
    WidgetTester tester, {
    bool account = true,
    String? name,
    bool embedded = false,
  }) async {
    if (account) {
      await tester.runAsync(
        () => settings.saveGoogleAccount(
          GoogleAccount(email: 'a@example.com', displayName: name),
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
        overrides: [
          friendsServiceProvider.overrideWithValue(service),
          openedLinksProvider.overrideWithValue(opened.stream),
        ],
        child: MaterialApp(
          locale: const Locale('ko'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: FriendsPage(embedded: embedded),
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

  testWidgets(
    'without an account name, enter one, ask a friend, take it back',
    (tester) async {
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

      await tap(tester, find.byKey(const ValueKey('friends-set-name')));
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
      await tap(tester, find.text('추가'));
      expect(find.textContaining('친구 코드를 찾을 수 없어요'), findsOneWidget);

      await tap(tester, find.byKey(const ValueKey('friends-add')));
      await tester.enterText(find.byType(TextField), 'FRNDC23456');
      await tester.pump();
      await tap(tester, find.text('추가'));
      expect(find.text('zoe 이름'), findsOneWidget);

      await tap(tester, find.byKey(const ValueKey('friends-cancel-zoe')));
      expect(find.text('zoe 이름'), findsNothing);
    },
  );

  testWidgets('the account name is used, without asking', (tester) async {
    await open(tester, name: '김하늘');
    await signIn(tester);
    expect(server.nickname, '김하늘');
    expect(find.text('김하늘'), findsOneWidget);
    expect(find.byKey(const ValueKey('friends-set-name')), findsNothing);
    await tap(tester, find.byKey(const ValueKey('friends-name')));
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('a name from before follows the account name', (tester) async {
    await open(tester);
    await signIn(tester);
    server.nickname = '예전 닉네임';
    await tester.runAsync(
      () => settings.saveGoogleAccount(
        const GoogleAccount(email: 'a@example.com', displayName: '김  하늘'),
      ),
    );
    await tap(tester, find.byTooltip('새로고침'));
    expect(server.nickname, '김 하늘');
    expect(find.text('김 하늘'), findsOneWidget);
    server.requests.clear();
    await tap(tester, find.byTooltip('새로고침'));
    expect(server.requests, isNot(contains('PUT /v1/me')));
  });

  testWidgets('a refused account name can be replaced', (tester) async {
    await open(tester, name: '가' * 51);
    await signIn(tester);
    await tap(tester, find.byKey(const ValueKey('friends-set-name')));
    await tester.enterText(find.byType(TextField), '하늘');
    await tester.pump();
    await tap(tester, find.text('저장'));
    expect(find.text('하늘'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('friends-name')));
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('an opened invitation makes friends right after the sign-in', (
    tester,
  ) async {
    await open(tester, name: '김하늘');
    opened.add('dailycalendar://invite/${FakeFriendServer.invite}');
    await tester.pumpAndSettle();
    expect(find.textContaining('친구의 초대를 받았어요'), findsOneWidget);
    await signIn(tester);
    expect(server.friends, ['ivy']);
    expect(find.text('ivy 이름님과 친구가 되었어요.'), findsOneWidget);
    await tap(tester, find.byTooltip('새로고침'));
    expect(
      server.requests.where((r) => r == 'POST /v1/invites/accept'),
      hasLength(1),
    );
  });

  testWidgets('copy an invitation', (tester) async {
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
    await open(tester, name: '김하늘');
    await signIn(tester);
    await tap(tester, find.byKey(const ValueKey('friends-invite')));
    // This build has no Kakao app key.
    expect(find.text('카카오톡으로 보내기'), findsNothing);
    expect(find.text('문자 메시지로 보내기'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('friends-invite-link')));
    expect(copied, 'https://friends.test/invite#mymymymymymymymymymy-_');
  });

  testWidgets('accept, decline, and remove', (tester) async {
    server
      ..nickname = '하늘'
      ..incoming.addAll(['amy', 'bob', 'cat']);
    await open(tester);
    await signIn(tester);

    await tap(tester, find.byKey(const ValueKey('friends-accept-amy')));
    await tap(tester, find.byKey(const ValueKey('friends-accept-bob')));
    expect(server.friends, ['amy', 'bob']);
    expect(find.text('친구 2명'), findsOneWidget);

    await tap(tester, find.byKey(const ValueKey('friends-decline-cat')));
    expect(server.incoming, isEmpty);

    await tap(tester, find.byKey(const ValueKey('friends-menu-amy')));
    await tap(tester, find.text('친구 삭제'));
    await tap(tester, find.text('취소'));
    expect(server.friends, ['amy', 'bob']);
    await tap(tester, find.byKey(const ValueKey('friends-menu-amy')));
    await tap(tester, find.text('친구 삭제'));
    await tap(tester, find.widgetWithText(TextButton, '삭제'));
    expect(server.friends, ['bob']);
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

  testWidgets('pulling the tab down uses an invitation that failed before', (
    tester,
  ) async {
    server.nickname = '하늘';
    await open(tester, embedded: true);
    await signIn(tester);
    expect(find.byTooltip('새로고침'), findsNothing);
    server.offline = true;
    opened.add('dailycalendar://invite/${FakeFriendServer.invite}');
    await tester.pumpAndSettle();
    await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(server.friends, isEmpty);
    server.offline = false;
    await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(server.friends, ['ivy']);
  });

  testWidgets(
    'the tab has a refresh button where a mouse cannot pull',
    (tester) async {
      server.nickname = '하늘';
      await open(tester, embedded: true);
      await signIn(tester);
      server.requests.clear();
      await tap(tester, find.byTooltip('새로고침'));
      expect(server.requests, contains('GET /v1/me'));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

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
