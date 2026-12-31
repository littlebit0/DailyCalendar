import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<(SettingsRepository, _Notifications)> open(
    WidgetTester tester, {
    required bool available,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1800);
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
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final repository = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
      secureStorage: _MemorySecureStorage(),
      digestAvailable: available,
    );
    final notifications = _Notifications();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
          notificationServiceProvider.overrideWithValue(notifications),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('notification-settings-navigation')),
    );
    await tester.pumpAndSettle();
    return (repository, notifications);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('without a digest server nothing new is shown', (tester) async {
    await open(tester, available: false);
    expect(find.text('아침 브리핑'), findsOneWidget);
    expect(find.text('저녁 브리핑'), findsNothing);
    expect(find.text('AI 일정 정리'), findsNothing);
  });

  testWidgets('the AI text needs consent each time it is turned on', (
    tester,
  ) async {
    final (repository, notifications) = await open(tester, available: true);
    await tap(tester, 'AI 일정 정리');
    expect(find.textContaining('Google Gemini'), findsOneWidget);
    await tap(tester, '취소');
    expect(repository.load().aiDigestEnabled, isFalse);
    expect(notifications.calls, isEmpty);

    await tap(tester, 'AI 일정 정리');
    await tap(tester, '동의하고 켜기');
    expect(repository.load().aiDigestEnabled, isFalse, reason: '나이 확인 전');
    await tap(tester, '만 18세 이상이에요');
    await tap(tester, '동의하고 켜기');
    expect(repository.load().aiDigestEnabled, isTrue);
    expect(notifications.calls, ['schedule']);

    await tap(tester, 'AI 일정 정리');
    expect(repository.load().aiDigestEnabled, isFalse);
  });

  testWidgets('the consent text fits a small phone with large text', (
    tester,
  ) async {
    await open(tester, available: true);
    await tap(tester, 'AI 일정 정리');
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tap(tester, '만 18세 이상이에요');
    await tap(tester, '동의하고 켜기');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the evening briefing outlives the morning one', (tester) async {
    final (repository, notifications) = await open(tester, available: true);
    expect(find.text('저녁 브리핑 시간'), findsNothing);
    await tap(tester, '저녁 브리핑');
    expect(repository.load().eveningBriefingEnabled, isTrue);
    expect(find.text('저녁 브리핑 시간'), findsOneWidget);
    expect(repository.load().eveningBriefingHour, 21);
    await tap(tester, '아침 브리핑');
    await tap(tester, '저녁 브리핑');
    expect(notifications.calls, ['schedule', 'schedule', 'cancel']);
  });
}

class _Notifications implements NotificationService {
  final calls = <String>[];

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async => calls.add('schedule');

  @override
  Future<void> cancelMorningBriefing() async => calls.add('cancel');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
