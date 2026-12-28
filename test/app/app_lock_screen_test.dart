import 'dart:async';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/security/biometric_auth_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/assistant/presentation/assistant_page.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/daily_app_harness.dart';
import '../support/university_regions_override.dart';
import '../support/page_button.dart';

/// The app lock screen.
void main() {
  setUpDailyApp();

  test('Apple platforms automatically request system authentication', () {
    expect(shouldAutomaticallyRequestBiometrics(TargetPlatform.macOS), isTrue);
    expect(shouldAutomaticallyRequestBiometrics(TargetPlatform.iOS), isTrue);
    expect(
      shouldAutomaticallyRequestBiometrics(
        TargetPlatform.android,
        alreadyAttempted: true,
      ),
      isFalse,
    );
  });

  test(
    'app lock stores the configured PIN length with its secure hash',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final secureStorage = MemorySecureStorage();
      final settingsRepository = SettingsRepository(
        preferences: preferences,
        secureStorage: secureStorage,
      );

      await settingsRepository.saveAppLockPin('13579');

      expect(await settingsRepository.appLockPinLength(), 5);
      expect(await settingsRepository.verifyAppLockPin('13579'), isTrue);
      expect(await settingsRepository.verifyAppLockPin('1357'), isFalse);

      await settingsRepository.deleteAppLockPin();

      expect(await settingsRepository.appLockPinLength(), isNull);
      expect(await settingsRepository.verifyAppLockPin('13579'), isFalse);
    },
  );

  testWidgets('the redesigned keypad fits a low window', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 540);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
      'dailyDesign': 'line',
    });
    final settingsRepository = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
      secureStorage: MemorySecureStorage(),
    );
    await settingsRepository.saveAppLockPin('1350');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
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
    await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byIcon(Icons.backspace_outlined)).bottom,
      lessThan(540),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('PIN legacy length write failure keeps lock and permits retry', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
    });
    final preferences = await SharedPreferences.getInstance();
    final secureStorage = FailingPinStorage();
    final settingsRepository = SettingsRepository(
      preferences: preferences,
      secureStorage: secureStorage,
    );
    await settingsRepository.saveAppLockPin('13579');
    secureStorage.storedValues.remove('appLockPinLength');
    secureStorage.failWrite = true;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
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

    await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
    await tester.pump();
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.text('PIN 설정을 저장하지 못했어요. 다시 입력해 주세요.'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);
    secureStorage.failWrite = false;
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-lock-screen')), findsNothing);
    expect(await settingsRepository.appLockPinLength(), 5);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (oldPin, newPin) in [('1357', '246810'), ('246810', '1357')]) {
    testWidgets(
      'a PIN changed from ${oldPin.length} to ${newPin.length} digits '
      'unlocks without a restart (#1434)',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'appLockEnabled': true,
        });
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(
          preferences: preferences,
          secureStorage: FailingPinStorage(),
        );
        await settingsRepository.saveAppLockPin(oldPin);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settingsRepository),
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
        final lockScreen = find.byKey(const ValueKey('app-lock-screen'));

        Future<void> enter(String pin) async {
          for (final digit in pin.split('')) {
            await tester.tap(find.widgetWithText(TextButton, digit));
            await tester.pump();
          }
          await tester.pumpAndSettle();
        }

        await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
        await tester.pumpAndSettle();
        await enter(oldPin);
        expect(lockScreen, findsNothing);

        // What the settings screen does after asking for the new PIN.
        await settingsRepository.saveAppLockPin(newPin);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(lockScreen, findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
        await tester.pumpAndSettle();
        // As many digits as the new PIN has, starting with the old one.
        await enter('${oldPin}00'.substring(0, newPin.length));
        expect(lockScreen, findsOneWidget);
        expect(find.text('PIN이 일치하지 않아요.'), findsOneWidget);
        await enter(newPin);
        expect(lockScreen, findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  // #1483
  testWidgets(
    'the macOS menu follows the app language and opens settings once unlocked',
    (tester) async {
      const channel = MethodChannel('daily/mac_menu');
      final languages = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'setLanguage') languages.add(call.arguments);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      Future<Object?> chooseSettings() async {
        final reply = await tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(const MethodCall('openSettings')),
              (_) {},
            );
        await tester.pumpAndSettle();
        return reply == null ? null : channel.codec.decodeEnvelope(reply);
      }

      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appLockEnabled': true,
        'appLockMethod': AppLockMethod.appPin.name,
        'language': AppLanguage.korean.name,
      });
      final repository = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
        secureStorage: MemorySecureStorage(),
      );
      await repository.saveAppLockPin('1357');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(repository),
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
      expect(languages.last, 'ko');

      expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);
      expect(await chooseSettings(), false);
      expect(find.byType(SettingsPage, skipOffstage: false), findsNothing);

      await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
      await tester.pump();
      for (final digit in ['1', '3', '5', '7']) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-lock-screen')), findsNothing);
      expect(await chooseSettings(), true);
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(await chooseSettings(), true);
      expect(find.byType(SettingsPage, skipOffstage: false), findsOneWidget);

      final context = tester.element(find.byType(SettingsPage));
      ProviderScope.containerOf(context)
          .read(appSettingsProvider.notifier)
          .update((state) => state.copyWith(language: AppLanguage.japanese));
      await tester.pumpAndSettle();
      expect(languages.last, 'ja');
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('PIN late verification does not unlock a new lifecycle lock', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
    });
    final preferences = await SharedPreferences.getInstance();
    final secureStorage = FailingPinStorage();
    final settingsRepository = SettingsRepository(
      preferences: preferences,
      secureStorage: secureStorage,
    );
    await settingsRepository.saveAppLockPin('13579');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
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

    secureStorage.pendingRead = Completer<String?>();
    await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
    await tester.pump();
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    secureStorage.pendingRead!.complete(
      secureStorage.storedValues['appLockPinHash'],
    );
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('PIN lock ignores a read result after disposal', (tester) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
    });
    final preferences = await SharedPreferences.getInstance();
    final secureStorage = FailingPinStorage();
    final settingsRepository = SettingsRepository(
      preferences: preferences,
      secureStorage: secureStorage,
    );
    await settingsRepository.saveAppLockPin('13579');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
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

    secureStorage.pendingRead = Completer<String?>();
    await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
    await tester.pump();
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pumpWidget(const SizedBox.shrink());
    secureStorage.pendingRead!.complete(
      secureStorage.storedValues['appLockPinHash'],
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('PIN storage errors retry on the same app lock screen', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
    });
    final preferences = await SharedPreferences.getInstance();
    final secureStorage = FailingPinStorage();
    final settingsRepository = SettingsRepository(
      preferences: preferences,
      secureStorage: secureStorage,
    );
    await settingsRepository.saveAppLockPin('13579');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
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

    secureStorage.failRead = true;
    await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
    await tester.pump();
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('보안 저장소를 확인하지 못했어요. 다시 입력해 주세요.'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);
    expect(tester.takeException(), isNull);
    secureStorage.failRead = false;
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-lock-screen')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    testWidgets('typing on the lock screen never reaches the page, $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appLockEnabled': true,
      });
      final settingsRepository = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
        secureStorage: MemorySecureStorage(),
      );
      await settingsRepository.saveAppLockPin('13579');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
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
      Future<void> unlock() async {
        await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
        await tester.pumpAndSettle();
        for (final digit in ['1', '3', '5', '7', '9']) {
          if (platform == TargetPlatform.macOS) {
            await tester.sendKeyEvent(
              LogicalKeyboardKey(digit.codeUnitAt(0)),
              character: digit,
            );
          } else {
            await tester.tap(find.widgetWithText(TextButton, digit));
          }
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('app-lock-screen')), findsNothing);
      }

      await unlock();
      await tester.tap(find.byTooltip('검색').first);
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextField, '제목, 메모, 장소 검색');
      await tester.enterText(field, '회의');
      await tester.pumpAndSettle();
      expect(tester.testTextInput.hasAnyClients, isTrue);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);
      expect(tester.testTextInput.hasAnyClients, isFalse);
      tester.testTextInput.enterText('13579');
      await tester.pumpAndSettle();

      await unlock();
      expect(tester.widget<TextField>(field).controller!.text, '회의');
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a briefing behind the lock is read once it is unlocked', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
    });
    var now = DateTime(2026, 6, 1, 7);
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
      secureStorage: MemorySecureStorage(),
      digestAvailable: true,
      now: () => now,
    );
    await settings.saveAppLockPin('13579');
    final inbox = settings.briefingInbox;
    await inbox.replacePending([
      (id: 1, at: DateTime(2026, 6, 2, 8), text: '오늘 정리'),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settings),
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
    Future<void> unlock() async {
      await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
      await tester.pumpAndSettle();
      for (final digit in ['1', '3', '5', '7', '9']) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await unlock();
    inbox.tapped.value = (id: 1, at: DateTime(2026, 6, 2, 8));
    await tester.pumpAndSettle();
    expect(find.byType(AssistantView), findsOneWidget);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    now = DateTime(2026, 6, 2, 9);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);
    expect(inbox.hasUnread, isTrue);

    await unlock();
    expect(find.text('오늘 정리').hitTestable(), findsOneWidget);
    expect(inbox.hasUnread, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  group('PIN recovery when the stored PIN cannot be read (#968)', () {
    Future<SettingsRepository> pumpLockedApp(
      WidgetTester tester, {
      required FlutterSecureStorage secureStorage,
      _RecoveryDeviceAuth? deviceAuth,
      FakeGoogleDriveAuthService? googleAuth,
      String? linkedGoogleEmail,
    }) async {
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appLockEnabled': true,
      });
      final preferences = await SharedPreferences.getInstance();
      final repository = SettingsRepository(
        preferences: preferences,
        secureStorage: secureStorage,
      );
      if (linkedGoogleEmail != null) {
        await repository.saveGoogleAccount(
          GoogleAccount(email: linkedGoogleEmail),
        );
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(repository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              googleAuth ?? FakeGoogleDriveAuthService(account: null),
            ),
            biometricAuthServiceProvider.overrideWithValue(
              BiometricAuthService(client: deviceAuth ?? _RecoveryDeviceAuth()),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      return repository;
    }

    Future<void> enterPinOnce(WidgetTester tester, String pin) async {
      for (final digit in pin.split('')) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      await tester.tap(
        find.byKey(const ValueKey('pin-recovery-continue-button')),
      );
      await tester.pumpAndSettle();
    }

    Future<void> enterNewPin(WidgetTester tester, String pin) async {
      await enterPinOnce(tester, pin);
      await enterPinOnce(tester, pin);
    }

    final lockScreen = find.byKey(const ValueKey('app-lock-screen'));
    final deviceButton = find.byKey(
      const ValueKey('pin-recovery-device-button'),
    );

    testWidgets('lost key: no PIN entry, failed device check stays locked', (
      tester,
    ) async {
      final storage = _KeyLostSecureStorage();
      final deviceAuth = _RecoveryDeviceAuth()..result = false;
      await pumpLockedApp(
        tester,
        secureStorage: storage,
        deviceAuth: deviceAuth,
      );

      expect(lockScreen, findsOneWidget);
      expect(find.text('PIN 재설정'), findsOneWidget);
      expect(find.byKey(const ValueKey('show-pin-entry-button')), findsNothing);
      expect(
        find.byKey(const ValueKey('pin-recovery-google-button')),
        findsNothing,
      );

      await tester.tap(deviceButton);
      await tester.pumpAndSettle();
      expect(deviceAuth.calls, 1);
      expect(find.text('기기 잠금 확인을 완료하지 못했어요.'), findsOneWidget);
      expect(lockScreen, findsOneWidget);
      expect(
        find.byKey(const ValueKey('pin-recovery-continue-button')),
        findsNothing,
      );
      expect(storage.deleteAllCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('device check then new PIN clears the lost store and unlocks', (
      tester,
    ) async {
      final storage = _KeyLostSecureStorage();
      final repository = await pumpLockedApp(tester, secureStorage: storage);

      await tester.tap(deviceButton);
      await tester.pumpAndSettle();
      expect(lockScreen, findsOneWidget);
      // A short PIN and a mismatched confirmation are refused.
      await tester.tap(find.widgetWithText(TextButton, '1'));
      await tester.tap(
        find.byKey(const ValueKey('pin-recovery-continue-button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('PIN은 4자리 이상이어야 해요.'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();
      await enterPinOnce(tester, '2468');
      await enterPinOnce(tester, '2469');
      expect(find.text('PIN이 일치하지 않아요. 다시 입력해 주세요.'), findsOneWidget);
      expect(lockScreen, findsOneWidget);
      expect(storage.deleteAllCalls, 0);

      await enterPinOnce(tester, '2468');
      expect(lockScreen, findsNothing);
      expect(storage.deleteAllCalls, 1);
      expect(await repository.verifyAppLockPin('2468'), isTrue);
      expect(await repository.appLockPinLength(), 4);
      expect(await storage.read(key: 'geminiApiKey'), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('cancelling the new PIN asks for verification again', (
      tester,
    ) async {
      final deviceAuth = _RecoveryDeviceAuth();
      await pumpLockedApp(
        tester,
        secureStorage: _KeyLostSecureStorage(),
        deviceAuth: deviceAuth,
      );
      await tester.tap(deviceButton);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, '취소'));
      await tester.pumpAndSettle();
      expect(deviceButton, findsOneWidget);
      expect(lockScreen, findsOneWidget);

      // Backgrounding after verification also drops it.
      await tester.tap(deviceButton);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(deviceButton, findsOneWidget);
      expect(deviceAuth.calls, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('leaving the app during the new PIN save keeps it locked', (
      tester,
    ) async {
      final storage = _KeyLostSecureStorage();
      await pumpLockedApp(tester, secureStorage: storage);
      await tester.tap(deviceButton);
      await tester.pumpAndSettle();
      for (final digit in '2468'.split('')) {
        await tester.tap(find.widgetWithText(TextButton, digit));
      }
      await tester.tap(
        find.byKey(const ValueKey('pin-recovery-continue-button')),
      );
      await tester.pumpAndSettle();
      for (final digit in '2468'.split('')) {
        await tester.tap(find.widgetWithText(TextButton, digit));
      }
      storage.pendingWrite = Completer<void>();
      await tester.tap(
        find.byKey(const ValueKey('pin-recovery-continue-button')),
      );
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      storage.pendingWrite!.complete();
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(lockScreen, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Google check needs the linked account', (tester) async {
      GoogleDriveAccount? chosen = const GoogleDriveAccount(
        email: 'other@example.com',
      );
      final googleAuth = FakeGoogleDriveAuthService(
        account: null,
        signInResponse: () async => chosen,
      );
      final storage = _KeyLostSecureStorage();
      final repository = await pumpLockedApp(
        tester,
        secureStorage: storage,
        googleAuth: googleAuth,
        linkedGoogleEmail: 'owner@example.com',
      );
      final googleButton = find.byKey(
        const ValueKey('pin-recovery-google-button'),
      );

      await tester.tap(googleButton);
      await tester.pumpAndSettle();
      expect(find.text('연결된 계정으로 확인하지 못했어요.'), findsOneWidget);
      expect(lockScreen, findsOneWidget);

      chosen = null; // cancelled
      await tester.tap(googleButton);
      await tester.pumpAndSettle();
      expect(find.text('연결된 계정으로 확인하지 못했어요.'), findsNothing);
      expect(googleButton, findsOneWidget);

      chosen = const GoogleDriveAccount(email: 'Owner@Example.com');
      await tester.tap(googleButton);
      await tester.pumpAndSettle();
      await enterNewPin(tester, '97531');
      expect(lockScreen, findsNothing);
      expect(googleAuth.signInCalls, 3);
      expect(await repository.verifyAppLockPin('97531'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('missing PIN hash offers recovery without clearing storage', (
      tester,
    ) async {
      final storage = MemorySecureStorage()
        ..storedValues['geminiApiKey'] = 'kept';
      final repository = await pumpLockedApp(tester, secureStorage: storage);

      expect(deviceButton, findsOneWidget);
      await tester.tap(deviceButton);
      await tester.pumpAndSettle();
      await enterNewPin(tester, '1357');
      expect(lockScreen, findsNothing);
      expect(await repository.verifyAppLockPin('1357'), isTrue);
      expect(await storage.read(key: 'geminiApiKey'), 'kept');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a readable PIN keeps the normal lock screen', (tester) async {
      final storage = MemorySecureStorage();
      await SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
        secureStorage: storage,
      ).saveAppLockPin('1234');
      await pumpLockedApp(tester, secureStorage: storage);

      expect(deviceButton, findsNothing);
      expect(
        find.byKey(const ValueKey('show-pin-entry-button')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('a wrong PIN is cleared and the lock starts only after the app '
      'is left (#1545)', (tester) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final settingsRepository = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
      secureStorage: MemorySecureStorage(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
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
    Future<void> enterPin(String pin) async {
      for (final digit in pin.split('')) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await tester.tap(pageButton('설정'));
    await tester.pumpAndSettle();
    final privacy = find.byKey(const ValueKey('privacy-settings-navigation'));
    await tester.ensureVisible(privacy);
    await tester.tap(privacy);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('앱 잠금'));
    await tester.tap(find.text('앱 잠금'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PIN 잠금').last);
    await tester.pumpAndSettle();
    for (final step in ['다음', '설정']) {
      await enterPin('2468');
      await tester.tap(find.widgetWithText(FilledButton, step));
      await tester.pumpAndSettle();
    }

    final lockScreen = find.byKey(const ValueKey('app-lock-screen'));
    expect(settingsRepository.load().appLockEnabled, isTrue);
    expect(lockScreen, findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(lockScreen, findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
    await tester.pump();
    await enterPin('1357');
    expect(find.text('PIN이 일치하지 않아요.'), findsOneWidget);
    expect(lockScreen, findsOneWidget);
    // No backspace in between: the wrong digits are gone.
    await enterPin('2468');
    expect(lockScreen, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('app lock covers Settings immediately after backgrounding', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
    });
    final preferences = await SharedPreferences.getInstance();
    final secureStorage = MemorySecureStorage();
    final settingsRepository = SettingsRepository(
      preferences: preferences,
      secureStorage: secureStorage,
    );
    await settingsRepository.saveAppLockPin('13579');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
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

    expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);
    expect(find.text('잠겨 있어요.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
    await tester.pump();
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    await tester.tap(pageButton('설정'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
    await tester.pump();
    for (final digit in ['1', '3', '5', '7', '9']) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('no-PIN app lock obscures only while the app is inactive', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
      'appLockMethod': AppLockMethod.noPin.name,
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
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

    expect(find.byKey(const ValueKey('app-lock-screen')), findsNothing);
    expect(find.widgetWithText(TextButton, '1'), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byKey(const ValueKey('app-lock-screen')), findsOneWidget);
    expect(find.text('잠겨 있어요.'), findsOneWidget);
    expect(find.text('잠금 해제'), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byKey(const ValueKey('app-lock-screen')), findsNothing);
    expect(pageButton('설정'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  final desktopPlatforms = ValueVariant(const {
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  });

  testWidgets(
    'desktop PIN lock accepts keyboard digits after unlock button',
    (tester) async {
      debugDefaultTargetPlatformOverride = desktopPlatforms.currentValue;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appLockEnabled': true,
        'appLockMethod': AppLockMethod.appPin.name,
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(
        preferences: preferences,
        secureStorage: MemorySecureStorage(),
      );
      await settingsRepository.saveAppLockPin('13579');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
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

      expect(find.text('잠겨 있어요.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('show-pin-entry-button')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      for (final key in [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit5,
        LogicalKeyboardKey.digit7,
        LogicalKeyboardKey.digit9,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        if (key != LogicalKeyboardKey.digit9) {
          final index = switch (key) {
            LogicalKeyboardKey.digit1 => 0,
            LogicalKeyboardKey.digit3 => 1,
            LogicalKeyboardKey.digit5 => 2,
            _ => 3,
          };
          expect(find.byKey(ValueKey('pin-unlock-dot-$index')), findsOneWidget);
        }
      }
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('app-lock-screen')), findsNothing);
      expect(pageButton('설정'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: desktopPlatforms,
  );

  testWidgets(
    'macOS biometric cancellation returns to PIN without requesting again',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('daily/apple_authentication');
      final authenticationResult = Completer<bool>();
      var authenticationRequests = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'authenticateBiometricsOrCompanion') {
              authenticationRequests += 1;
              return authenticationResult.future;
            }
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appLockEnabled': true,
        'appLockMethod': AppLockMethod.appPin.name,
        'appLockBiometricsEnabled': true,
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(
        preferences: preferences,
        secureStorage: MemorySecureStorage(),
      );
      await settingsRepository.saveAppLockPin('13579');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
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
      await tester.pump();
      expect(authenticationRequests, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      authenticationResult.complete(false);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(authenticationRequests, 1);
      expect(find.text('PIN 입력'), findsOneWidget);
      expect(find.byKey(const ValueKey('show-pin-entry-button')), findsNothing);

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

/// Android secure storage whose Keystore key is gone (#968): every call fails
/// with the plugin's key-lost code until deleteAll clears the store.
class _KeyLostSecureStorage extends MemorySecureStorage {
  _KeyLostSecureStorage() {
    storedValues['appLockPinHash'] = 'sealed';
    storedValues['geminiApiKey'] = 'sealed';
  }

  var keyLost = true;
  var deleteAllCalls = 0;
  Completer<void>? pendingWrite;

  void _check() {
    if (keyLost) {
      throw PlatformException(
        code: SettingsRepository.secureStorageKeyLostCode,
      );
    }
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
  }) async {
    _check();
    await pendingWrite?.future;
    return super.write(key: key, value: value);
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _check();
    return super.read(key: key);
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    deleteAllCalls += 1;
    storedValues.clear();
    keyLost = false;
  }
}

class _RecoveryDeviceAuth implements DeviceAuthenticationClient {
  bool result = true;
  var calls = 0;

  @override
  Future<bool> get canCheckBiometrics async => true;

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async => const [
    BiometricType.fingerprint,
  ];

  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required bool biometricOnly,
    required bool persistAcrossBackgrounding,
  }) async {
    calls += 1;
    expect(biometricOnly, isFalse);
    return result;
  }
}
