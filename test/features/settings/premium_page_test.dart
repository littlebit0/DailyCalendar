import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/premium/premium_controller.dart';
import 'package:daily/core/premium/premium_entitlement.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/settings/presentation/lms_settings_page.dart';
import 'package:daily/features/settings/presentation/premium_page.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_premium.dart';

final _apple = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  const wallpaper = MethodChannel('daily/wallpaper');
  late FakeBilling billing;
  late FakeStore store;
  late SettingsRepository settings;
  var signedOut = false;

  setUp(() {
    signedOut = false;
    billing = FakeBilling();
    store = FakeStore();
  });

  Future<void> open(
    WidgetTester tester,
    Widget page, {
    String? account = 'a@example.com',
    String endpoint = 'https://billing.test',
    bool sells = true,
    Map<String, Object> preferences = const {},
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 2600);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = const [Locale('ko')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '4.2.0',
      buildNumber: '420',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      ...preferences,
    });
    FlutterSecureStorage.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
      digestAvailable: true,
    );
    if (account != null) {
      await settings.saveGoogleAccount(GoogleAccount(email: account));
      await settings.saveAcademicProfile(
        const AcademicProfile(
          universityId: 'institution:academyinfo:0000117',
          universityName: '상명대학교',
          schoolKind: 'fourYear',
        ),
        expectedGoogleEmail: account,
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
          notificationServiceProvider.overrideWithValue(_Notifications()),
          premiumControllerProvider.overrideWith(
            (ref) => PremiumController(
              settings: settings,
              authorizationHeaders: () async =>
                  signedOut ? null : {'Authorization': 'Bearer a'},
              endpoint: endpoint,
              httpClient: billing.client,
              store: sells ? store : null,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('ko'),
          supportedLocales: const [Locale('ko')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: page,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('a trial is offered only when both sides allow it', (
    tester,
  ) async {
    await open(tester, const PremiumPage());
    await tap(tester, find.byKey(const ValueKey('daily_premium_monthly')));
    expect(find.text('무료체험 시작하기'), findsOneWidget);
    expect(find.textContaining('달마다 자동으로 결제돼요: ₩'), findsOneWidget);
    expect(find.textContaining('24시간 전까지 해지하면'), findsOneWidget);
    expect(find.text('구매 복원'), findsOneWidget);
    expect(find.text('이용약관'), findsOneWidget);
    expect(find.text('개인정보처리방침'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: _apple);

  testWidgets('an expired Google login leads to connecting again', (
    tester,
  ) async {
    signedOut = true;
    await open(tester, const PremiumPage());
    expect(find.textContaining('네트워크를 확인한 뒤'), findsNothing);
    expect(find.text('Google Drive 연결이 끊겼어요. 다시 연결해 주세요.'), findsOneWidget);
    await tap(tester, find.text('Google 다시 연결'));
    expect(find.byType(SettingsPage), findsOneWidget);
    signedOut = false;
    Navigator.of(tester.element(find.byType(SettingsPage))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Google 다시 연결'), findsNothing);
    expect(find.text('지금 쓰는 이용권이 없어요.'), findsOneWidget);
  }, variant: _apple);

  testWidgets('without a trial the charge is today', (tester) async {
    billing.answers['Bearer a'] = entitlementJson();
    await open(tester, const PremiumPage());
    await tap(tester, find.byKey(const ValueKey('daily_premium_yearly')));
    expect(find.text('1개월 무료체험'), findsNothing);
    expect(find.text('구독하기'), findsOneWidget);
    expect(find.textContaining('오늘 결제하고'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('premium-buy')));
    await tester.pump();
    expect(store.bought.single.$1, 'daily_premium_yearly');
  }, variant: _apple);

  testWidgets('an active plan is shown instead of the plans', (tester) async {
    billing.answers['Bearer a'] = entitlementJson(
      plan: 'semester',
      expiresAt: DateTime.now()
          .add(const Duration(days: 30))
          .toUtc()
          .toIso8601String(),
    );
    await open(tester, const PremiumPage());
    expect(find.text('학기권을 쓰고 있어요.'), findsOneWidget);
    expect(find.textContaining('까지 이용할 수 있어요.'), findsOneWidget);
    expect(find.byKey(const ValueKey('premium-buy')), findsNothing);
  }, variant: _apple);

  testWidgets('nothing is sold before the server answered', (tester) async {
    billing.offline = true;
    await open(tester, const PremiumPage());
    expect(find.text('다시 시도'), findsOneWidget);
    expect(find.byKey(const ValueKey('premium-buy')), findsNothing);
    billing.offline = false;
    await tap(tester, find.text('다시 시도'));
    expect(find.byKey(const ValueKey('premium-buy')), findsOneWidget);
  }, variant: _apple);

  testWidgets('signed out it asks for a Google account', (tester) async {
    await open(tester, const PremiumPage(), account: null);
    expect(find.text('Google 계정으로 로그인해 주세요.'), findsOneWidget);
    expect(find.byKey(const ValueKey('premium-buy')), findsNothing);
    expect(billing.requests, isEmpty);
  }, variant: _apple);

  testWidgets(
    'Windows only shows the state and where to subscribe',
    (tester) async {
      billing.answers['Bearer a'] = entitlementJson(founding: true);
      await open(tester, const PremiumPage(), sells: false);
      expect(find.textContaining('이 기기에서는 구매할 수 없어요'), findsOneWidget);
      expect(find.textContaining('전부터 Daily를 써 주셔서'), findsOneWidget);
      expect(find.text('구매 복원'), findsNothing);
      expect(find.byKey(const ValueKey('premium-buy')), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('without an endpoint settings show nothing new', (tester) async {
    await open(tester, const SettingsPage(), endpoint: '');
    expect(
      find.byKey(const ValueKey('notification-settings-navigation')),
      findsOneWidget,
    );
    expect(find.text('Daily 프리미엄'), findsNothing);
  }, variant: _apple);

  testWidgets('the AI text can be turned off but not on without a pass', (
    tester,
  ) async {
    await open(
      tester,
      const SettingsPage(),
      preferences: {'aiDigestEnabled': true},
    );
    expect(find.text('Daily 프리미엄'), findsOneWidget);
    await tap(
      tester,
      find.byKey(const ValueKey('notification-settings-navigation')),
    );
    if (!settings.load().aiDigestEnabled) fail('fixture key changed');
    expect(
      // The description breaks its own lines.
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.data ?? widget.textSpan?.toPlainText() ?? '')
                .replaceAll(RegExp(r'[^가-힣]'), '')
                .startsWith('이용권이없어서'),
      ),
      findsOneWidget,
    );
    await tap(tester, find.text('AI 일정 정리'));
    expect(settings.load().aiDigestEnabled, isFalse);
    await tap(tester, find.text('AI 일정 정리'));
    expect(find.text('이용권이 필요한 기능이에요'), findsOneWidget);
    expect(settings.load().aiDigestEnabled, isFalse);
    await tap(tester, find.text('이용권 보기'));
    expect(find.byType(PremiumPage), findsOneWidget);
  }, variant: _apple);

  testWidgets('a locked LMS says so and stops only new imports', (
    tester,
  ) async {
    await open(tester, const LmsSettingsPage());
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LmsSettingsPage)),
    );
    final connect = find.byKey(const ValueKey('lms-connect'));
    bool enabled() => tester.widget<ButtonStyleButton>(connect).enabled;
    // Never confirmed: as before.
    expect(find.byKey(const ValueKey('lms-premium-locked')), findsNothing);
    expect(enabled(), isTrue);
    await container.read(premiumControllerProvider).refresh();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lms-premium-locked')), findsOneWidget);
    expect(find.textContaining('이미 가져온 일정은 그대로'), findsOneWidget);
    expect(enabled(), isFalse);
  }, variant: _apple);

  testWidgets('a locked wallpaper can still be opened', (tester) async {
    var opened = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(wallpaper, (
      call,
    ) async {
      if (call.method == 'openSettings') opened++;
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        wallpaper,
        null,
      ),
    );
    await open(
      tester,
      Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => openWallpaperSettings(context, ref),
          child: const Text('go'),
        ),
      ),
    );
    await tap(tester, find.text('go'));
    expect(opened, 1);
    final premium = ProviderScope.containerOf(
      tester.element(find.text('go')),
    ).read(premiumControllerProvider);
    await premium.refresh();
    expect(premium.allows(PremiumFeature.wallpaper), isFalse);
    await tap(tester, find.text('go'));
    expect(opened, 1);
    await tap(tester, find.text('설정 열기'));
    expect(opened, 2);
  }, variant: _apple);
}

class _Notifications implements NotificationService {
  @override
  Future<void> cancelMorningBriefing() async {}

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}
