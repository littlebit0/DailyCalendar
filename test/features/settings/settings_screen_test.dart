import 'dart:async';

import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/ads/ads_allowed.dart';
import 'package:daily/features/ads/ads_consent.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';

/// The settings screen.
class _ConsentTool extends ConsentTool {
  var shown = 0;

  @override
  Future<void> update() async {}

  @override
  Future<bool> optionsRequired() async => true;

  @override
  Future<void> showOptions() async => shown++;
}

void main() {
  setUpDailyApp();

  for (final packageName in [
    'com.littlebit0.daily',
    'com.littlebit0.daily.test',
  ]) {
    testWidgets(
      'settings displays matching app version and build label: $packageName',
      (tester) async {
        SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
        FlutterSecureStorage.setMockInitialValues({});
        PackageInfo.setMockInitialValues(
          appName: 'Daily',
          packageName: packageName,
          version: '2.7.1',
          buildNumber: '1',
          buildSignature: '',
        );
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
              notificationServiceProvider.overrideWithValue(
                notificationService,
              ),
              syncServiceProvider.overrideWithValue(FakeSync()),
              eventRepositoryProvider.overrideWithValue(eventRepository),
              googleDriveAuthServiceProvider.overrideWithValue(authService),
              googleDriveSyncServiceProvider.overrideWithValue(
                driveSyncService,
              ),
            ],
            child: const MaterialApp(home: SettingsPage()),
          ),
        );
        await tester.pumpAndSettle();
        final aboutNavigation = find.byKey(
          const ValueKey('about-settings-navigation'),
        );
        await tester.dragUntilVisible(
          aboutNavigation,
          find.byType(ListView).first,
          const Offset(0, -520),
        );
        await tester.pumpAndSettle();
        await tester.tap(aboutNavigation);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView).last, const Offset(0, -2200));
        await tester.pumpAndSettle();

        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.data == '버전 2.7.1 (1) · 두 번 눌러 GitHub 열기' ||
                    widget.semanticsLabel == '버전 2.7.1 (1) · 두 번 눌러 GitHub 열기'),
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            packageName.endsWith('.test') ? 'Daily 테스트 버전' : 'Daily 버전',
          ),
          findsOneWidget,
        );
        final versionTile = find.byKey(
          const ValueKey('daily-version-github-link'),
        );
        expect(versionTile, findsOneWidget);
        expect(
          tester.widget<GestureDetector>(versionTile).onDoubleTap,
          isNotNull,
        );

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'Windows settings controls animate while persistence is still pending',
    (tester) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = _DelayedSettingsRepository(
        preferences: preferences,
      );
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
        find.byKey(const ValueKey('appearance-settings-navigation')),
      );
      await tester.pumpAndSettle();

      final settingsContext = tester.element(find.byType(SettingsPage).last);
      final container = ProviderScope.containerOf(settingsContext);
      final themeControl = find.byKey(const ValueKey('app-theme-mode-slider'));
      final indicator = find.descendant(
        of: themeControl,
        matching: find.byKey(
          const ValueKey('settings-capsule-selection-indicator'),
        ),
      );
      final renderedIndicator = find.descendant(
        of: indicator,
        matching: find.byType(Align),
      );
      final indicatorPressScale = find.descendant(
        of: indicator,
        matching: find.byKey(
          const ValueKey('settings-capsule-selection-press-scale'),
        ),
      );
      final renderedIndicatorPressScale = find.descendant(
        of: indicatorPressScale,
        matching: find.byType(ScaleTransition),
      );
      final darkThemeOption = find.descendant(
        of: themeControl,
        matching: find.byKey(const ValueKey('settings-capsule-option-2')),
      );
      expect(indicator, findsOneWidget);
      expect(renderedIndicator, findsOneWidget);
      expect(indicatorPressScale, findsOneWidget);
      expect(renderedIndicatorPressScale, findsOneWidget);
      expect(darkThemeOption, findsOneWidget);
      expect(
        find.descendant(of: themeControl, matching: find.byType(InkWell)),
        findsNWidgets(3),
      );
      final darkThemeSemantics = tester
          .widgetList<Semantics>(
            find.ancestor(
              of: darkThemeOption,
              matching: find.byType(Semantics),
            ),
          )
          .singleWhere(
            (widget) => widget.properties.inMutuallyExclusiveGroup == true,
          );
      expect(darkThemeSemantics.properties.selected, isFalse);
      expect(darkThemeSemantics.properties.button, isTrue);
      expect(
        tester
            .widget<Align>(renderedIndicator)
            .alignment
            .resolve(TextDirection.ltr)
            .x,
        -1,
      );

      final themeRect = tester.getRect(themeControl);
      final themeGesture = await tester.startGesture(
        Offset(themeRect.right - themeRect.width / 6, themeRect.center.dy),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      final pressedScale16 = tester
          .widget<ScaleTransition>(renderedIndicatorPressScale)
          .scale
          .value;
      final pressedX16 = tester
          .widget<Align>(renderedIndicator)
          .alignment
          .resolve(TextDirection.ltr)
          .x;
      expect(pressedScale16, greaterThan(0.93));
      expect(pressedScale16, lessThan(1));
      expect(pressedX16, greaterThan(-1));
      expect(pressedX16, lessThan(1));

      await tester.pump(const Duration(milliseconds: 34));
      final pressedScale50 = tester
          .widget<ScaleTransition>(renderedIndicatorPressScale)
          .scale
          .value;
      final pressedX50 = tester
          .widget<Align>(renderedIndicator)
          .alignment
          .resolve(TextDirection.ltr)
          .x;
      expect(pressedScale50, greaterThanOrEqualTo(0.93));
      expect(pressedScale50, lessThan(pressedScale16));
      expect(pressedX50, greaterThan(pressedX16));
      expect(pressedX50, lessThan(1));

      await themeGesture.up();
      await tester.pump();

      expect(settingsRepository.saveCalls, 0);
      expect(
        container.read(appSettingsProvider).themeMode,
        AppThemeMode.system,
      );
      await tester.pump(const Duration(milliseconds: 50));
      final midAnimationX = tester
          .widget<Align>(renderedIndicator)
          .alignment
          .resolve(TextDirection.ltr)
          .x;
      final releasedScale50 = tester
          .widget<ScaleTransition>(renderedIndicatorPressScale)
          .scale
          .value;
      expect(midAnimationX, greaterThan(pressedX50));
      expect(midAnimationX, lessThan(1));
      expect(releasedScale50, greaterThan(pressedScale50));

      await tester.pump(const Duration(milliseconds: 189));
      expect(settingsRepository.saveCalls, 0);
      expect(
        tester
            .widget<Align>(renderedIndicator)
            .alignment
            .resolve(TextDirection.ltr)
            .x,
        1,
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(settingsRepository.saveCalls, 1);
      expect(settingsRepository.hasPendingSave, isTrue);

      settingsRepository.releasePendingSave();
      await tester.pumpAndSettle();
      expect(container.read(appSettingsProvider).themeMode, AppThemeMode.dark);
      final selectedThemeSemantics = tester
          .widgetList<Semantics>(
            find.ancestor(
              of: darkThemeOption,
              matching: find.byType(Semantics),
            ),
          )
          .singleWhere(
            (widget) => widget.properties.inMutuallyExclusiveGroup == true,
          );
      expect(selectedThemeSemantics.properties.selected, isTrue);

      final cancelledThemeGesture = await tester.startGesture(
        tester.getCenter(darkThemeOption),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final cancelledThemePressedScale = tester
          .widget<ScaleTransition>(renderedIndicatorPressScale)
          .scale
          .value;
      expect(cancelledThemePressedScale, lessThan(1));
      await cancelledThemeGesture.moveBy(const Offset(0, kTouchSlop + 8));
      await tester.pump();
      expect(tester.widget<AnimatedScale>(indicatorPressScale).scale, 1);
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.widget<ScaleTransition>(renderedIndicatorPressScale).scale.value,
        greaterThan(cancelledThemePressedScale),
      );
      await cancelledThemeGesture.up();
      await tester.pumpAndSettle();
      expect(settingsRepository.saveCalls, 1);

      final secondaryThemeGesture = await tester.startGesture(
        tester.getCenter(darkThemeOption),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester.widget<ScaleTransition>(renderedIndicatorPressScale).scale.value,
        1,
      );
      await secondaryThemeGesture.up();
      await tester.pumpAndSettle();
      expect(settingsRepository.saveCalls, 1);

      settingsRepository.blockNextSave();
      final dragThemeRect = tester.getRect(themeControl);
      final horizontalThemeGesture = await tester.startGesture(
        Offset(
          dragThemeRect.right - dragThemeRect.width / 6,
          dragThemeRect.center.dy,
        ),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await horizontalThemeGesture.moveTo(dragThemeRect.center);
      await tester.pump();
      await horizontalThemeGesture.up();
      await tester.pump();
      expect(settingsRepository.saveCalls, 1);
      await tester.pump(const Duration(milliseconds: 239));
      expect(settingsRepository.saveCalls, 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(settingsRepository.saveCalls, 2);
      expect(settingsRepository.hasPendingSave, isTrue);
      expect(container.read(appSettingsProvider).themeMode, AppThemeMode.dark);
      settingsRepository.releasePendingSave();
      await tester.pumpAndSettle();
      expect(container.read(appSettingsProvider).themeMode, AppThemeMode.light);

      final lunarToggle = find.byKey(const ValueKey('show-lunar-dates-toggle'));
      final lunarPressScale = find.ancestor(
        of: lunarToggle,
        matching: find.byKey(const ValueKey('settings-switch-press-scale')),
      );
      final renderedLunarPressScale = find.descendant(
        of: lunarPressScale,
        matching: find.byType(ScaleTransition),
      );
      expect(lunarPressScale, findsOneWidget);
      expect(renderedLunarPressScale, findsOneWidget);
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isTrue);
      final cancelledLunarGesture = await tester.startGesture(
        tester.getCenter(lunarToggle),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final cancelledLunarPressedScale = tester
          .widget<ScaleTransition>(renderedLunarPressScale)
          .scale
          .value;
      expect(cancelledLunarPressedScale, lessThan(1));
      await cancelledLunarGesture.moveBy(const Offset(0, kTouchSlop + 8));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.widget<ScaleTransition>(renderedLunarPressScale).scale.value,
        greaterThan(cancelledLunarPressedScale),
      );
      await cancelledLunarGesture.up();
      await tester.pumpAndSettle();
      expect(settingsRepository.saveCalls, 2);
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isTrue);

      settingsRepository.blockNextSave();
      final lunarGesture = await tester.startGesture(
        tester.getCenter(lunarToggle),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      final lunarPressedScale16 = tester
          .widget<ScaleTransition>(renderedLunarPressScale)
          .scale
          .value;
      expect(lunarPressedScale16, greaterThan(0.985));
      expect(lunarPressedScale16, lessThan(1));

      await tester.pump(const Duration(milliseconds: 34));
      final lunarPressedScale50 = tester
          .widget<ScaleTransition>(renderedLunarPressScale)
          .scale
          .value;
      expect(lunarPressedScale50, greaterThanOrEqualTo(0.985));
      expect(lunarPressedScale50, lessThan(lunarPressedScale16));

      await lunarGesture.up();
      await tester.pump();

      expect(settingsRepository.saveCalls, 2);
      expect(container.read(appSettingsProvider).showLunarDates, isTrue);
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isFalse);
      await tester.pump(const Duration(milliseconds: 50));
      final lunarReleasedScale50 = tester
          .widget<ScaleTransition>(renderedLunarPressScale)
          .scale
          .value;
      expect(lunarReleasedScale50, greaterThan(lunarPressedScale50));
      await tester.pump(const Duration(milliseconds: 189));
      expect(settingsRepository.saveCalls, 2);
      await tester.pump(const Duration(milliseconds: 1));
      expect(settingsRepository.saveCalls, 3);
      expect(settingsRepository.hasPendingSave, isTrue);

      final weekStartControl = find.byKey(const ValueKey('week-start-toggle'));
      final weekStartRect = tester.getRect(weekStartControl);
      Object? saveError;
      await runZonedGuarded<Future<void>>(
        () => tester.tapAt(
          Offset(
            weekStartRect.right - weekStartRect.width / 4,
            weekStartRect.center.dy,
          ),
        ),
        (error, _) => saveError = error,
      );
      await tester.pump();
      expect(settingsRepository.saveCalls, 3);

      settingsRepository.releasePendingSave();
      settingsRepository.blockNextSave();
      settingsRepository.failNextSave();
      await tester.pump(const Duration(milliseconds: 240));
      expect(settingsRepository.saveCalls, 4);
      expect(container.read(appSettingsProvider).showLunarDates, isTrue);
      expect(container.read(appSettingsProvider).weekStartsOnMonday, isFalse);
      expect(settingsRepository.hasPendingSave, isTrue);

      settingsRepository.releasePendingSave();
      await tester.pump();
      // The failed save is reported on screen (#916), not thrown out of the control.
      expect(saveError, isNull);
      await tester.pumpAndSettle();
      expect(find.text('선택을 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
      expect(container.read(appSettingsProvider).weekStartsOnMonday, isFalse);
      expect(settingsRepository.load().weekStartsOnMonday, isFalse);
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isFalse);
      // 실패 뒤 다시 읽은 provider 값도 화면 스위치와 같아야 한다.
      expect(settingsRepository.load().showLunarDates, isFalse);
      expect(container.read(appSettingsProvider).showLunarDates, isFalse);
      final disposeGesture = await tester.startGesture(
        tester.getCenter(lunarToggle),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pumpWidget(const SizedBox.shrink());
      await disposeGesture.up();
      await tester.pump();
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'Windows lunar toggle persists the latest value after two rapid saves',
    (tester) async {
      final (container, settingsRepository) =
          await _pumpWindowsAppearanceSettings(tester);
      final lunarToggle = find.byKey(const ValueKey('show-lunar-dates-toggle'));

      expect(tester.widget<SwitchListTile>(lunarToggle).value, isTrue);
      await tester.tap(lunarToggle);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isFalse);

      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(lunarToggle);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isTrue);

      await tester.pump(const Duration(milliseconds: 139));
      expect(settingsRepository.saveCalls, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(settingsRepository.saveCalls, 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(settingsRepository.saveCalls, 1);

      settingsRepository.releasePendingSave();
      await tester.pumpAndSettle();

      expect(settingsRepository.saveCalls, 2);
      expect(settingsRepository.load().showLunarDates, isTrue);
      expect(container.read(appSettingsProvider).showLunarDates, isTrue);
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'Windows older save failure keeps a newer pending choice on screen (#916)',
    (tester) async {
      final (_, settingsRepository) = await _pumpWindowsAppearanceSettings(
        tester,
      );
      final adjacentToggle = find.byKey(
        const ValueKey('show-adjacent-month-dates-toggle'),
      );
      final lunarToggle = find.byKey(const ValueKey('show-lunar-dates-toggle'));
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isTrue);

      settingsRepository.failNextSave();
      await tester.tap(adjacentToggle);
      await tester.pump(const Duration(milliseconds: 240));
      expect(settingsRepository.saveCalls, 1);
      await tester.tap(lunarToggle);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isFalse);

      settingsRepository.releasePendingSave();
      await tester.pump();
      await tester.pump();
      expect(find.text('선택을 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
      // The newer lunar choice is still saving and must not flip back.
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isFalse);

      await tester.pumpAndSettle();
      expect(settingsRepository.load().showLunarDates, isFalse);
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'Windows delayed save publishes settings merged with an external change',
    (tester) async {
      final (container, settingsRepository) =
          await _pumpWindowsAppearanceSettings(tester);
      final lunarToggle = find.byKey(const ValueKey('show-lunar-dates-toggle'));

      await tester.tap(lunarToggle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(settingsRepository.saveCalls, 1);

      final externalBase = settingsRepository.load();
      await settingsRepository.saveWithoutDelay(
        externalBase.copyWith(weekStartsOnMonday: true),
        markSyncPending: false,
        changedFrom: externalBase,
      );
      expect(settingsRepository.load().showLunarDates, isTrue);
      expect(settingsRepository.load().weekStartsOnMonday, isTrue);

      settingsRepository.releasePendingSave();
      await tester.pumpAndSettle();

      final persisted = settingsRepository.load();
      final published = container.read(appSettingsProvider);
      expect(persisted.showLunarDates, isFalse);
      expect(persisted.weekStartsOnMonday, isTrue);
      expect(published.showLunarDates, isFalse);
      expect(published.weekStartsOnMonday, isTrue);
      expect(tester.widget<SwitchListTile>(lunarToggle).value, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets('wallpaper settings opens from root only on iOS: $platform', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = SettingsRepository(preferences: preferences);
      final auth = FakeGoogleDriveAuthService(account: null);
      final notifications = FakeNotification();
      final events = FakeEventRepository();
      const channel = MethodChannel('daily/wallpaper');
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(repository),
            notificationServiceProvider.overrideWithValue(notifications),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(events),
            googleDriveAuthServiceProvider.overrideWithValue(auth),
            googleDriveSyncServiceProvider.overrideWithValue(
              FakeGoogleDriveSyncService(
                authService: auth,
                eventRepository: events,
                notificationService: notifications,
                settingsRepository: repository,
              ),
            ),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.byKey(const ValueKey('wallpaper-settings-navigation'));
      expect(calls, isEmpty);
      if (platform == TargetPlatform.iOS) {
        expect(tile, findsOneWidget);
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(calls, ['openSettings']);
      } else {
        expect(tile, findsNothing);
      }
      final appearance = find.byKey(
        const ValueKey('appearance-settings-navigation'),
      );
      await tester.ensureVisible(appearance);
      await tester.pumpAndSettle();
      await tester.tap(appearance);
      await tester.pumpAndSettle();
      expect(tile, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('settings manages the four start screens in one control', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appStartView': AppStartView.quickView.name,
      'defaultCalendarView': CalendarViewMode.day.name,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository();
    final authService = FakeGoogleDriveAuthService();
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
      find.byKey(const ValueKey('appearance-settings-navigation')),
    );
    await tester.pumpAndSettle();

    final settingsList = find.byType(ListView).last;
    final monthNavigationControl = find.byKey(
      const ValueKey('month-navigation-mode-slider'),
    );
    await tester.dragUntilVisible(
      monthNavigationControl,
      settingsList,
      const Offset(0, -320),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(monthNavigationControl).dy,
      greaterThan(tester.getBottomLeft(find.text('이동 방식')).dy),
    );

    final startControl = find.byKey(const ValueKey('app-start-view-slider'));
    await tester.dragUntilVisible(
      startControl,
      settingsList,
      const Offset(0, -420),
    );
    await tester.pumpAndSettle();
    expect(startControl, findsOneWidget);
    expect(tester.getSize(startControl).width, 277);
    final startTitle = find.text('첫 화면');
    const startDescriptionText = '앱을 열었을 때 먼저 보여줄 화면';
    final startDescription = find.byWidgetPredicate(
      (widget) =>
          widget is Text && widget.semanticsLabel == startDescriptionText,
    );
    expect(startTitle, findsOneWidget);
    expect(startDescription, findsOneWidget);
    expect(tester.getSize(startTitle).width, greaterThan(40));
    expect(tester.getSize(startDescription).width, greaterThan(180));
    expect(
      tester.getTopLeft(startControl).dy,
      greaterThan(tester.getBottomLeft(startDescription).dy),
    );
    expect(
      find.byKey(const ValueKey('default-calendar-view-slider')),
      findsNothing,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsPage).last),
    );
    // Quick view, week, month and day, left to right.
    for (final (index, view) in const [
      (1, CalendarViewMode.week),
      (3, CalendarViewMode.day),
      (2, CalendarViewMode.month),
      (0, null),
    ]) {
      final rect = tester.getRect(startControl);
      await tester.tapAt(
        Offset(rect.left + rect.width * (index * 2 + 1) / 8, rect.center.dy),
      );
      await tester.pumpAndSettle();

      final stored = settingsRepository.load();
      expect(
        stored.appStartView,
        view == null ? AppStartView.quickView : AppStartView.calendar,
      );
      // Quick view keeps the calendar view chosen before it.
      final calendarView = view ?? CalendarViewMode.month;
      expect(stored.defaultCalendarView, calendarView);
      expect(container.read(calendarViewModeProvider), calendarView);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'Android compact start screen control stacks below readable copy',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final notificationService = FakeNotification();
      final eventRepository = FakeEventRepository();
      final authService = FakeGoogleDriveAuthService();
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
        find.byKey(const ValueKey('appearance-settings-navigation')),
      );
      await tester.pumpAndSettle();

      final settingsList = find.byType(ListView).last;
      final startControl = find.byKey(const ValueKey('app-start-view-slider'));
      await tester.dragUntilVisible(
        startControl,
        settingsList,
        const Offset(0, -420),
      );
      await tester.pumpAndSettle();

      final startTitle = find.text('첫 화면');
      const startDescriptionText = '앱을 열었을 때 먼저 보여줄 화면';
      final startDescription = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.semanticsLabel == startDescriptionText ||
                widget.data == startDescriptionText),
      );
      expect(tester.getSize(startTitle).width, greaterThan(40));
      expect(tester.getSize(startDescription).width, greaterThan(180));
      expect(tester.getSize(startControl).width, greaterThan(260));
      expect(
        tester.getTopLeft(startControl).dy,
        greaterThan(tester.getBottomLeft(startDescription).dy),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('settings keeps controls inline at macOS width', (tester) async {
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository();
    final authService = FakeGoogleDriveAuthService();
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
      find.byKey(const ValueKey('appearance-settings-navigation')),
    );
    await tester.pumpAndSettle();
    final startControl = find.byKey(const ValueKey('app-start-view-slider'));
    await tester.dragUntilVisible(
      startControl,
      find.byType(ListView).last,
      const Offset(0, -420),
    );
    await tester.pumpAndSettle();

    final controlRect = tester.getRect(startControl);
    final titleRect = tester.getRect(find.text('첫 화면'));
    expect(controlRect.width, 248);
    expect(controlRect.left, greaterThan(titleRect.right));
    // The description below the title may take two lines beside the list.
    final copyRect = titleRect.expandToInclude(
      tester.getRect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.semanticsLabel ?? widget.data) == '앱을 열었을 때 먼저 보여줄 화면',
        ),
      ),
    );
    expect((controlRect.center.dy - copyRect.center.dy).abs(), lessThan(16));

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('settings rows keep icons and layout at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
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
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    void expectVisibleRowsHaveIcons() {
      for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
        expect(tile.leading, isNotNull);
      }
      for (final tile in tester.widgetList<SwitchListTile>(
        find.byType(SwitchListTile),
      )) {
        expect(tile.secondary, isNotNull);
      }
      expect(tester.takeException(), isNull);
    }

    expectVisibleRowsHaveIcons();
    expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
    expect(find.byIcon(Icons.account_circle_outlined), findsOneWidget);
    expect(find.byKey(const ValueKey('siri-shortcut-setup')), findsOneWidget);
    const siriDescription =
        '시그널은 Siri로 Daily에 말하는 기능이에요. 시그널 단축어를 추가하고 Siri에서 Daily 명령을 사용해요.';
    final responsiveDescription = find.byWidgetPredicate(
      (widget) => widget is Text && widget.semanticsLabel == siriDescription,
    );
    expect(responsiveDescription, findsOneWidget);
    final renderedDescription = tester
        .widget<Text>(responsiveDescription)
        .data!;
    expect(renderedDescription, contains('\n'));
    expect(
      renderedDescription.replaceAll('\u2060', '').replaceAll('\n', ' '),
      siriDescription,
    );

    final mainList = find.byType(ListView);
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('about-settings-navigation')),
      mainList,
      const Offset(0, -520),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('about-settings-navigation')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.bug_report_outlined), findsOneWidget);
    expectVisibleRowsHaveIcons();

    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.dragUntilVisible(
      find.byKey(const ValueKey('notification-settings-navigation')),
      mainList,
      const Offset(0, 560),
    );
    final notificationSettingsTile = find.byKey(
      const ValueKey('notification-settings-navigation'),
    );
    await tester.ensureVisible(notificationSettingsTile);
    await tester.pumpAndSettle();
    await tester.tap(notificationSettingsTile);
    await tester.pumpAndSettle();
    expect(find.text('알림 테스트'), findsNothing);
    expect(
      find.byKey(const ValueKey('system-notification-settings')),
      findsOneWidget,
    );
    expect(find.text('기본 일정 알림'), findsOneWidget);
    expectVisibleRowsHaveIcons();
    final notificationList = find.byType(ListView);
    for (var index = 0; index < 4; index++) {
      await tester.drag(notificationList, const Offset(0, -520));
      await tester.pumpAndSettle();
      expectVisibleRowsHaveIcons();
    }

    await tester.pageBack();
    await tester.pumpAndSettle();
    final accountSettingsTile = find.byKey(
      const ValueKey('account-settings-navigation'),
    );
    await Scrollable.ensureVisible(
      tester.element(accountSettingsTile),
      alignment: 0.45,
    );
    await tester.pumpAndSettle();
    await tester.tap(accountSettingsTile);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
    expect(find.byIcon(Icons.cloud_done_outlined), findsOneWidget);
    expectVisibleRowsHaveIcons();

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('privacy settings opt in and delete queued analytics', (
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
    final analytics = FakeProductAnalytics();
    final driveSyncService = FakeGoogleDriveSyncService(
      authService: authService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );

    final consentTool = _ConsentTool();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          productAnalyticsProvider.overrideWithValue(analytics),
          adsAllowedProvider.overrideWithValue(true),
          adsConsentProvider.overrideWithValue(AdsConsent(consentTool)),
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
    await tester.tap(find.byKey(const ValueKey('anonymous-analytics-toggle')));
    await tester.pump();
    expect(analytics.enabled, isTrue);

    await tester.tap(find.byKey(const ValueKey('delete-analytics-data')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pumpAndSettle();
    expect(analytics.deleteCalls, 1);
    expect(find.text('전송 대기 분석 데이터를 삭제했어요.'), findsOneWidget);

    // The message above would hide it.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ad-consent-options')));
    await tester.pumpAndSettle();
    expect(consentTool.shown, 1);

    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final launched = <String>[];
    var browserOpens = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'launch') return true;
      launched.add((call.arguments as Map)['url'] as String);
      if (!browserOpens) throw PlatformException(code: 'no browser');
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    // The message above would hide the next one.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    final policy = find.byKey(const ValueKey('privacy-policy-link'));
    await tester.tap(policy);
    await tester.pumpAndSettle();
    expect(launched, ['https://dailycalender-privacy.netlify.app/']);
    expect(find.text('링크를 열지 못했어요.'), findsNothing);

    browserOpens = false;
    await tester.tap(policy);
    await tester.pumpAndSettle();
    expect(find.text('링크를 열지 못했어요.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<(ProviderContainer, _DelayedSettingsRepository)>
_pumpWindowsAppearanceSettings(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
  FlutterSecureStorage.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final settingsRepository = _DelayedSettingsRepository(
    preferences: preferences,
  );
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
    find.byKey(const ValueKey('appearance-settings-navigation')),
  );
  await tester.pumpAndSettle();

  final container = ProviderScope.containerOf(
    tester.element(find.byType(SettingsPage).last),
  );
  return (container, settingsRepository);
}

class _DelayedSettingsRepository extends SettingsRepository {
  _DelayedSettingsRepository({required super.preferences});

  var _saveGate = Completer<void>();
  var _failNextSave = false;
  var saveCalls = 0;

  bool get hasPendingSave => !_saveGate.isCompleted;

  void releasePendingSave() {
    if (!_saveGate.isCompleted) {
      _saveGate.complete();
    }
  }

  void blockNextSave() {
    if (!_saveGate.isCompleted) {
      throw StateError('The current settings save is still pending.');
    }
    _saveGate = Completer<void>();
  }

  void failNextSave() {
    _failNextSave = true;
  }

  Future<void> saveWithoutDelay(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) {
    return super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }

  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) async {
    saveCalls += 1;
    final gate = _saveGate;
    final shouldFail = _failNextSave;
    _failNextSave = false;
    await gate.future;
    if (shouldFail) {
      throw StateError('settings save failed');
    }
    await super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }
}
