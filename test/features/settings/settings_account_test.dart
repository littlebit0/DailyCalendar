import 'dart:async';
import 'dart:convert';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/lms/lms_credentials_store.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/settings/application/account_removal_service.dart';
import 'package:daily/features/settings/presentation/academic_profile_page.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';
import '../../support/page_button.dart';

/// Linked accounts, reset and account deletion.
void main() {
  setUpDailyApp();

  test(
    'settings reset ignores missing keychain entitlement during cleanup',
    () async {
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultReminderMinutes': 10,
        'appleUserIdentifier': 'apple-user',
        'appleEmail': 'apple@example.com',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(
        preferences: preferences,
        secureStorage: const _MissingEntitlementSecureStorage(),
      );

      await settingsRepository.resetAll();

      expect(settingsRepository.load().onboardingCompleted, isFalse);
      expect(settingsRepository.load().defaultReminderMinutes, 60);
      expect(settingsRepository.appleAccount(), isNull);
    },
  );

  test(
    'Google Drive desktop session survives auth service recreation',
    () async {
      final storage = MemorySecureStorage();
      await storage.write(
        key: 'daily.google_drive.access_token',
        value: 'access-token',
      );
      await storage.write(
        key: 'daily.google_drive.refresh_token',
        value: 'refresh-token',
      );
      await storage.write(
        key: 'daily.google_drive.expires_at',
        value: DateTime.now()
            .toUtc()
            .add(const Duration(hours: 1))
            .toIso8601String(),
      );
      await storage.write(
        key: 'daily.google_drive.email',
        value: 'persisted@example.com',
      );
      await storage.write(
        key: 'daily.google_drive.display_name',
        value: 'Persisted User',
      );

      final firstService = GoogleDriveAuthService(
        secureStorage: storage,
        useDesktopOAuth: true,
      );
      final secondService = GoogleDriveAuthService(
        secureStorage: storage,
        useDesktopOAuth: true,
      );

      expect(
        (await firstService.restorePreviousSignIn())?.email,
        'persisted@example.com',
      );
      expect(
        (await secondService.restorePreviousSignIn())?.email,
        'persisted@example.com',
      );
      expect(await secondService.authorizationHeaders(), {
        'Authorization': 'Bearer access-token',
      });
    },
  );

  test('Google Drive restore reports a missing keychain entitlement', () async {
    final service = GoogleDriveAuthService(
      secureStorage: const _MissingEntitlementSecureStorage(),
      useDesktopOAuth: true,
    );

    await expectLater(
      service.restorePreviousSignIn(),
      throwsA(isA<GoogleDriveAuthException>()),
    );
  });

  testWidgets('settings shows restored Google Drive account after restart', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final authService = FakeGoogleDriveAuthService(
      account: null,
      restoredAccount: const GoogleDriveAccount(email: 'restored@example.com'),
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
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(authService.currentAccount?.email, 'restored@example.com');
    await openAccountSettings(tester);
    await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
    await tester.pumpAndSettle();

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.data == 'restored@example.com' ||
                widget.semanticsLabel == 'restored@example.com'),
      ),
      findsOneWidget,
    );
    expect(authService.signInCalls, 0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('linked Google metadata requires a valid auth session to sync', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    await settingsRepository.saveGoogleAccount(
      const GoogleAccount(email: 'linked@example.com'),
    );
    final authService = FakeGoogleDriveAuthService(
      account: const GoogleDriveAccount(email: 'linked@example.com'),
      authorizationAvailable: false,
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
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          syncServiceProvider.overrideWithValue(FakeSync()),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await openAccountSettings(tester);
    await tester.drag(find.byType(ListView).last, const Offset(0, -2200));
    await tester.pumpAndSettle();

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.data == 'linked@example.com' ||
                widget.semanticsLabel == 'linked@example.com'),
      ),
      findsOneWidget,
    );
    expect(find.text('Google 다시 연결'), findsOneWidget);
    expect(find.text('지금 동기화'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    testWidgets(
      'Google Drive single sync action restores settings and allows retry on $platform',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
          FlutterSecureStorage.setMockInitialValues({});
          final preferences = await SharedPreferences.getInstance();
          final settingsRepository = SettingsRepository(
            preferences: preferences,
          );
          await settingsRepository.saveGoogleAccount(
            const GoogleAccount(email: 'linked@example.com'),
          );
          final authService = FakeGoogleDriveAuthService(
            account: const GoogleDriveAccount(email: 'linked@example.com'),
          );
          final notificationService = FakeNotification();
          final eventRepository = FakeEventRepository();
          final syncCompletion = Completer<void>();
          var failSync = false;
          final driveSyncService = FakeGoogleDriveSyncService(
            authService: authService,
            eventRepository: eventRepository,
            notificationService: notificationService,
            settingsRepository: settingsRepository,
            onSyncPending: () async {
              if (failSync) {
                throw const GoogleDriveSyncException('test sync failure');
              }
              await syncCompletion.future;
              await settingsRepository.save(
                settingsRepository.load().copyWith(
                  themeMode: AppThemeMode.dark,
                ),
                markSyncPending: false,
              );
            },
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                universityRegionsFromAsset(),
                settingsRepositoryProvider.overrideWithValue(
                  settingsRepository,
                ),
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
              child: const MaterialApp(home: SettingsPage()),
            ),
          );
          await tester.pumpAndSettle();
          await openAccountSettings(tester);
          await tester.drag(find.byType(ListView).last, const Offset(0, -2200));
          await tester.pumpAndSettle();

          final syncAction = find.byKey(
            const ValueKey('google-drive-primary-action'),
          );
          final syncButton = find.descendant(
            of: syncAction,
            matching: find.byType(FilledButton),
          );
          expect(syncAction, findsOneWidget);
          expect(find.text('지금 동기화'), findsOneWidget);
          expect(find.text('백업'), findsNothing);
          expect(find.text('복원'), findsNothing);

          // An immediate second input before the disabled state is painted
          // must not start another upload/download sequence.
          final onSync = tester.widget<FilledButton>(syncButton).onPressed!;
          onSync();
          onSync();
          await tester.pump();
          expect(driveSyncService.syncPendingChangesNowCalls, 1);
          expect(driveSyncService.restoreAfterBackupRequests, [true]);
          expect(driveSyncService.checkForRemoteChangesNowCalls, 0);
          expect(tester.widget<FilledButton>(syncButton).onPressed, isNull);
          expect(find.text('동기화 중'), findsOneWidget);
          expect(find.byType(AlertDialog), findsNothing);

          syncCompletion.complete();
          await tester.pumpAndSettle();
          final container = ProviderScope.containerOf(
            tester.element(syncAction),
          );
          expect(
            container.read(appSettingsProvider).themeMode,
            AppThemeMode.dark,
          );
          expect(find.text('동기화 완료'), findsOneWidget);
          expect(driveSyncService.backupPrompts, [
            platform != TargetPlatform.android,
          ]);
          expect(driveSyncService.restorePrompts, isEmpty);

          failSync = true;
          await tester.tap(syncButton);
          await tester.pumpAndSettle();
          expect(find.text('test sync failure'), findsOneWidget);
          expect(tester.widget<FilledButton>(syncButton).onPressed, isNotNull);
          expect(
            container.read(appSettingsProvider).themeMode,
            AppThemeMode.dark,
          );
          expect(
            settingsRepository.dailyAccount()?.googleAccount?.email,
            'linked@example.com',
          );

          failSync = false;
          await tester.tap(syncButton);
          await tester.pumpAndSettle();
          expect(driveSyncService.syncPendingChangesNowCalls, 3);
          expect(driveSyncService.restoreAfterBackupRequests, [
            true,
            true,
            true,
          ]);
          expect(find.text('test sync failure'), findsNothing);
          expect(find.text('동기화 완료'), findsOneWidget);

          await tester.pumpWidget(const SizedBox.shrink());
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  for (final cleanupFails in [false, true]) {
    testWidgets('local data reset does not require Google account deletion, '
        'LMS secret cleanup fails: $cleanupFails', (tester) async {
      // The Siri log exists on Apple platforms; it must be deleted even when
      // the LMS logins cannot be.
      final siriLogCalls = <String>[];
      if (cleanupFails) {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const siriLogs = MethodChannel('daily/siri_logs');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          siriLogs,
          (call) async {
            siriLogCalls.add(call.method);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            siriLogs,
            null,
          ),
        );
      }
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      // #913: the reset also removes saved school logins and sessions.
      FlutterSecureStorage.setMockInitialValues({
        'daily.lms.credentials.v1.any-account': '{}',
        'daily.lms.session.v1.any-account': '{}',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final authService = FakeGoogleDriveAuthService(account: null);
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
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(notificationService),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
            syncServiceProvider.overrideWithValue(FakeSync()),
            if (cleanupFails)
              alarmServiceProvider.overrideWithValue(
                const UnsupportedAlarmService(),
              ),
            if (cleanupFails)
              lmsControllerProvider.overrideWith(
                (ref) => LmsController(
                  settings: settingsRepository,
                  repository: eventRepository,
                  commands: ref.watch(eventCommandServiceProvider),
                  credentialsStore: _UndeletableLmsCredentials(),
                ),
              ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(pageButton('설정'));
      await tester.pumpAndSettle();
      await openAccountSettings(tester);
      await tester.drag(find.byType(ListView).last, const Offset(0, -2200));
      await tester.pumpAndSettle();

      await tester.tap(find.text('이 기기 데이터 모두 지우기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('초기화'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('오늘을 더\n가볍게 정리하세요.'), findsOneWidget);
      expect(driveSyncService.deleteCloudBackupCalls, 0);
      // #913 review: a failed cleanup neither stops the reset nor is forgotten.
      expect(settingsRepository.deviceSecretCleanupPending, cleanupFails);
      // Shown on the welcome screen, after the settings screen is gone.
      expect(
        find.textContaining('다음에 앱을 열 때 다시 시도해요'),
        cleanupFails ? findsOneWidget : findsNothing,
      );
      expect(siriLogCalls, cleanupFails ? ['clearLogs'] : isEmpty);
      // The stored session goes even when the saved logins cannot be deleted.
      expect(
        (await const FlutterSecureStorage().readAll()).keys,
        cleanupFails ? ['daily.lms.credentials.v1.any-account'] : isEmpty,
      );
      expect(authService.signOutCalls, 0);
      expect(eventRepository.clearAllCalls, 1);
      expect(notificationService.cancelMorningBriefingCalls, 1);
      expect(settingsRepository.load().onboardingCompleted, isFalse);

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('the start after a reset whose secret cleanup failed finishes '
      'it on the welcome screen (#913)', (tester) async {
    // A reset leaves onboarding incomplete and no account.
    SharedPreferences.setMockInitialValues({
      'deviceSecretCleanupPending.v1': true,
    });
    FlutterSecureStorage.setMockInitialValues({
      'daily.lms.credentials.v1.any-account': '{}',
      'daily.lms.session.v1.any-account': '{}',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(account: null),
          ),
          syncServiceProvider.overrideWithValue(FakeSync()),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('오늘을 더\n가볍게 정리하세요.'), findsOneWidget);
    expect(settingsRepository.deviceSecretCleanupPending, isFalse);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (provider, fails) in [
    ('Google', false),
    ('Google', true),
    ('Apple', false),
  ]) {
    testWidgets('signing in with $provider first finishes a failed secret '
        'cleanup, still failing: $fails (#1554)', (tester) async {
      if (provider == 'Apple') {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
      }
      SharedPreferences.setMockInitialValues({
        'deviceSecretCleanupPending.v1': true,
      });
      FlutterSecureStorage.setMockInitialValues({
        'daily.lms.credentials.v1.old-account': '{}',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final credentials = _FlakyLmsCredentials();
      const privacyChannel = MethodChannel('daily/app_lock_privacy');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(privacyChannel, (_) async => null);
      addTearDown(
        () => messenger.setMockMethodCallHandler(privacyChannel, null),
      );
      final authService = FakeGoogleDriveAuthService(
        account: null,
        signInAccount: const GoogleDriveAccount(email: 'new@example.com'),
      );
      final eventRepository = FakeEventRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            universityDirectoryProvider.overrideWith(
              (_) async => universityDirectory,
            ),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            alarmServiceProvider.overrideWithValue(
              const UnsupportedAlarmService(),
            ),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(
              FakeGoogleDriveSyncService(
                authService: authService,
                eventRepository: eventRepository,
                notificationService: FakeNotification(),
                settingsRepository: settingsRepository,
              ),
            ),
            syncServiceProvider.overrideWithValue(FakeSync()),
            appleSignInServiceProvider.overrideWithValue(
              AppleSignInService(
                settingsRepository: settingsRepository,
                targetPlatform: TargetPlatform.iOS,
                availabilityChecker: () async => true,
                credentialRequester: ({required scopes}) async =>
                    const AuthorizationCredentialAppleID(
                      userIdentifier: 'new-apple-user',
                      givenName: null,
                      familyName: null,
                      authorizationCode: 'code',
                      email: null,
                      identityToken: null,
                      state: null,
                    ),
              ),
            ),
            lmsControllerProvider.overrideWith(
              (ref) => LmsController(
                settings: settingsRepository,
                repository: eventRepository,
                commands: ref.watch(eventCommandServiceProvider),
                credentialsStore: credentials,
              ),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(settingsRepository.deviceSecretCleanupPending, isTrue);
      // The failure notice covers the button at the bottom until it goes away.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await openWelcomeStartPage(tester);
      expect(settingsRepository.dailyAccount(), isNull);

      credentials.fails = fails;
      final attempts = credentials.attempts;
      await tester.ensureVisible(find.text('$provider로 계속'));
      await tester.tap(find.text('$provider로 계속'));
      // The cleanup also looks for database copies on the real file system.
      for (
        var i = 0;
        i < 50 && settingsRepository.dailyAccount() == null;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(milliseconds: 600));

      expect(credentials.attempts, attempts + 1);
      expect(settingsRepository.dailyAccount(), isNotNull);
      expect(settingsRepository.deviceSecretCleanupPending, fails);
      expect(
        await const FlutterSecureStorage().readAll(),
        fails ? isNotEmpty : isEmpty,
      );
      expect(
        find.textContaining('다음에 로그아웃할 때 다시 지워요', skipOffstage: false),
        fails ? findsOneWidget : findsNothing,
      );
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final page in ['welcome', 'settings']) {
    testWidgets('Google cancelled on the $page page while the old secrets are '
        'being deleted saves no account (#1554)', (tester) async {
      SharedPreferences.setMockInitialValues({
        'deviceSecretCleanupPending.v1': true,
        if (page == 'settings') 'onboardingCompleted': true,
      });
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final credentials = _FlakyLmsCredentials();
      const privacyChannel = MethodChannel('daily/app_lock_privacy');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(privacyChannel, (_) async => null);
      addTearDown(
        () => messenger.setMockMethodCallHandler(privacyChannel, null),
      );
      final notificationService = FakeNotification();
      final eventRepository = FakeEventRepository();
      final authService = FakeGoogleDriveAuthService(
        account: null,
        signInAccount: const GoogleDriveAccount(email: 'new@example.com'),
        canCancelOnResume: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(notificationService),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(
              FakeGoogleDriveSyncService(
                authService: authService,
                eventRepository: eventRepository,
                notificationService: notificationService,
                settingsRepository: settingsRepository,
              ),
            ),
            syncServiceProvider.overrideWithValue(FakeSync()),
            lmsControllerProvider.overrideWith(
              (ref) => LmsController(
                settings: settingsRepository,
                repository: eventRepository,
                commands: ref.watch(eventCommandServiceProvider),
                credentialsStore: credentials,
              ),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      // The failure notice covers the button at the bottom until it goes away.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      if (page == 'welcome') {
        await openWelcomeStartPage(tester);
      } else {
        await tester.tap(pageButton('설정'));
        await tester.pumpAndSettle();
        await openAccountSettings(tester);
        await tester.drag(find.byType(ListView).last, const Offset(0, -2200));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text('Google로 계속'));
      await tester.pumpAndSettle();

      final deleting = credentials.gate = Completer<void>();
      final attempts = credentials.attempts;
      await tester.tap(find.text('Google로 계속'));
      for (var i = 0; i < 20 && credentials.attempts == attempts; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(credentials.attempts, attempts + 1);
      await tester.ensureVisible(find.text('연결 취소'));
      await tester.tap(find.text('연결 취소'));
      await tester.pump();
      deleting.complete();
      // The cleanup also looks for database copies on the real file system.
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(settingsRepository.dailyAccount(), isNull);
      expect(find.text('Google로 계속'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('keeping the app after a withdrawal that failed once reminders '
      'were cancelled sets reminders and alarms again (#1514)', (tester) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appleUserIdentifier': 'apple-user',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final notificationService = FakeNotification();
    final alarmService = _FailingCancelAlarms();
    final start = DateTime.now().add(const Duration(days: 2));
    final eventRepository = FakeEventRepository(
      events: [
        CalendarEvent(
          id: 'kept',
          title: '남은 일정',
          startAt: start,
          endAt: start.add(const Duration(hours: 1)),
          allDay: false,
          colorValue: 0xff2563eb,
          category: EventCategory.basic,
          alarmEnabled: true,
          createdAt: start,
          updatedAt: start,
          syncStatus: 'synced',
        ),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        universityRegionsFromAsset(),
        settingsRepositoryProvider.overrideWithValue(settingsRepository),
        notificationServiceProvider.overrideWithValue(notificationService),
        alarmServiceProvider.overrideWithValue(alarmService),
        eventRepositoryProvider.overrideWithValue(eventRepository),
        googleDriveAuthServiceProvider.overrideWithValue(
          FakeGoogleDriveAuthService(account: null),
        ),
        syncServiceProvider.overrideWithValue(FakeSync()),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const DailyApp()),
    );
    await tester.pumpAndSettle();
    final removal = container.read(accountRemovalServiceProvider);
    await expectLater(removal.deleteAccount(), throwsA(anything));
    notificationService.scheduledEventIds.clear();
    alarmService.scheduled.clear();
    await tester.pumpAndSettle();

    await tester.tap(find.text('계속 사용'));
    await tester.pumpAndSettle();

    expect(find.text('탈퇴가 끝나지 않았어요'), findsNothing);
    expect(settingsRepository.notificationCleanupJournal, isNull);
    expect(notificationService.scheduledEventIds, ['kept']);
    expect(alarmService.scheduled, ['kept']);
    await tester.pumpWidget(const SizedBox.shrink());
    // Stops the upload timer of the kept events.
    container.dispose();
  });

  for (final record in ['delete', 'logout']) {
    testWidgets('the start after an interrupted $record deletes the saved '
        'school login although the account is left (#1514)', (tester) async {
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'accountRemoval.v1': record,
        'appleUserIdentifier': 'apple-user',
      });
      FlutterSecureStorage.setMockInitialValues({
        'daily.lms.credentials.v1.any-account': '{}',
        'daily.lms.session.v1.any-account': '{}',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              FakeGoogleDriveAuthService(account: null),
            ),
            syncServiceProvider.overrideWithValue(FakeSync()),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(settingsRepository.dailyAccount(), isNotNull);
      expect(await const FlutterSecureStorage().readAll(), isEmpty);
      expect(settingsRepository.deviceSecretCleanupPending, isFalse);
      // A withdrawal waits for the answer; a logout has nothing to ask.
      final asks = record == 'delete';
      expect(settingsRepository.accountRemoval != null, asks);
      expect(find.text('탈퇴가 끝나지 않았어요'), asks ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final offline in [true, false]) {
    testWidgets(
      'Daily account deletion with Drive '
      '${offline ? 'unreachable keeps reminders and alarms (#847)' : 'reachable clears everything'}',
      (tester) async {
        SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
        FlutterSecureStorage.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(preferences: preferences);
        final authService = FakeGoogleDriveAuthService();
        final notificationService = FakeNotification();
        final alarmService = _RecordingAlarmService();
        final eventRepository = FakeEventRepository();
        final driveSyncService = FakeGoogleDriveSyncService(
          authService: authService,
          eventRepository: eventRepository,
          notificationService: notificationService,
          settingsRepository: settingsRepository,
        )..failDeleteCloudBackup = offline;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settingsRepository),
              notificationServiceProvider.overrideWithValue(
                notificationService,
              ),
              alarmServiceProvider.overrideWithValue(alarmService),
              eventRepositoryProvider.overrideWithValue(eventRepository),
              googleDriveAuthServiceProvider.overrideWithValue(authService),
              googleDriveSyncServiceProvider.overrideWithValue(
                driveSyncService,
              ),
              syncServiceProvider.overrideWithValue(FakeSync()),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(pageButton('설정'));
        await tester.pumpAndSettle();
        await openAccountSettings(tester);
        await tester.drag(find.byType(ListView).last, const Offset(0, -2200));
        await tester.pumpAndSettle();
        final briefingCancelsBefore =
            notificationService.cancelMorningBriefingCalls;

        await tester.tap(find.text('Daily 계정 탈퇴'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Daily 계정 탈퇴'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(driveSyncService.deleteCloudBackupCalls, 1);
        expect(
          notificationService.cancelMorningBriefingCalls -
              briefingCancelsBefore,
          offline ? 0 : 1,
        );
        expect(alarmService.cancelAllCalls, offline ? 0 : 1);
        expect(eventRepository.clearAllCalls, offline ? 0 : 1);
        expect(settingsRepository.load().onboardingCompleted, offline);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('local data reset continues when notification cleanup fails', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final authService = FakeGoogleDriveAuthService(account: null);
    final notificationService = FakeNotification(
      failCancelEventReminder: true,
      failCancelMorningBriefing: true,
    );
    final eventRepository = FakeEventRepository(
      events: [
        CalendarEvent(
          id: 'reset-event',
          title: '초기화 테스트',
          startAt: DateTime.now().add(const Duration(hours: 1)),
          endAt: DateTime.now().add(const Duration(hours: 2)),
          allDay: false,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      ],
    );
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
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          syncServiceProvider.overrideWithValue(FakeSync()),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    // The failed cleanup is reported over the settings button until it is
    // dismissed.
    await tester.drag(find.byType(SnackBar), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(pageButton('설정'));
    await tester.pumpAndSettle();
    await openAccountSettings(tester);
    await tester.drag(find.byType(ListView).last, const Offset(0, -2200));
    await tester.pumpAndSettle();

    await tester.tap(find.text('이 기기 데이터 모두 지우기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('초기화'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('오늘을 더\n가볍게 정리하세요.'), findsOneWidget);
    expect(eventRepository.clearAllCalls, 1);
    expect(settingsRepository.load().onboardingCompleted, isFalse);

    await preferences.reload();
    final cleanup =
        jsonDecode(settingsRepository.notificationCleanupJournal!) as Map;
    expect((cleanup['events'] as Map).containsKey('reset-event'), isTrue);
    expect(cleanup['briefing'], isTrue);
    expect(
      settingsRepository.notificationCleanupJournal,
      isNot(contains('초기화 테스트')),
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'settings keeps desktop Google auth active until the user cancels it',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final authService = FakeGoogleDriveAuthService(
        account: null,
        signInCompleter: Completer<GoogleDriveAccount?>(),
        canCancelOnResume: true,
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
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(notificationService),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
            syncServiceProvider.overrideWithValue(FakeSync()),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(pageButton('설정'));
      await tester.pumpAndSettle();
      await openAccountSettings(tester);
      await tester.drag(find.byType(ListView).last, const Offset(0, -2200));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Google로 계속'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Google로 계속'));
      await tester.pump();

      expect(authService.signInCalls, 1);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Google 연결 중'),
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
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Google로 계속'),
            )
            .onPressed,
        isNotNull,
      );

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('logout clears local accounts and keeps Drive cloud backup', (
    tester,
  ) async {
    // #913: the Siri activity log exists on iOS and macOS only.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const siriLogs = MethodChannel('daily/siri_logs');
    final siriLogCalls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(siriLogs, (
      call,
    ) async {
      siriLogCalls.add(call.method);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        siriLogs,
        null,
      ),
    );
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appleUserIdentifier': 'apple-user',
      'appleEmail': 'hwi@example.com',
    });
    // #913: saved without an LMS session being created in this run.
    FlutterSecureStorage.setMockInitialValues({
      'daily.lms.credentials.v1.other-account': '{}',
      'daily.lms.session.v1.other-account': '{}',
      'unrelated.secret': 'kept',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final authService = FakeGoogleDriveAuthService();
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
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          // The native alarm bridge has no handler in tests.
          alarmServiceProvider.overrideWithValue(
            const UnsupportedAlarmService(),
          ),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          syncServiceProvider.overrideWithValue(FakeSync()),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(pageButton('설정'));
    await tester.pumpAndSettle();
    await openAccountSettings(tester);
    await tester.drag(find.byType(ListView).last, const Offset(0, -2200));
    await tester.pumpAndSettle();

    await tester.tap(find.text('로그아웃'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '로그아웃'));
    // This welcome screen never settles, so pump a fixed time instead.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(authService.signOutCalls, 1);
    expect(driveSyncService.restoreAfterBackupRequests, [false]);
    expect(driveSyncService.syncPendingChangesNowCalls, 1);
    expect(eventRepository.clearAllCalls, 1);
    expect(settingsRepository.load().onboardingCompleted, isFalse);
    expect(settingsRepository.appleAccount(), isNull);
    expect(find.text('오늘을 더\n가볍게 정리하세요.'), findsOneWidget);
    expect((await const FlutterSecureStorage().readAll()).keys, [
      'unrelated.secret',
    ]);
    expect(siriLogCalls, ['clearLogs']);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _RecordingAlarmService extends UnsupportedAlarmService {
  var cancelAllCalls = 0;

  @override
  Future<void> cancelAllEventAlarms() async => cancelAllCalls += 1;
}

class _FailingCancelAlarms extends RecordingAlarms {
  @override
  Future<void> cancelAllEventAlarms() async => throw StateError('cut off');
}

class _MissingEntitlementSecureStorage extends FlutterSecureStorage {
  const _MissingEntitlementSecureStorage();

  PlatformException get _error => PlatformException(
    code: 'Unexpected security result code',
    message: "A required entitlement isn't present.",
    details: -34018,
  );

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) {
    throw _error;
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) {
    throw _error;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) {
    throw _error;
  }
}

class _UndeletableLmsCredentials extends LmsCredentialsStore {
  @override
  Future<void> deleteAll() async => throw StateError('keystore unavailable');
}

class _FlakyLmsCredentials extends LmsCredentialsStore {
  var fails = true;
  var attempts = 0;
  Completer<void>? gate;

  @override
  Future<void> deleteAll() async {
    attempts++;
    await gate?.future;
    if (fails) throw StateError('keystore unavailable');
    await super.deleteAll();
  }
}
