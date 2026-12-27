import 'dart:async';

import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';

/// The PIN settings.
void main() {
  setUpDailyApp();

  testWidgets(
    'PIN settings ignores success from a dismissed verification dialog',
    (tester) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appLockEnabled': true,
      });
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final secureStorage = FailingPinStorage();
      final settingsRepository = SettingsRepository(
        preferences: preferences,
        secureStorage: secureStorage,
      );
      await settingsRepository.saveAppLockPin('13579');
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
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('privacy-settings-navigation')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SwitchListTile, '앱 잠금'));
      await tester.pumpAndSettle();
      secureStorage.pendingRead = Completer<String?>();
      for (final digit in ['1', '3', '5', '7', '9']) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      final oldRead = secureStorage.pendingRead!;
      Navigator.of(tester.element(find.text('PIN 확인'))).pop(false);
      await tester.pumpAndSettle();
      secureStorage.pendingRead = null;
      await tester.tap(find.widgetWithText(SwitchListTile, '앱 잠금'));
      await tester.pumpAndSettle();
      oldRead.complete(secureStorage.storedValues['appLockPinHash']);
      await tester.pumpAndSettle();
      expect(find.text('PIN 확인'), findsOneWidget);
      expect(settingsRepository.load().appLockEnabled, true);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('취소').last);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('PIN settings verification retries after storage failure', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final secureStorage = FailingPinStorage();
    final settingsRepository = SettingsRepository(
      preferences: preferences,
      secureStorage: secureStorage,
    );
    await settingsRepository.saveAppLockPin('13579');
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
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('privacy-settings-navigation')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, '앱 잠금'));
    await tester.pumpAndSettle();
    expect(find.text('PIN 확인'), findsOneWidget);
    secureStorage.failRead = true;
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('보안 저장소를 확인하지 못했어요. 다시 입력해 주세요.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    secureStorage.failRead = false;
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('PIN 확인'), findsNothing);
    expect(settingsRepository.load().appLockEnabled, false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'PIN disable preserves PIN and reports settings persistence failure',
    (tester) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appLockEnabled': true,
      });
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final secureStorage = FailingPinStorage();
      final settingsRepository = _FailingLockSettingsRepository(
        preferences: preferences,
        secureStorage: secureStorage,
      );
      await settingsRepository.saveAppLockPin('13579');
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
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('privacy-settings-navigation')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SwitchListTile, '앱 잠금'));
      await tester.pumpAndSettle();
      expect(find.text('PIN 확인'), findsOneWidget);
      settingsRepository.failSave = true;
      for (final digit in ['1', '3', '5', '7', '9']) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('선택을 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
      expect(settingsRepository.load().appLockEnabled, isTrue);
      expect(await settingsRepository.verifyAppLockPin('13579'), isTrue);
      expect(tester.takeException(), isNull);
      settingsRepository.failSave = false;
      await tester.tap(find.widgetWithText(SwitchListTile, '앱 잠금'));
      await tester.pumpAndSettle();
      for (final digit in ['1', '3', '5', '7', '9']) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('PIN 확인'), findsNothing);
      expect(settingsRepository.load().appLockEnabled, false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Windows PIN disable preserves PIN and reports settings persistence failure',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appLockEnabled': true,
      });
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final secureStorage = FailingPinStorage();
      final settingsRepository = _FailingLockSettingsRepository(
        preferences: preferences,
        secureStorage: secureStorage,
      );
      await settingsRepository.saveAppLockPin('13579');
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
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('privacy-settings-navigation')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SwitchListTile, '앱 잠금'));
      await tester.pumpAndSettle();
      expect(find.text('PIN 확인'), findsOneWidget);
      settingsRepository.failSave = true;
      for (final digit in ['1', '3', '5', '7', '9']) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('선택을 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
      expect(settingsRepository.load().appLockEnabled, isTrue);
      expect(await settingsRepository.verifyAppLockPin('13579'), isTrue);
      expect(tester.takeException(), isNull);
      settingsRepository.failSave = false;
      await tester.tap(find.widgetWithText(SwitchListTile, '앱 잠금'));
      await tester.pumpAndSettle();
      for (final digit in ['1', '3', '5', '7', '9']) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('PIN 확인'), findsNothing);
      expect(settingsRepository.load().appLockEnabled, false);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('PIN setup reveals dots only as digits are entered', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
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
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('privacy-settings-navigation')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, '앱 잠금'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('PIN 잠금').last);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pin-entry-dots')), findsOneWidget);
    expect(find.byKey(const ValueKey('pin-entry-dot-0')), findsNothing);

    await tester.tap(find.widgetWithText(TextButton, '1'));
    await tester.pump();

    expect(find.byKey(const ValueKey('pin-entry-dot-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('pin-entry-dot-1')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _FailingLockSettingsRepository extends SettingsRepository {
  _FailingLockSettingsRepository({
    required super.preferences,
    required super.secureStorage,
  });
  bool failSave = false;
  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) async {
    if (failSave) throw StateError('settings storage unavailable');
    await super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }
}
