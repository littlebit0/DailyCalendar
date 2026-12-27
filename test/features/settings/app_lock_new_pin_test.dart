import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _localAuth = MethodChannel('plugins.flutter.io/local_auth');

/// Opens the privacy settings with [lock] stored and '13579' as the PIN.
/// [identityConfirmed] is the answer of the device's own identity check.
Future<SettingsRepository> _openPrivacySettings(
  WidgetTester tester, {
  Map<String, Object> lock = const {},
  bool identityConfirmed = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(900, 1400);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.localesTestValue = const [Locale('ko')];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    _localAuth,
    (call) async => switch (call.method) {
      'getAvailableBiometrics' => ['fingerprint'],
      'isDeviceSupported' => true,
      _ => identityConfirmed,
    },
  );
  addTearDown(() => messenger.setMockMethodCallHandler(_localAuth, null));
  PackageInfo.setMockInitialValues(
    appName: 'Daily',
    packageName: 'daily',
    version: '4.2.0',
    buildNumber: '420',
    buildSignature: '',
  );
  SharedPreferences.setMockInitialValues({
    'onboardingCompleted': true,
    ...lock,
  });
  final repository = SettingsRepository(
    preferences: await SharedPreferences.getInstance(),
    secureStorage: _MemorySecureStorage(),
  );
  await repository.saveAppLockPin('13579');

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(repository),
        googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
      ],
      child: const MaterialApp(home: SettingsPage()),
    ),
  );
  await tester.pumpAndSettle();
  final privacy = find.byKey(const ValueKey('privacy-settings-navigation'));
  await tester.ensureVisible(privacy);
  await tester.tap(privacy);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('앱 잠금'));
  return repository;
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

Future<void> _enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.widgetWithText(TextButton, digit));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _enterNewPin(WidgetTester tester, String pin, String step) async {
  await _enterPin(tester, pin);
  await tester.tap(find.widgetWithText(FilledButton, step));
  await tester.pumpAndSettle();
}

Map<String, Object> _pinLock({bool biometrics = false}) => {
  'appLockEnabled': true,
  'appLockMethod': AppLockMethod.appPin.name,
  'appLockBiometricsEnabled': biometrics,
};

void main() {
  // #915: turning PIN lock on reused whatever PIN was still in secure storage
  // without asking, so a forgotten leftover PIN could lock the user out.
  testWidgets('turning PIN lock on asks for a new PIN despite a leftover one', (
    tester,
  ) async {
    final repository = await _openPrivacySettings(tester);
    await _tap(tester, '앱 잠금');
    await _tap(tester, 'PIN 잠금');

    expect(find.text('앱 잠금 PIN 설정'), findsOneWidget);
    expect(repository.load().appLockEnabled, isFalse);

    await _enterNewPin(tester, '2468', '다음');
    await _enterNewPin(tester, '2468', '설정');

    expect(repository.load().appLockEnabled, isTrue);
    expect(await repository.verifyAppLockPin('2468'), isTrue);
    expect(await repository.verifyAppLockPin('13579'), isFalse);
  });

  testWidgets('a new PIN needs four digits and the same PIN twice', (
    tester,
  ) async {
    final repository = await _openPrivacySettings(tester);
    await _tap(tester, '앱 잠금');
    await _tap(tester, 'PIN 잠금');

    await _enterNewPin(tester, '246', '다음');
    expect(find.text('PIN은 4자리 이상이어야 해요.'), findsOneWidget);
    expect(find.text('PIN을 4자리 이상 입력해 주세요.'), findsOneWidget);

    await _enterNewPin(tester, '8', '다음');
    expect(find.text('PIN을 한 번 더 입력해 주세요.'), findsOneWidget);
    await _enterNewPin(tester, '2469', '설정');
    expect(find.text('PIN이 일치하지 않아요. 다시 입력해 주세요.'), findsOneWidget);
    expect(repository.load().appLockEnabled, isFalse);
    expect(await repository.verifyAppLockPin('13579'), isTrue);

    await _enterNewPin(tester, '2468', '설정');
    expect(repository.load().appLockEnabled, isTrue);
    expect(await repository.verifyAppLockPin('2468'), isTrue);
  });

  testWidgets('changing the lock method needs the current PIN first', (
    tester,
  ) async {
    final repository = await _openPrivacySettings(tester, lock: _pinLock());

    await _tap(tester, '화면만 가리기');
    expect(find.text('PIN 확인'), findsOneWidget);
    await _tap(tester, '취소');
    expect(repository.load().appLockMethod, AppLockMethod.appPin);
    expect(await repository.verifyAppLockPin('13579'), isTrue);

    await _tap(tester, '화면만 가리기');
    await _enterPin(tester, '13579');
    expect(repository.load().appLockEnabled, isTrue);
    expect(repository.load().appLockMethod, AppLockMethod.noPin);
    expect(await repository.verifyAppLockPin('13579'), isFalse);
    expect(await repository.appLockPinLength(), isNull);
  });

  testWidgets('turning PIN lock off deletes the stored PIN', (tester) async {
    final repository = await _openPrivacySettings(tester, lock: _pinLock());

    await _tap(tester, '앱 잠금');
    await _enterPin(tester, '13579');

    expect(repository.load().appLockEnabled, isFalse);
    expect(await repository.verifyAppLockPin('13579'), isFalse);
    expect(await repository.appLockPinLength(), isNull);
  });

  for (final confirmed in [false, true]) {
    testWidgets('biometric unlock turns on only after the identity check: '
        '$confirmed', (tester) async {
      final repository = await _openPrivacySettings(
        tester,
        lock: _pinLock(),
        identityConfirmed: confirmed,
      );
      await _tap(tester, '생체인식 잠금 해제');
      expect(repository.load().appLockBiometricsEnabled, confirmed);
    });
  }

  testWidgets('biometric unlock turns off only after the current PIN', (
    tester,
  ) async {
    final repository = await _openPrivacySettings(
      tester,
      lock: _pinLock(biometrics: true),
    );
    await _tap(tester, '생체인식 잠금 해제');
    expect(find.text('PIN 확인'), findsOneWidget);
    await _tap(tester, '취소');
    expect(repository.load().appLockBiometricsEnabled, isTrue);

    await _tap(tester, '생체인식 잠금 해제');
    await _enterPin(tester, '13579');
    expect(repository.load().appLockBiometricsEnabled, isFalse);
  });
}

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

class _MemorySecureStorage extends FlutterSecureStorage {
  final _values = <String, String>{};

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
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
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
  }) async => _values[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _values.remove(key);
  }
}
