import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

const _pin = '2580';
const _portrait = Size(390, 844);

void main() {
  /// Opens the lock settings on a tall screen; the dialogs are then resized.
  Future<SettingsRepository> pump(WidgetTester tester, double scale) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1400);
    addTearDown(tester.view.reset);
    tester.platformDispatcher
      ..localesTestValue = const [Locale('ko')]
      ..textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '4.2.0',
      buildNumber: '420',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final repository = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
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
    return repository;
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  Finder key(String digit) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.widgetWithText(TextButton, digit),
  );

  Future<void> reach(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
  }

  Future<void> enter(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await reach(tester, key(digit));
      await tester.tap(key(digit));
      await tester.pump();
    }
  }

  Future<void> expectWholeKeypad(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final digit in '1234567890'.split('')) {
      await reach(tester, key(digit));
    }
    await enter(tester, '1');
    final backspace = find.byTooltip('한 자리 지우기');
    await reach(tester, backspace);
    await tester.tap(backspace);
    await tester.pump();
  }

  for (final size in const [Size(844, 390), Size(932, 430), Size(667, 375)]) {
    for (final scale in [0.8, 1.3]) {
      testWidgets(
        'both PIN dialogs work at ${size.width}x${size.height}, text $scale',
        (tester) async {
          final repository = await pump(tester, scale);
          await tapText(tester, '앱 잠금');
          await tapText(tester, 'PIN 잠금');
          for (final step in ['다음', '설정']) {
            await expectWholeKeypad(tester, size);
            await enter(tester, _pin);
            await tester.tap(find.widgetWithText(FilledButton, step));
            await tester.pumpAndSettle();
          }
          expect(repository.load().appLockEnabled, isTrue);
          expect(await repository.verifyAppLockPin(_pin), isTrue);

          tester.view.physicalSize = const Size(900, 1400);
          await tester.pumpAndSettle();
          await tapText(tester, '앱 잠금');
          expect(find.text('PIN 확인'), findsOneWidget);
          await expectWholeKeypad(tester, size);
          await enter(tester, _pin);
          await tester.pumpAndSettle();
          expect(repository.load().appLockEnabled, isFalse);
        },
      );
    }
  }

  testWidgets('the keypad keeps its portrait size', (tester) async {
    await pump(tester, 1);
    await tapText(tester, '앱 잠금');
    await tapText(tester, 'PIN 잠금');
    tester.view.physicalSize = _portrait;
    await tester.pumpAndSettle();
    final size = tester.getSize(key('1'));
    expect(size.width / size.height, moreOrLessEquals(1.45, epsilon: 0.01));
    expect(
      tester
          .getSize(
            find
                .descendant(
                  of: find.byType(AlertDialog),
                  matching: find.byType(Material),
                )
                .first,
          )
          .height,
      lessThan(_portrait.height),
    );
    expect(key('1').hitTestable(), findsOneWidget);
    expect(key('0').hitTestable(), findsOneWidget);
  });
}
