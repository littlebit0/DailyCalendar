import 'dart:async';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/auth/apple_account.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/settings/presentation/academic_profile_page.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';
import '../../support/page_button.dart';

/// The welcome screen: sign-in, consent and the first start.
void main() {
  setUpDailyApp();

  test(
    'Apple account refresh keeps saved app login marker if revoked',
    () async {
      SharedPreferences.setMockInitialValues({
        'appleUserIdentifier': 'apple-user',
        'appleEmail': 'hwi@example.com',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final appleSignInService = AppleSignInService(
        settingsRepository: settingsRepository,
        targetPlatform: TargetPlatform.iOS,
        availabilityChecker: () async => true,
        credentialStateChecker: (_) async => CredentialState.revoked,
      );

      final account = await appleSignInService.refreshCurrentAccount();

      expect(account?.email, 'hwi@example.com');
      expect(settingsRepository.appleAccount()?.email, 'hwi@example.com');
    },
  );

  test('Apple unknown auth error explains sideloaded IPA limitation', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final appleSignInService = AppleSignInService(
      settingsRepository: settingsRepository,
      targetPlatform: TargetPlatform.iOS,
      availabilityChecker: () async => true,
      credentialRequester: ({required scopes}) async {
        throw const SignInWithAppleAuthorizationException(
          code: AuthorizationErrorCode.unknown,
          message: 'unknown',
        );
      },
    );

    await expectLater(
      appleSignInService.signIn(),
      throwsA(
        isA<AppleSignInException>().having(
          (error) => error.message,
          'message',
          allOf(isNot(contains('SideStore')), contains('Google로 계속')),
        ),
      ),
    );
  });

  testWidgets('Apple sign-in restores an already linked Google session', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    await settingsRepository.saveAppleAccount(
      const AppleAccount(
        userIdentifier: 'apple-user',
        email: 'hwi@example.com',
      ),
    );
    await settingsRepository.saveGoogleAccount(
      const GoogleAccount(email: 'linked@example.com'),
    );
    final appleSignInService = AppleSignInService(
      settingsRepository: settingsRepository,
      targetPlatform: TargetPlatform.iOS,
      availabilityChecker: () async => true,
      credentialRequester: ({required scopes}) async {
        expect(scopes, contains(AppleIDAuthorizationScopes.email));
        expect(scopes, contains(AppleIDAuthorizationScopes.fullName));
        return const AuthorizationCredentialAppleID(
          userIdentifier: 'apple-user',
          givenName: 'Hwi',
          familyName: 'Kim',
          authorizationCode: 'auth-code',
          email: 'hwi@example.com',
          identityToken: 'identity-token',
          state: null,
        );
      },
    );
    final googleAuthService = FakeGoogleDriveAuthService(
      account: null,
      restoredAccount: const GoogleDriveAccount(email: 'linked@example.com'),
    );
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository();
    final driveSyncService = FakeGoogleDriveSyncService(
      authService: googleAuthService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          universityDirectoryProvider.overrideWith(
            (_) async => universityDirectory,
          ),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(googleAuthService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          appleSignInServiceProvider.overrideWithValue(appleSignInService),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openWelcomeStartPage(tester);

    expect(find.text('Apple로 계속'), findsOneWidget);

    await tester.tap(find.text('Apple로 계속'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(settingsRepository.load().onboardingCompleted, isTrue);
    expect(find.byType(AcademicProfilePage), findsOneWidget);
    await tester.tap(find.text('나중에'));
    await tester.pumpAndSettle();
    expect(settingsRepository.load().onboardingCompleted, isTrue);
    expect(settingsRepository.appleAccount()?.email, 'hwi@example.com');
    expect(
      googleAuthService.restorePreviousSignInCalls,
      greaterThanOrEqualTo(1),
    );
    expect(googleAuthService.signInCalls, 0);
    expect(driveSyncService.startListeningOnlyCalls, greaterThanOrEqualTo(1));
    expect(
      driveSyncService.syncPendingChangesNowCalls,
      greaterThanOrEqualTo(1),
    );
    expect(find.byTooltip('LLM'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'onboarding requests notification permission only after consent',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final notificationService = FakeNotification();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(notificationService),
            alarmServiceProvider.overrideWithValue(
              const UnsupportedAlarmService(),
            ),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              FakeGoogleDriveAuthService(account: null),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(notificationService.initializeCalls, 0);
      await tester.tap(find.text('계속'));
      await tester.pumpAndSettle();
      expect(find.text('익명 분석 허용'), findsOneWidget);
      expect(notificationService.initializeCalls, 0);

      await tester.tap(find.text('나중에'));
      await tester.pumpAndSettle();
      expect(find.text('Siri 단축어 추가하기'), findsOneWidget);
      expect(find.text('예: “시리야 시그널, 내일 오전 9시에 헬스장 일정 추가해줘.”'), findsOneWidget);
      expect(notificationService.initializeCalls, 0);

      await tester.tap(find.text('나중에'));
      await tester.pumpAndSettle();
      expect(find.text('일정 분류 설정'), findsOneWidget);
      final categoriesBefore = settingsRepository.load().categories;
      await tester.tap(find.text('기본 분류로 시작'));
      await tester.pumpAndSettle();
      expect(settingsRepository.load().categories, categoriesBefore);
      expect(find.text('알림 및 알람 허용'), findsOneWidget);
      expect(notificationService.initializeCalls, 0);

      await tester.tap(find.text('알림 및 알람 허용'));
      await tester.pumpAndSettle();
      expect(notificationService.initializeCalls, 1);
      expect(find.text('계정 없이 시작'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '계정 없이 시작'))
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Apple로 계속'),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Google로 계속'),
            )
            .onPressed,
        isNotNull,
      );

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final platform in <TargetPlatform>[
    TargetPlatform.android,
    TargetPlatform.windows,
  ]) {
    testWidgets(
      'new ${platform.name} onboarding does not repeat analytics consent after permission',
      (tester) async {
        tester.view.physicalSize = platform == TargetPlatform.android
            ? const Size(430, 932)
            : const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(preferences: preferences);
        final analytics = FakeProductAnalytics(consentPromptCompleted: false);
        final permissionCompleter = Completer<void>();
        final notificationService = FakeNotification(
          initializeCompleter: permissionCompleter,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settingsRepository),
              productAnalyticsProvider.overrideWithValue(analytics),
              notificationServiceProvider.overrideWithValue(
                notificationService,
              ),
              alarmServiceProvider.overrideWithValue(
                const UnsupportedAlarmService(),
              ),
              syncServiceProvider.overrideWithValue(FakeSync()),
              eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                FakeGoogleDriveAuthService(account: null),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('오늘을 더\n가볍게 정리하세요.'), findsOneWidget);
        await tester.tap(find.text('계속'));
        await tester.pumpAndSettle();
        expect(find.text('익명 분석 허용'), findsOneWidget);

        await tester.tap(find.text('나중에'));
        await tester.pumpAndSettle();
        expect(analytics.completeConsentPromptCalls, 1);
        expect(analytics.consentPromptCompleted, isTrue);
        expect(find.text('익명 분석 허용'), findsNothing);
        expect(find.text('일정 분류 설정'), findsOneWidget);
        await tester.tap(find.text('기본 분류로 시작'));
        await tester.pumpAndSettle();
        expect(find.text('알림 및 알람 허용'), findsOneWidget);

        await tester.tap(find.text('알림 및 알람 허용'));
        await tester.pump();
        expect(notificationService.initializeCalls, 1);
        expect(find.text('알림과 알람을\n준비할까요?'), findsOneWidget);
        expect(find.text('익명 분석 허용'), findsNothing);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(find.text('익명 분석 허용'), findsNothing);

        permissionCompleter.complete();
        await tester.pumpAndSettle();
        expect(find.text('계정 없이 시작'), findsOneWidget);
        expect(find.text('익명 분석 허용'), findsNothing);
        expect(analytics.completeConsentPromptCalls, 1);

        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('existing users choose analytics consent before calendar opens', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final analytics = FakeProductAnalytics(consentPromptCompleted: false);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          productAnalyticsProvider.overrideWithValue(analytics),
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(account: null),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('익명 분석 허용'), findsOneWidget);
    expect(find.byType(MonthCalendarPage), findsNothing);
    await tester.tap(find.text('나중에'));
    await tester.pumpAndSettle();

    expect(analytics.consentPromptCompleted, isTrue);
    expect(analytics.enabled, isFalse);
    expect(find.byType(MonthCalendarPage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Apple sign-in starts Daily without opening Google login', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final appleSignInService = AppleSignInService(
      settingsRepository: settingsRepository,
      targetPlatform: TargetPlatform.iOS,
      availabilityChecker: () async => true,
      credentialRequester: ({required scopes}) async {
        return const AuthorizationCredentialAppleID(
          userIdentifier: 'apple-user',
          givenName: 'Hwi',
          familyName: 'Kim',
          authorizationCode: 'auth-code',
          email: 'hwi@example.com',
          identityToken: 'identity-token',
          state: null,
        );
      },
    );
    final googleAuthService = FakeGoogleDriveAuthService(
      account: null,
      signInAccount: const GoogleDriveAccount(email: 'linked@example.com'),
    );
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository();
    final driveSyncService = FakeGoogleDriveSyncService(
      authService: googleAuthService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(googleAuthService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          appleSignInServiceProvider.overrideWithValue(appleSignInService),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openWelcomeStartPage(tester);

    await tester.tap(find.text('Apple로 계속'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(settingsRepository.appleAccount()?.email, 'hwi@example.com');
    expect(settingsRepository.load().onboardingCompleted, isTrue);
    // App startup may make a silent restoration attempt, but Apple sign-in
    // itself must never open the interactive Google authentication flow.
    expect(
      googleAuthService.restorePreviousSignInCalls,
      greaterThanOrEqualTo(1),
    );
    expect(googleAuthService.signInCalls, 0);
    expect(driveSyncService.syncPendingChangesNowCalls, 0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final settingsScreen in [false, true]) {
    testWidgets(
      'Android ${settingsScreen ? 'settings' : 'welcome'} cancellation clears busy state and retries without saving',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': settingsScreen,
        });
        FlutterSecureStorage.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(preferences: preferences);
        if (settingsScreen) {
          await settingsRepository.saveGoogleAccount(
            const GoogleAccount(email: 'existing@example.com'),
          );
        }
        final attempts = List.generate(
          3,
          (_) => Completer<GoogleDriveAccount?>(),
        );
        var attemptIndex = 0;
        final authService = FakeGoogleDriveAuthService(
          account: null,
          signInResponse: () => attempts[attemptIndex++].future,
        );
        final notificationService = FakeNotification();
        final eventRepository = FakeEventRepository();
        final driveSyncService = FakeGoogleDriveSyncService(
          authService: authService,
          eventRepository: eventRepository,
          notificationService: notificationService,
          settingsRepository: settingsRepository,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              universityDirectoryProvider.overrideWith(
                (_) async => universityDirectory,
              ),
              settingsRepositoryProvider.overrideWithValue(settingsRepository),
              notificationServiceProvider.overrideWithValue(
                notificationService,
              ),
              eventRepositoryProvider.overrideWithValue(eventRepository),
              googleDriveAuthServiceProvider.overrideWithValue(authService),
              googleDriveSyncServiceProvider.overrideWithValue(
                driveSyncService,
              ),
              syncServiceProvider.overrideWithValue(FakeSync()),
            ],
            child: settingsScreen
                ? const MaterialApp(home: SettingsPage())
                : const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        if (settingsScreen) {
          await openAccountSettings(tester);
        } else {
          await openWelcomeStartPage(tester);
        }
        final storedBefore = {
          for (final key in preferences.getKeys()) key: preferences.get(key),
        };
        final label = settingsScreen ? 'Google 다시 연결' : 'Google로 계속';
        for (var attempt = 0; attempt < 2; attempt++) {
          await tester.ensureVisible(find.text(label));
          await tester.tap(find.text(label));
          await tester.pump();
          expect(find.text('Google 연결 중'), findsOneWidget);
          expect(find.text('연결 취소'), findsNothing);
          attempts[attempt].complete(null);
          await tester.pumpAndSettle();
          expect(find.text('Google 연결 중'), findsNothing);
          expect(find.text('Google 로그인 창을 여는 중이에요.'), findsNothing);
          expect(find.textContaining('취소되었습니다'), findsNothing);
          final button = find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate(
              (widget) => widget is ButtonStyleButton,
            ),
          );
          expect(tester.widget<ButtonStyleButton>(button).onPressed, isNotNull);
          expect({
            for (final key in preferences.getKeys()) key: preferences.get(key),
          }, storedBefore);
          expect(authService.signOutCalls, 0);
          expect(driveSyncService.syncPendingChangesNowCalls, 0);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          await tester.pump();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpAndSettle();
          expect(authService.signInCalls, attempt + 1);
        }
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pump();
        authService.account = const GoogleDriveAccount(
          email: 'existing@example.com',
        );
        attempts[2].complete(authService.account);
        await tester.pumpAndSettle();
        expect(find.byType(AcademicProfilePage), findsOneWidget);
        expect(settingsRepository.load().academicProfile, isNull);
        await tester.tap(find.text('나중에'));
        await tester.pumpAndSettle();
        expect(settingsRepository.load().academicProfile, isNull);
        expect(
          settingsRepository.dailyAccount()?.googleAccount?.email,
          'existing@example.com',
        );
        expect(settingsRepository.load().onboardingCompleted, isTrue);
        expect(driveSyncService.syncPendingChangesNowCalls, greaterThan(0));
        expect(authService.signInCalls, 3);
        expect(find.text('Google 연결 중'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  for (final fails in [false, true]) {
    testWidgets(
      'first Google login opens calendar before ${fails ? 'failed' : 'slow'} restore finishes',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final settings = SettingsRepository(
          preferences: await SharedPreferences.getInstance(),
        );
        final auth = FakeGoogleDriveAuthService(
          account: null,
          signInAccount: const GoogleDriveAccount(email: 'trial@example.com'),
        );
        final notifications = FakeNotification();
        final events = FakeEventRepository();
        final pending = Completer<void>();
        final sync = FakeGoogleDriveSyncService(
          authService: auth,
          eventRepository: events,
          notificationService: notifications,
          settingsRepository: settings,
          onSyncPending: () => pending.future,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settings),
              universityDirectoryProvider.overrideWith(
                (_) async => universityDirectory,
              ),
              notificationServiceProvider.overrideWithValue(notifications),
              eventRepositoryProvider.overrideWithValue(events),
              googleDriveAuthServiceProvider.overrideWithValue(auth),
              googleDriveSyncServiceProvider.overrideWithValue(sync),
              syncServiceProvider.overrideWithValue(FakeSync()),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        await openWelcomeStartPage(tester);
        await tester.tap(find.text('Google로 계속'));
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(settings.load().onboardingCompleted, isTrue);
        expect(find.byType(MonthCalendarPage), findsOneWidget);
        expect(find.byType(AcademicProfilePage), findsNothing);
        expect(sync.syncPendingChangesNowCalls, 1);
        expect(sync.restoreAfterBackupRequests, [true]);
        expect(pending.isCompleted, isFalse);
        if (fails) {
          pending.completeError(StateError('private-restore-secret'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(MonthCalendarPage), findsOneWidget);
          expect(find.textContaining('private-restore-secret'), findsNothing);
          expect(find.byType(AcademicProfilePage), findsNothing);
        } else {
          pending.complete();
          await tester.pumpAndSettle();
          expect(find.byType(AcademicProfilePage), findsOneWidget);
          expect(sync.syncPendingChangesNowCalls, 1);
          await tester.tap(find.text('나중에'));
          await tester.pumpAndSettle();
          expect(find.byType(MonthCalendarPage), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('Google sign-in preserves the linked Apple identity', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    await settingsRepository.saveAppleAccount(
      const AppleAccount(
        userIdentifier: 'linked-apple-user',
        email: 'apple@example.com',
      ),
    );
    final authService = FakeGoogleDriveAuthService(
      account: null,
      signInAccount: const GoogleDriveAccount(
        email: 'google@example.com',
        displayName: 'Google User',
      ),
    );
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository();
    final driveSyncService = FakeGoogleDriveSyncService(
      authService: authService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          universityDirectoryProvider.overrideWith(
            (_) async => universityDirectory,
          ),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openWelcomeStartPage(tester);

    await tester.tap(find.text('Google로 계속'));
    await tester.pumpAndSettle();
    expect(find.byType(AcademicProfilePage), findsOneWidget);
    expect(settingsRepository.load().academicProfile, isNull);
    await tester.tap(find.text('나중에'));
    await tester.pumpAndSettle();
    expect(settingsRepository.load().academicProfile, isNull);

    final mergedAccount = settingsRepository.dailyAccount();
    expect(mergedAccount?.appleAccount?.userIdentifier, 'linked-apple-user');
    expect(mergedAccount?.googleAccount?.email, 'google@example.com');
    expect(settingsRepository.load().onboardingCompleted, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final restoredProfile in [false, true]) {
    testWidgets(
      'Google onboarding ${restoredProfile ? 'uses restored' : 'saves selected'} academic profile and preserves it after restart',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final settings = SettingsRepository(preferences: preferences);
        const account = GoogleDriveAccount(email: 'academic@example.com');
        final profile = AcademicProfile(
          universityId: restoredProfile
              ? 'academyinfo:0002959'
              : 'institution:academyinfo:0000117',
          universityName: '상명대학교',
          schoolKind: 'fourYear',
          campus: restoredProfile ? '천안캠퍼스' : null,
        );
        final auth = FakeGoogleDriveAuthService(
          account: null,
          signInAccount: account,
        );
        final events = FakeEventRepository();
        final notifications = FakeNotification();
        final sync = FakeGoogleDriveSyncService(
          authService: auth,
          eventRepository: events,
          notificationService: notifications,
          settingsRepository: settings,
          onSyncPending: restoredProfile
              ? () => settings.saveAcademicProfile(
                  profile,
                  expectedGoogleEmail: account.email,
                )
              : null,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settings),
              universityDirectoryProvider.overrideWith(
                (_) async => universityDirectory,
              ),
              notificationServiceProvider.overrideWithValue(notifications),
              eventRepositoryProvider.overrideWithValue(events),
              googleDriveAuthServiceProvider.overrideWithValue(auth),
              googleDriveSyncServiceProvider.overrideWithValue(sync),
              syncServiceProvider.overrideWithValue(FakeSync()),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        await openWelcomeStartPage(tester);
        await tester.tap(find.text('Google로 계속'));
        await tester.pumpAndSettle();
        expect(auth.signInCalls, 1);
        expect(sync.syncPendingChangesNowCalls, greaterThan(0));
        if (restoredProfile) {
          // Restore runs before the offer, so a profile already in Drive
          // should not force the user through school selection again.
          expect(find.byType(AcademicProfilePage), findsNothing);
        } else {
          expect(find.byType(AcademicProfilePage), findsOneWidget);
          expect(settings.load().onboardingCompleted, isTrue);
          await tester.enterText(
            find.byKey(const ValueKey('university-search')),
            'ㅅㅁㄷ ㅊㅇ',
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(
              const ValueKey('university-institution:academyinfo:0000117'),
            ),
          );
          await tester.pump();
          await tester.ensureVisible(
            find.byKey(const ValueKey('academic-profile-save')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('academic-profile-save')));
          await tester.pumpAndSettle();
          expect(sync.settingsBackupCalls, 1);
          expect(settings.hasPendingSettingsSync, isTrue);
        }
        expect(settings.load().academicProfile, profile);
        expect(settings.load().onboardingCompleted, isTrue);
        expect(find.byType(AcademicProfilePage), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        final reloaded = SettingsRepository(preferences: preferences);
        final restoredAuth = FakeGoogleDriveAuthService(
          account: null,
          restoredAccount: account,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(reloaded),
              notificationServiceProvider.overrideWithValue(notifications),
              eventRepositoryProvider.overrideWithValue(events),
              googleDriveAuthServiceProvider.overrideWithValue(restoredAuth),
              syncServiceProvider.overrideWithValue(FakeSync()),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        expect(reloaded.load().academicProfile, profile);
        expect(restoredAuth.signInCalls, 0);
        expect(find.byType(AcademicProfilePage), findsNothing);
        await tester.tap(pageButton('시간표'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('timetable-page')), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets(
    'welcome keeps desktop Google auth active until the user cancels it',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final authService = FakeGoogleDriveAuthService(
        account: null,
        signInCompleter: Completer<GoogleDriveAccount?>(),
        canCancelOnResume: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      await openWelcomeStartPage(tester);

      await tester.tap(find.text('Google로 계속'));
      await tester.pump();

      expect(authService.signInCalls, 1);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Google 연결 중'),
            )
            .onPressed,
        isNull,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(authService.cancelPendingSignInCalls, 0);
      expect(find.text('연결 취소'), findsOneWidget);
      await tester.tap(find.text('연결 취소'));
      await tester.pump();

      expect(authService.cancelPendingSignInCalls, 1);
      expect(
        find.text('Google Drive 연결을 취소했어요. 다시 연결할 수 있어요.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Google로 계속'),
            )
            .onPressed,
        isNotNull,
      );

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
