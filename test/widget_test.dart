import 'dart:async';
import 'dart:convert';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/presentation/university_course_page.dart';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/core/calendar/calendar_event_ordering.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/academic/university_directory.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/apple_account.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/analytics/product_analytics.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/lms/lms_credentials_store.dart';
import 'package:daily/core/lms/lms_sync_service.dart';
import 'package:daily/core/diagnostics/startup_timing.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/security/biometric_auth_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/core/theme/event_completion_style.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:daily/features/events/presentation/event_completion_action.dart';
import 'package:daily/features/search/presentation/search_page.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:daily/features/calendar/widgets/calendar_month_grid.dart';
import 'package:daily/features/calendar/widgets/schedule_timeline_view.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/settings/application/account_removal_service.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:daily/features/settings/presentation/academic_profile_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:local_auth/local_auth.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/university_regions_override.dart';

Future<void> _openWelcomeStartPage(WidgetTester tester) async {
  for (var step = 0; step < 8; step += 1) {
    if (find.text('로컬로 시작').evaluate().isNotEmpty) return;
    final continueButton = find.text('계속');
    if (continueButton.evaluate().isNotEmpty) {
      await tester.tap(continueButton.first);
      await tester.pumpAndSettle();
      continue;
    }
    final laterButton = find.text('나중에');
    final defaultsButton = find.text('기본으로만 사용');
    if (defaultsButton.evaluate().isNotEmpty) {
      await tester.tap(defaultsButton);
      await tester.pumpAndSettle();
      continue;
    }
    if (laterButton.evaluate().isNotEmpty) {
      await tester.tap(laterButton.first);
      await tester.pumpAndSettle();
      continue;
    }
    break;
  }
  expect(find.text('로컬로 시작'), findsOneWidget);
}

void main() {
  late UniversityDirectory universityDirectory;
  setUpAll(() async {
    // Decode the real directory outside the fake widget clock. Interactive
    // tests still use the complete bundled corpus, with no network access.
    universityDirectory = await UniversityDirectory.load();
  });
  setUp(() {
    // The fake clock never finishes real file access in the app folder.
    PathProviderPlatform.instance = _NoAppFolder();
    // Calendar tests are independent of the separately tested update catalog.
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '3.3.0',
      buildNumber: '330',
      buildSignature: '',
    );
    TestWidgetsFlutterBinding.instance.platformDispatcher.localesTestValue =
        const [Locale('ko')];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('daily/android_alarms'),
          (call) async => switch (call.method) {
            'authorizationState' || 'requestAuthorization' => 'authorized',
            _ => null,
          },
        );
  });

  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearLocalesTestValue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('daily/android_alarms'),
          null,
        );
  });

  test('quick Todo columns stay two on iOS and respond to macOS width', () {
    expect(quickTodoColumnCountForPlatform(TargetPlatform.iOS, 320), 2);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.iOS, 1024), 2);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.macOS, 560), 1);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.macOS, 700), 2);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.macOS, 1000), 3);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.windows, 560), 1);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.windows, 700), 2);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.windows, 1000), 3);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.android, 430), 2);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.android, 600), 2);
    expect(quickTodoColumnCountForPlatform(TargetPlatform.android, 1000), 3);
  });

  test('Android adaptive window classes follow shortest-side breakpoints', () {
    expect(
      dailyWindowClassFor(const Size(599, 1200)),
      DailyWindowClass.compact,
    );
    expect(dailyWindowClassFor(const Size(600, 1200)), DailyWindowClass.medium);
    expect(dailyWindowClassFor(const Size(839, 1400)), DailyWindowClass.medium);
    expect(
      dailyWindowClassFor(const Size(840, 1400)),
      DailyWindowClass.expanded,
    );
  });

  test(
    'calendar pointer navigation covers supported phone and desktop OSes',
    () {
      expect(supportsCalendarPointerNavigation(TargetPlatform.android), isTrue);
      expect(supportsCalendarPointerNavigation(TargetPlatform.iOS), isTrue);
      expect(supportsCalendarPointerNavigation(TargetPlatform.macOS), isTrue);
      expect(supportsCalendarPointerNavigation(TargetPlatform.windows), isTrue);
      expect(supportsCalendarPointerNavigation(TargetPlatform.linux), isTrue);
      expect(
        supportsCalendarPointerNavigation(TargetPlatform.fuchsia),
        isFalse,
      );
    },
  );

  test(
    'every desktop uses desktop text scales instead of phone scales (#1541)',
    () {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        expect(
          [
            for (final size in AppTextSize.values)
              appTextScaleForPlatform(size, platform),
          ],
          [1.0, 1.15, 1.3],
        );
      }
      expect(
        appTextScaleForPlatform(AppTextSize.basic, TargetPlatform.iOS),
        0.8,
      );
      expect(
        appTextScaleForPlatform(AppTextSize.extraLarge, TargetPlatform.iOS),
        1.15,
      );
    },
  );

  test('device text size multiplies the app text size up to 1.3', () {
    double scale(AppTextSize size, double system, TargetPlatform platform) =>
        effectiveAppTextScale(
          appScale: appTextScaleForPlatform(size, platform),
          systemScale: system,
          platform: platform,
        );

    // System default keeps today's scales.
    expect(scale(AppTextSize.basic, 1.0, TargetPlatform.iOS), 0.8);
    expect(scale(AppTextSize.large, 1.0, TargetPlatform.android), 1.0);
    expect(scale(AppTextSize.extraLarge, 1.0, TargetPlatform.iOS), 1.15);
    expect(scale(AppTextSize.basic, 1.0, TargetPlatform.macOS), 1.0);
    expect(scale(AppTextSize.extraLarge, 1.0, TargetPlatform.windows), 1.3);
    // Device size is multiplied in.
    expect(
      scale(AppTextSize.basic, 1.35, TargetPlatform.iOS),
      closeTo(1.08, 1e-9),
    );
    // Large device sizes stop at 1.3.
    for (final system in [1.35, 2.0, 3.1]) {
      for (final size in AppTextSize.values) {
        expect(
          scale(size, system, TargetPlatform.iOS),
          lessThanOrEqualTo(maxEffectiveAppTextScale),
        );
      }
      expect(scale(AppTextSize.large, system, TargetPlatform.android), 1.3);
      expect(scale(AppTextSize.extraLarge, system, TargetPlatform.macOS), 1.3);
    }
    // Small device sizes never go below the app's basic scale.
    expect(scale(AppTextSize.basic, 0.85, TargetPlatform.android), 0.8);
    expect(scale(AppTextSize.basic, 0.85, TargetPlatform.windows), 1.0);
  });

  for (final system in [1.0, 1.35, 2.0, 3.1]) {
    testWidgets('phone month calendar applies device text size $system', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = system;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
        'appTextSize': AppTextSize.large.name,
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      final context = tester.element(
        find.byKey(const ValueKey('android-calendar-toolbar')),
      );
      expect(
        MediaQuery.textScalerOf(context).scale(10),
        closeTo(10 * (system > 1.3 ? 1.3 : system), 1e-9),
      );
      expect(tester.takeException(), isNull);

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test('Android and Windows expose the adjacent-month date setting', () {
    expect(supportsAdjacentMonthDateSetting(TargetPlatform.android), isTrue);
    expect(supportsAdjacentMonthDateSetting(TargetPlatform.windows), isTrue);
    expect(supportsAdjacentMonthDateSetting(TargetPlatform.linux), isTrue);
  });

  testWidgets(
    'Android phone uses the mobile date header and unified navigation',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          monthNavigationMode: MonthNavigationMode.horizontal,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('android-horizontal-month-indicator')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('android-calendar-toolbar')),
        findsOneWidget,
      );
      expect(find.byTooltip('이전'), findsNothing);
      expect(find.byTooltip('다음'), findsNothing);
      expect(find.byTooltip('LLM'), findsNothing);
      expect(find.byTooltip('Siri'), findsNothing);
      final track = find.byKey(const ValueKey('bottom-mode-track'));
      final compactSize = tester.getSize(track);
      expect(compactSize.height, 42);
      await tester.tap(find.byTooltip('주간'));
      await tester.pumpAndSettle();
      expect(tester.getSize(track).height, 50);
      expect(tester.getSize(track).width, greaterThan(compactSize.width));
      await tester.tap(find.byTooltip('검색'));
      await tester.pumpAndSettle();
      expect(tester.getSize(track), compactSize);
      expect(tester.takeException(), isNull);

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('the search button shows the search field in quick view', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appStartView': AppStartView.quickView.name,
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '제목, 메모, 장소 검색'), findsNothing);
    await tester.tap(find.byTooltip('검색').first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '제목, 메모, 장소 검색'), findsOneWidget);
    // Closing leaves quick view as it was.
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '제목, 메모, 장소 검색'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<ProviderContainer> pumpQuickViewSearch(
    WidgetTester tester,
    List<CalendarEvent> events,
    Size size,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appStartView': AppStartView.quickView.name,
    });
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(preferences: preferences),
          ),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            _FakeEventRepository(events: events, searchable: true),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(MonthCalendarPage)),
    );
  }

  CalendarEvent searchableEvent(String id, String title, DateTime start) =>
      CalendarEvent(
        id: id,
        title: title,
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: start,
        updatedAt: start,
      );

  testWidgets('picking a quick-view search result opens it on the calendar', (
    tester,
  ) async {
    final target = DateTime(2031, 3, 15, 10);
    final container = await pumpQuickViewSearch(tester, [
      searchableEvent('hit', '검색대상회의', target),
    ], const Size(390, 844));
    expect(
      find.byKey(const ValueKey('calendar-content-repaint-boundary')),
      findsNothing,
      reason: 'starts in quick view',
    );
    await tester.tap(find.byTooltip('검색').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '제목, 메모, 장소 검색'),
      '검색대상',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('검색대상회의'), findsOneWidget);

    await tester.tap(find.text('검색대상회의'));
    await tester.pumpAndSettle();

    expect(container.read(selectedDateProvider), DateTime(2031, 3, 15));
    expect(container.read(visibleMonthProvider), DateTime(2031, 3));
    expect(find.widgetWithText(TextField, '제목, 메모, 장소 검색'), findsNothing);
    expect(
      find.byKey(const ValueKey('calendar-content-repaint-boundary')),
      findsOneWidget,
      reason: 'the result is shown on the calendar, not in quick view',
    );
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('quick-view search results do not overflow a short window', (
    tester,
  ) async {
    final start = DateTime(2031, 3, 15, 10);
    final events = [
      for (var i = 0; i < 12; i++)
        searchableEvent('e$i', '긴결과일정$i', start.add(Duration(days: i))),
    ];
    await pumpQuickViewSearch(tester, events, const Size(667, 375));
    await tester.tap(find.byTooltip('검색').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '제목, 메모, 장소 검색'),
      '긴결과',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    // The latest date comes first.
    expect(find.textContaining('긴결과일정11'), findsOneWidget);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('calendar search shows a failure with retry, not "no results"', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final repository = _FakeEventRepository()..searchFailures = 1;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(repository),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('검색').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '제목, 메모, 장소 검색'),
      '회의',
    );
    // Typing starts the (debounced) search.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('검색하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
    expect(find.text('검색 결과가 없어요.'), findsNothing);

    await tester.tap(find.text('다시 시도'));
    await tester.pumpAndSettle();
    expect(repository.searchCalls, greaterThanOrEqualTo(2));
    expect(find.text('검색하지 못했어요. 다시 시도해 주세요.'), findsNothing);
    expect(find.text('검색 결과가 없어요.'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (platform, expectsSiriCalls) in [
    (TargetPlatform.iOS, true),
    (TargetPlatform.macOS, true),
    (TargetPlatform.android, false),
    (TargetPlatform.windows, false),
    (TargetPlatform.linux, false),
  ]) {
    testWidgets(
      '${platform.name} ${expectsSiriCalls ? 'reads' : 'never calls'} the '
      'Siri event channel on start and resume',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const siriChannel = MethodChannel('daily/siri_event_changes');
        final siriCalls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(siriChannel, (call) async {
              siriCalls.add(call.method);
              return const <Object?>[];
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(siriChannel, null),
        );
        SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
        final preferences = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(
                SettingsRepository(preferences: preferences),
              ),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(_FakeSync()),
              eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        final callsBeforeResume = siriCalls.length;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();

        if (expectsSiriCalls) {
          expect(siriCalls.length, greaterThan(callsBeforeResume));
          expect(siriCalls.toSet(), {'pendingChanges'});
        } else {
          expect(siriCalls, isEmpty);
        }
        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('a Siri change whose reminder fails still replaces the alarm and '
      'is not acknowledged (#924)', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const siriChannel = MethodChannel('daily/siri_event_changes');
    final siriCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(siriChannel, (call) async {
          siriCalls.add(call.method);
          return call.method == 'pendingChanges'
              ? <Object?>[
                  <Object?, Object?>{
                    'token': 'token-1',
                    'eventId': 'siri-edit',
                  },
                ]
              : null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(siriChannel, null),
    );
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final preferences = await SharedPreferences.getInstance();
    final start = DateTime.now().add(const Duration(days: 1));
    // Siri turned the alarm off: scheduleEventAlarm is what removes it.
    final edited = CalendarEvent(
      id: 'siri-edit',
      title: 'Siri edit',
      startAt: start,
      endAt: start.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: 1,
      createdAt: start,
      updatedAt: start,
    );
    final alarms = _RecordingAlarms();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(preferences: preferences),
          ),
          notificationServiceProvider.overrideWithValue(
            _FakeNotification(failScheduleEventReminder: true),
          ),
          alarmServiceProvider.overrideWithValue(alarms),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            _FindableEventRepository([edited]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(siriCalls, contains('pendingChanges'));
    expect(alarms.scheduled, contains('siri-edit'));
    expect(siriCalls, isNot(contains('acknowledgeChanges')));
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a local-only user still reports both startup milestones once', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    StartupTiming.resetClaims();
    addTearDown(StartupTiming.resetClaims);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final preferences = await SharedPreferences.getInstance();
    final records = <AnalyticsRecord>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(preferences: preferences),
          ),
          productAnalyticsProvider.overrideWithValue(
            _RecordingAnalytics(records),
          ),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    final milestones = [
      for (final record in records)
        if (record.name == AnalyticsEventName.startupMilestone)
          record.attributes['milestone'],
    ];
    expect(
      milestones,
      containsAll(['firstCalendarFrame', 'localCalendarReady']),
    );
    expect(milestones.toSet().length, milestones.length, reason: 'once each');
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      '${platform.name} resizes calendar navigation without losing date or view',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'defaultCalendarView': 'month',
        });
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(preferences: preferences);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settingsRepository),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(_FakeSync()),
              visibleMonthProvider.overrideWith((ref) => DateTime(2026, 9)),
              selectedDateProvider.overrideWith((ref) => DateTime(2026, 9, 17)),
              eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();

        final element = tester.element(find.byType(MonthCalendarPage));
        final container = ProviderScope.containerOf(element);
        final date = DateTime(2026, 9, 17);
        container.read(selectedDateProvider.notifier).state = date;
        container.read(visibleMonthProvider.notifier).state = DateTime(2026, 9);
        for (final layout in WeekDayLayoutMode.values) {
          container.read(appSettingsProvider.notifier).state = container
              .read(appSettingsProvider)
              .copyWith(weekDayLayoutMode: layout);
          for (final mode in CalendarViewMode.values) {
            container.read(calendarViewModeProvider.notifier).state = mode;
            for (final size in [
              const Size(667, 375),
              const Size(720, 390),
              const Size(900, 390),
              const Size(1200, 800),
              const Size(600, 800),
              const Size(390, 844),
            ]) {
              tester.view.physicalSize = size;
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('macos-calendar-toolbar')),
                size.width >= dailyCalendarWideMinWidth
                    ? findsOneWidget
                    : findsNothing,
              );
              expect(container.read(calendarViewModeProvider), mode);
              expect(container.read(selectedDateProvider), date);
              expect(container.read(visibleMonthProvider), DateTime(2026, 9));
              expect(tester.takeException(), isNull);
            }
          }
        }
        tester.view.physicalSize = const Size(720, 390);
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        container.read(calendarViewModeProvider.notifier).state =
            CalendarViewMode.month;
        tester.view.physicalSize = const Size(1200, 800);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('calendar-event-sidebar')),
          findsOneWidget,
        );
        tester.view.physicalSize = const Size(840, 390);
        tester.view.padding = const FakeViewPadding(
          left: 60,
          right: 60,
          bottom: 21,
        );
        addTearDown(tester.view.resetPadding);
        // The exit animation must reserve actual usable width immediately,
        // including when SafeArea removes padding from descendant MediaQuery.
        for (final elapsed in [
          Duration.zero,
          const Duration(milliseconds: 80),
          const Duration(milliseconds: 80),
          const Duration(milliseconds: 80),
        ]) {
          await tester.pump(elapsed);
          expect(
            tester
                .getSize(
                  find.byKey(
                    const ValueKey('calendar-content-repaint-boundary'),
                  ),
                )
                .width,
            greaterThanOrEqualTo(400),
          );
          expect(tester.takeException(), isNull);
        }
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('macos-calendar-toolbar')),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('빠른 보기'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('quick-view-pointer-navigation')),
          findsWidgets,
        );
        tester.view.padding = const FakeViewPadding(
          left: 61,
          right: 61,
          bottom: 21,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('macos-calendar-toolbar')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('quick-view-pointer-navigation')),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('Android wide tablet reuses desktop navigation', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('android-tablet-content-frame')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('macos-calendar-toolbar')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('calendar-event-sidebar')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android expanded tablet uses the calendar detail sidebar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('android-tablet-content-frame')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('calendar-event-sidebar')),
      findsOneWidget,
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('calendar-event-sidebar')))
          .width,
      360,
    );
    expect(tester.takeException(), isNull);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'schedule view scrolls time vertically and changes week horizontally',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'week',
        'weekDayLayoutMode': 'schedule',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            // The week before a daylight-saving change, whatever today is.
            selectedDateProvider.overrideWith((ref) => DateTime(2026, 3, 4)),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('schedule-timeline')), findsWidgets);
      expect(
        find.byKey(const ValueKey('schedule-all-day-toggle')),
        findsWidgets,
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );
      final initialDate = container.read(selectedDateProvider);
      final timeScroll = find
          .byKey(const ValueKey('schedule-time-scroll'))
          .first;
      final scrollable = tester.widget<SingleChildScrollView>(timeScroll);
      // The opening position follows the wall clock (#889); start from 07:00
      // so a late-evening run still has room to scroll down.
      scrollable.controller!.jumpTo(7 * 64);
      await tester.pump();
      final initialOffset = scrollable.controller!.offset;
      await tester.drag(timeScroll, const Offset(0, -180));
      await tester.pumpAndSettle();

      expect(scrollable.controller!.offset, greaterThan(initialOffset));
      expect(container.read(selectedDateProvider), initialDate);

      await tester.tap(
        find.byKey(const ValueKey('schedule-all-day-toggle')).first,
      );
      await tester.pump();
      expect(find.byIcon(Icons.horizontal_rule_rounded), findsWidgets);

      await tester.drag(
        find.byKey(const ValueKey('schedule-timeline')).first,
        const Offset(-280, 0),
      );
      await tester.pumpAndSettle();

      expect(
        calendarDayDifference(
          container.read(selectedDateProvider),
          initialDate,
        ),
        7,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'holding a dragged week event at the edge advances multiple weeks',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'week',
        'weekDayLayoutMode': 'list',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final now = DateTime(2026, 3, 4);
      final startAt = DateTime(2026, 3, 4, 9);
      final event = CalendarEvent(
        id: 'edge-drag-event',
        title: '가장자리 이동 일정',
        startAt: startAt,
        endAt: startAt.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: now,
        updatedAt: now,
      );
      final eventRepository = _RecordingStreamingEventRepository([event]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            // The week before a daylight-saving change, whatever today is.
            selectedDateProvider.overrideWith((ref) => DateTime(2026, 3, 4)),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );
      final initialDate = container.read(selectedDateProvider);
      final eventTitle = find.textContaining('가장자리 이동 일정').first;
      expect(eventTitle, findsOneWidget);

      final start = tester.getCenter(eventTitle);
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 350));
      await gesture.moveTo(Offset(391, start.dy));

      await tester.pump(const Duration(milliseconds: 710));
      expect(
        calendarDayDifference(
          container.read(selectedDateProvider),
          initialDate,
        ),
        7,
      );

      await tester.pump(const Duration(milliseconds: 700));
      expect(
        calendarDayDifference(
          container.read(selectedDateProvider),
          initialDate,
        ),
        14,
      );

      await tester.pump(const Duration(milliseconds: 250));
      final targetDate = DateTime(2026, 3, 18);
      final targetPanel = find.byKey(
        ValueKey(
          'week-day-panel-${targetDate.year}-${targetDate.month}-${targetDate.day}',
        ),
      );
      expect(targetPanel, findsOneWidget);
      await gesture.moveTo(tester.getCenter(targetPanel));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(eventRepository.savedEvents, hasLength(1));
      final moved = eventRepository.savedEvents.single;
      expect(
        DateTime(moved.startAt.year, moved.startAt.month, moved.startAt.day),
        DateTime(targetDate.year, targetDate.month, targetDate.day),
      );
      expect(moved.startAt.hour, event.startAt.hour);
      expect(moved.startAt.minute, event.startAt.minute);
      expect(moved.endAt.difference(moved.startAt), const Duration(hours: 1));

      await tester.pump(const Duration(milliseconds: 800));
      expect(
        calendarDayDifference(
          container.read(selectedDateProvider),
          initialDate,
        ),
        14,
      );

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('week list opens an insertion gap while reordering', (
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
      'defaultCalendarView': 'week',
      'weekDayLayoutMode': 'list',
      // Keep this two-event drag fixture independent of today's holidays.
      'calendarShowHolidays': false,
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    CalendarEvent event(String id, int hour) => CalendarEvent(
      id: id,
      title: id,
      startAt: DateTime(day.year, day.month, day.day, hour),
      endAt: DateTime(day.year, day.month, day.day, hour + 1),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: now,
      updatedAt: now,
    );
    final first = event('week-reorder-first', 9);
    final second = event('week-reorder-second', 10).copyWith(completed: true);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            _RecordingStreamingEventRepository([first, second]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    final dateKey =
        '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
    final firstDrag = find.byKey(
      ValueKey('week-event-drag-${first.id}@$dateKey'),
    );
    final secondDrag = find.byKey(
      ValueKey('week-event-drag-${second.id}@$dateKey'),
    );
    final firstRect = tester.getRect(firstDrag);
    final firstTop = firstRect.top;
    final gesture = await tester.startGesture(tester.getCenter(secondDrag));
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(Offset(firstRect.center.dx, firstRect.top + 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    final firstGap = find.byKey(
      ValueKey('week-event-gap-${day.toIso8601String()}-0'),
    );
    expect(tester.getSize(firstGap).height, greaterThan(30));
    expect(tester.getTopLeft(firstDrag).dy, greaterThan(firstTop + 30));

    // #857: another date's order is merged in while the drag is in progress.
    final mergedOrder = CalendarManualEventOrder(
      eventKeys: const ['from-another-device'],
      updatedAt: now,
      deviceId: 'other-device',
    );
    await settingsRepository.updateLatest(
      (latest) => latest.copyWith(
        calendarManualEventOrders: {
          ...latest.calendarManualEventOrders,
          '2020-01-01': mergedOrder,
        },
      ),
    );

    await gesture.up();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpAndSettle();

    final savedOrder = settingsRepository
        .load()
        .calendarManualEventOrders[dateKey]
        ?.eventKeys;
    expect(savedOrder, [second.id, first.id]);
    expect(
      settingsRepository
          .load()
          .calendarManualEventOrders['2020-01-01']
          ?.eventKeys,
      ['from-another-device'],
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // #1270: the dragged event is completed, so it stays below the open one.
    // The saved order above still applies once it is reopened.
    expect(
      tester.getTopLeft(secondDrag).dy,
      greaterThan(tester.getTopLeft(firstDrag).dy),
    );
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a week list drop saving after the week view is gone still saves its order (#966)',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'week',
        'weekDayLayoutMode': 'list',
        'calendarShowHolidays': false,
      });
      final settingsRepository = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day);
      // A neighbor in the same Sunday-first week.
      final target = day.weekday == DateTime.saturday
          ? DateTime(day.year, day.month, day.day - 1)
          : DateTime(day.year, day.month, day.day + 1);
      final event = CalendarEvent(
        id: 'week-drop-removed',
        title: '저장 중 제거',
        startAt: DateTime(day.year, day.month, day.day, 9),
        endAt: DateTime(day.year, day.month, day.day, 10),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: now,
        updatedAt: now,
      );
      final repository = _RecordingStreamingEventRepository([event]);
      final commands = _GatedSaveCommands(repository, settingsRepository);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(repository),
            eventCommandServiceProvider.overrideWithValue(commands),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );
      String key(DateTime date) =>
          '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
      final source = find.byKey(
        ValueKey('week-event-drag-${event.id}@${key(day)}'),
      );
      final targetPanel = find.byKey(
        ValueKey('week-day-panel-${target.year}-${target.month}-${target.day}'),
      );
      await tester.ensureVisible(targetPanel);
      await tester.ensureVisible(source);
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(tester.getCenter(source));
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(tester.getCenter(targetPanel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      await gesture.up();
      await tester.pump();
      expect(commands.saved, hasLength(1));

      // The week view goes away before the pending event save finishes.
      container.read(calendarViewModeProvider.notifier).state =
          CalendarViewMode.month;
      await tester.pumpAndSettle();
      commands.gate.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        settingsRepository
            .load()
            .calendarManualEventOrders[key(target)]
            ?.eventKeys,
        [event.id],
      );

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('year overview follows the week start setting (#189)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final labelsByStart = <bool, List<String>>{};
    for (final monday in [false, true]) {
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
      });
      final settingsRepository = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          weekStartsOnMonday: monday,
          monthNavigationMode: MonthNavigationMode.vertical,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );
      final year = container.read(visibleMonthProvider).year;
      await tester.tap(find.text('$year년').first);
      await tester.pumpAndSettle();
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.byKey(ValueKey('mini-month-canvas-$year-1')),
                  )
                  .painter
              as dynamic;
      expect(painter.weekStartsOnMonday, monday);
      labelsByStart[monday] = List<String>.from(painter.weekdayLabels as List);
      await tester.pumpWidget(const SizedBox.shrink());
    }
    // Monday start shows the same names shifted by one day.
    final sunday = labelsByStart[false]!;
    expect(labelsByStart[true], [...sunday.skip(1), sunday.first]);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'macOS year overview shows two columns and moves to adjacent years',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          monthNavigationMode: MonthNavigationMode.vertical,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );
      final verticalMonthList = find.byKey(
        const ValueKey('continuous-month-scroll'),
      );
      final verticalMonthController = tester
          .widget<ListView>(verticalMonthList)
          .controller!;
      final wheelStart = verticalMonthController.offset;
      verticalMonthController.position.pointerScroll(120);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(verticalMonthController.offset, greaterThan(wheelStart));
      expect(verticalMonthController.offset, lessThan(wheelStart + 120));
      await tester.pumpAndSettle();
      expect(verticalMonthController.offset, closeTo(wheelStart + 120, 0.1));

      final year = container.read(visibleMonthProvider).year;
      await tester.tap(find.text('$year년').first);
      await tester.pumpAndSettle();

      expect(find.text('$year-${year + 1}년'), findsNothing);
      expect(find.byKey(ValueKey('mini-month-$year-1')), findsOneWidget);
      expect(find.byKey(ValueKey('mini-month-${year + 1}-1')), findsOneWidget);
      expect(
        tester
            .getSize(find.byKey(ValueKey('mini-month-canvas-$year-1')))
            .height,
        greaterThan(100),
      );

      final overview = find.byKey(
        const ValueKey('year-overview-continuous-scroll'),
      );
      await tester.drag(overview, const Offset(0, 620));
      await tester.pumpAndSettle();

      expect(find.byKey(ValueKey('mini-month-${year - 1}-1')), findsOneWidget);
      expect(find.byKey(ValueKey('mini-month-${year - 200}-1')), findsNothing);

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('iOS year overview moves to the immediately previous year', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    await settingsRepository.save(
      settingsRepository.load().copyWith(
        monthNavigationMode: MonthNavigationMode.vertical,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    final year = container.read(visibleMonthProvider).year;
    await tester.tap(find.text('$year년').first);
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('year-overview-continuous-scroll')),
      const Offset(0, 800),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('mini-month-${year - 1}-1')), findsOneWidget);
    expect(find.byKey(ValueKey('mini-month-${year - 200}-1')), findsNothing);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
      final storage = _MemorySecureStorage();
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

  test(
    'app lock stores the configured PIN length with its secure hash',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final secureStorage = _MemorySecureStorage();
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
          allOf(contains('SideStore'), contains('Google로 계속')),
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
    final googleAuthService = _FakeGoogleDriveAuthService(
      account: null,
      restoredAccount: const GoogleDriveAccount(email: 'linked@example.com'),
    );
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(googleAuthService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          appleSignInServiceProvider.overrideWithValue(appleSignInService),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    await _openWelcomeStartPage(tester);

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
      final notificationService = _FakeNotification();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(notificationService),
            alarmServiceProvider.overrideWithValue(
              const UnsupportedAlarmService(),
            ),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(account: null),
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
      await tester.tap(find.text('기본으로만 사용'));
      await tester.pumpAndSettle();
      expect(settingsRepository.load().categories, categoriesBefore);
      expect(find.text('알림 및 알람 허용'), findsOneWidget);
      expect(notificationService.initializeCalls, 0);

      await tester.tap(find.text('알림 및 알람 허용'));
      await tester.pumpAndSettle();
      expect(notificationService.initializeCalls, 1);
      expect(find.text('로컬로 시작'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '로컬로 시작'))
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
        final analytics = _FakeProductAnalytics(consentPromptCompleted: false);
        final permissionCompleter = Completer<void>();
        final notificationService = _FakeNotification(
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
              syncServiceProvider.overrideWithValue(_FakeSync()),
              eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(account: null),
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
        await tester.tap(find.text('기본으로만 사용'));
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
        expect(find.text('로컬로 시작'), findsOneWidget);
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
    final analytics = _FakeProductAnalytics(consentPromptCompleted: false);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          productAnalyticsProvider.overrideWithValue(analytics),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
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
    final googleAuthService = _FakeGoogleDriveAuthService(
      account: null,
      signInAccount: const GoogleDriveAccount(email: 'linked@example.com'),
    );
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(googleAuthService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          appleSignInServiceProvider.overrideWithValue(appleSignInService),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    await _openWelcomeStartPage(tester);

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
        final authService = _FakeGoogleDriveAuthService(
          account: null,
          signInResponse: () => attempts[attemptIndex++].future,
        );
        final notificationService = _FakeNotification();
        final eventRepository = _FakeEventRepository();
        final driveSyncService = _FakeGoogleDriveSyncService(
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
              syncServiceProvider.overrideWithValue(_FakeSync()),
            ],
            child: settingsScreen
                ? const MaterialApp(home: SettingsPage())
                : const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        if (settingsScreen) {
          await _openAccountSettings(tester);
        } else {
          await _openWelcomeStartPage(tester);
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
        final auth = _FakeGoogleDriveAuthService(
          account: null,
          signInAccount: const GoogleDriveAccount(email: 'trial@example.com'),
        );
        final notifications = _FakeNotification();
        final events = _FakeEventRepository();
        final pending = Completer<void>();
        final sync = _FakeGoogleDriveSyncService(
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
              syncServiceProvider.overrideWithValue(_FakeSync()),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        await _openWelcomeStartPage(tester);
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
    final authService = _FakeGoogleDriveAuthService(
      account: null,
      signInAccount: const GoogleDriveAccount(
        email: 'google@example.com',
        displayName: 'Google User',
      ),
    );
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    await _openWelcomeStartPage(tester);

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
        final auth = _FakeGoogleDriveAuthService(
          account: null,
          signInAccount: account,
        );
        final events = _FakeEventRepository();
        final notifications = _FakeNotification();
        final sync = _FakeGoogleDriveSyncService(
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
              syncServiceProvider.overrideWithValue(_FakeSync()),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        await _openWelcomeStartPage(tester);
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
        final restoredAuth = _FakeGoogleDriveAuthService(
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
              syncServiceProvider.overrideWithValue(_FakeSync()),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        expect(reloaded.load().academicProfile, profile);
        expect(restoredAuth.signInCalls, 0);
        expect(find.byType(AcademicProfilePage), findsNothing);
        await tester.tap(find.byTooltip('시간표'));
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
      final authService = _FakeGoogleDriveAuthService(
        account: null,
        signInCompleter: Completer<GoogleDriveAccount?>(),
        canCancelOnResume: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      await _openWelcomeStartPage(tester);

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

  testWidgets(
    'Daily opens and resumes on the selected quick view start screen',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appleUserIdentifier': 'apple-user',
        'appleEmail': 'hwi@example.com',
        'appStartView': AppStartView.quickView.name,
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      final googleAuthService = _FakeGoogleDriveAuthService();
      final driveSyncService = _FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(googleAuthService),
            googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('quick-view-list')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick-view-month-pages')),
        findsOneWidget,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('quick-view-list')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick-view-month-pages')),
        findsOneWidget,
      );

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Daily opens to the weekly calendar shell and swipes weeks', (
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
      'appleUserIdentifier': 'apple-user',
      'appleEmail': 'hwi@example.com',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    final switcher = find.byKey(const ValueKey('bottom-mode-switcher'));
    final thumb = find.byKey(const ValueKey('bottom-mode-thumb-circle'));
    final toolbar = find.byKey(const ValueKey('ios-calendar-toolbar'));
    const compactSize = Size(281.6, 42);
    const expandedSize = Size(320, 50);
    void expectCenteredNavigation(Size size) {
      expect(tester.getSize(switcher), size);
      expect(
        tester.getCenter(switcher).dx,
        closeTo(
          tester
              .getCenter(find.byKey(const ValueKey('calendar-bottom-bar')))
              .dx,
          0.1,
        ),
      );
      final track = tester.getRect(switcher);
      final selection = tester.getRect(thumb);
      expect(selection.left, greaterThanOrEqualTo(track.left));
      expect(selection.right, lessThanOrEqualTo(track.right));
      expect(selection.top, greaterThanOrEqualTo(track.top));
      expect(selection.bottom, lessThanOrEqualTo(track.bottom));
    }

    void expectSelectedSegment(int index) {
      final track = tester.getRect(switcher);
      expect(
        tester.getCenter(thumb).dx,
        closeTo(track.left + 5 + (track.width - 10) * (index + 0.5) / 6, 0.5),
      );
    }

    expectCenteredNavigation(compactSize);
    expectSelectedSegment(1);
    expect(tester.getSize(thumb).height, 28);
    // The old separate calendar slider is now part of the six-segment bar.
    expect(find.byKey(const ValueKey('calendar-view-button')), findsNothing);
    for (final label in ['빠른 보기', '주간', '월간', '일간', '시간표', '잊모기']) {
      expect(find.byTooltip(label), findsOneWidget);
    }
    final track = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('bottom-mode-track')),
    );
    expect(track.duration, greaterThan(Duration.zero));
    expect(track.decoration, isA<BoxDecoration>());
    final surface = track.decoration! as BoxDecoration;
    expect(surface.borderRadius, BorderRadius.circular(25));
    expect(surface.border, isA<Border>());
    expect(tester.takeException(), isNull);
    expect(find.byType(PageView), findsOneWidget);
    expect(find.text('일정 없음'), findsWidgets);
    expect(find.byIcon(Icons.graphic_eq_rounded), findsNothing);
    expect(find.byTooltip('Siri'), findsNothing);
    expect(find.byTooltip('오늘'), findsOneWidget);

    final period = tester.getRect(
      find.byKey(const ValueKey('calendar-period-button')),
    );
    final header = tester.getRect(toolbar);
    expect(period.width, lessThan(180));
    expect(period.left, lessThan(16));
    expect(period.right, lessThanOrEqualTo(header.right));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('calendar-period-button')),
        matching: find.byType(FittedBox),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('주간'));
    await tester.pumpAndSettle();
    expectCenteredNavigation(expandedSize);
    expectSelectedSegment(1);
    expect(tester.getSize(thumb).height, 36);
    final selectedThumbSize = tester.getSize(thumb);
    await tester.tap(find.byTooltip('주간'));
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getSize(thumb), selectedThumbSize);
    await tester.pumpAndSettle();

    final headerBeforeQuickView = tester.getRect(toolbar);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byTooltip('주간')),
    );
    await gesture.moveBy(Offset(-expandedSize.width / 6, 0));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getRect(toolbar), headerBeforeQuickView);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-view-list')), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expectCenteredNavigation(expandedSize);
    expectSelectedSegment(0);

    await tester.tap(find.byTooltip('빠른 보기'));
    await tester.pump(const Duration(milliseconds: 90));
    expectCenteredNavigation(expandedSize);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('주간'));
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-view-list')), findsNothing);
    expectSelectedSegment(1);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    final startDate = container.read(selectedDateProvider);
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expectCenteredNavigation(compactSize);
    expectSelectedSegment(1);
    expect(
      container.read(selectedDateProvider),
      DateTime(startDate.year, startDate.month, startDate.day + 7),
    );

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('iOS uses one liquid-style six-segment calendar navigation', (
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
      'appleUserIdentifier': 'apple-user',
      'appleEmail': 'hwi@example.com',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await settingsRepository.saveGoogleAccount(
      const GoogleAccount(email: 'tester@example.com'),
    );
    await settingsRepository.saveAcademicProfile(
      const AcademicProfile(
        universityId: 'academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
        campus: '서울캠퍼스',
      ),
      expectedGoogleEmail: 'tester@example.com',
    );
    final today = DateTime.now();
    await settingsRepository.timetableStore.save(
      TimetableClass(
        id: 'isolation',
        title: '시간표 전용 수업',
        academicYear: today.year,
        semester: today.month < 7 ? '1' : '2',
        meetings: const [
          ClassMeeting(id: 'm', weekday: 1, startMinute: 540, endMinute: 600),
        ],
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('시간표 전용 수업', findRichText: true), findsNothing);
    await tester.tap(find.byTooltip('시간표'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timetable-page')), findsOneWidget);
    expect(
      find.textContaining('시간표 전용 수업', findRichText: true),
      findsOneWidget,
    );
    expect(find.byType(BackButton), findsNothing);
    expect(
      Navigator.of(
        tester.element(find.byKey(const ValueKey('timetable-page'))),
      ).canPop(),
      isFalse,
    );
    await tester.tap(find.byKey(const ValueKey('timetable-search')));
    // The route is independent of catalogue I/O; allow its transition to finish
    // without waiting for the loading indicator to stop on the fake clock.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(UniversityCoursePage), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.byKey(const ValueKey('bottom-mode-switcher')), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(UniversityCoursePage), findsNothing);
    expect(find.byKey(const ValueKey('timetable-page')), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    expect(find.byKey(const ValueKey('bottom-mode-switcher')), findsOneWidget);

    await tester.tap(find.byTooltip('주간'));
    await tester.pumpAndSettle();
    expect(find.textContaining('시간표 전용 수업', findRichText: true), findsNothing);
    await tester.tapAt(const Offset(10, 150));
    await tester.pumpAndSettle();
    final switcher = find.byKey(const ValueKey('bottom-mode-switcher'));
    expect(tester.getSize(switcher), const Size(281.6, 42));
    expect(find.byKey(const ValueKey('calendar-view-button')), findsNothing);
    expect(find.byTooltip('빠른 보기'), findsOneWidget);
    expect(find.byTooltip('주간'), findsOneWidget);
    expect(find.byTooltip('월간'), findsOneWidget);
    expect(find.byTooltip('일간'), findsOneWidget);
    expect(find.byTooltip('Siri'), findsNothing);
    expect(find.byTooltip('시간표'), findsOneWidget);
    expect(find.byTooltip('잊모기'), findsOneWidget);

    final trackRect = tester.getRect(switcher);
    final thumb = find.byKey(const ValueKey('bottom-mode-thumb-circle'));
    expect(
      tester.getCenter(thumb).dx,
      closeTo(trackRect.left + trackRect.width * (1.5 / 6), 3),
    );

    await tester.tap(find.byTooltip('빠른 보기'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-view-list')), findsOneWidget);
    expect(tester.getSize(switcher), const Size(320, 50));

    await tester.tap(find.byTooltip('월간'));
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsOneWidget);
    expect(
      tester.getCenter(thumb).dx,
      closeTo(
        tester.getRect(switcher).left +
            4 +
            (tester.getRect(switcher).width - 8) * (2.5 / 6),
        1,
      ),
    );

    final thumbSize = tester.getSize(thumb);
    await tester.tap(find.byTooltip('월간'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getSize(thumb), thumbSize);

    final pageListener = tester.widget<Listener>(
      find.byKey(const ValueKey('calendar-page-pointer-listener')),
    );
    pageListener.onPointerDown!(
      const PointerDownEvent(position: Offset(196, 120)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(switcher).height, inExclusiveRange(42, 50));
    await tester.pumpAndSettle();
    expect(tester.getSize(switcher), const Size(281.6, 42));

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('iOS calendar view slider expands for English labels', (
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
      'appleUserIdentifier': 'apple-user',
      'appleEmail': 'hwi@example.com',
      'language': AppLanguage.english.name,
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    final viewSlider = find.byKey(const ValueKey('bottom-mode-switcher'));
    expect(find.text('Week'), findsOneWidget);
    expect(find.text('Month'), findsOneWidget);
    expect(find.text('Day'), findsOneWidget);
    expect(find.byTooltip('Siri'), findsNothing);
    expect(tester.getSize(viewSlider), const Size(281.6, 42));
    expect(find.byKey(const ValueKey('calendar-view-button')), findsNothing);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets('$platform daily date placement and calendar holiday colors', (
      tester,
    ) async {
      tester.view.physicalSize = platform == TargetPlatform.macOS
          ? const Size(1440, 900)
          : const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = platform;
      try {
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'defaultCalendarView': 'day',
        });
        final preferences = await SharedPreferences.getInstance();
        final repository = SettingsRepository(preferences: preferences);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(repository),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(_FakeSync()),
              eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(DailyApp)),
        );
        final base = container.read(appSettingsProvider);
        final settings = base.copyWith(
          categories: [
            for (final category in base.categories)
              category.id == EventCategory.holiday.id
                  ? category.copyWith(colorValue: 0xff10b981)
                  : category,
          ],
        );
        for (final dark in [false, true]) {
          for (final (date, weekday, color) in [
            (
              DateTime(2026, 9, 5),
              '토요일',
              dark ? const Color(0xff60a5fa) : const Color(0xff2563eb),
            ),
            (
              DateTime(2026, 9, 6),
              '일요일',
              dark ? const Color(0xfff87171) : const Color(0xffb91c1c),
            ),
            (DateTime(2026, 3, 2), '월요일', const Color(0xff10b981)),
          ]) {
            container.read(selectedDateProvider.notifier).state = date;
            await tester.pumpAndSettle();
            container.read(appSettingsProvider.notifier).state = settings
                .copyWith(
                  themeMode: dark ? AppThemeMode.dark : AppThemeMode.light,
                  weekDayLayoutMode: WeekDayLayoutMode.list,
                );
            await tester.pumpAndSettle();
            final label = tester.widget<Text>(
              find
                  .byKey(const ValueKey('event-details-date-label'))
                  .hitTestable()
                  .first,
            );
            final spans = (label.textSpan! as TextSpan).children!
                .cast<TextSpan>();
            expect(
              spans.where((s) => s.style?.color != null).single.text,
              weekday,
              reason:
                  'selected=${container.read(selectedDateProvider)}, label=${label.textSpan!.toPlainText()}',
            );
            expect(
              spans.where((s) => s.style?.color != null).single.style!.color,
              color,
            );
            container.read(appSettingsProvider.notifier).state = container
                .read(appSettingsProvider)
                .copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule);
            await tester.pumpAndSettle();
            final button = find.byKey(const ValueKey('calendar-period-button'));
            final text = tester.widget<Text>(
              find.descendant(of: button, matching: find.byType(Text)),
            );
            expect(
              text.textSpan!.toPlainText(),
              '2026년 ${date.month.toString().padLeft(2, '0')}월 ${date.day.toString().padLeft(2, '0')}일 $weekday',
            );
            final periodSpans = (text.textSpan! as TextSpan).children!
                .cast<TextSpan>();
            expect(
              periodSpans.where((s) => s.style?.color != null).single.text,
              weekday,
            );
            expect(
              periodSpans
                  .where((s) => s.style?.color != null)
                  .single
                  .style!
                  .color,
              color,
            );
            expect(text.style!.color, isNot(color));
            expect(
              find.byKey(
                ValueKey(
                  'schedule-day-header-${date.year}-${date.month}-${date.day}',
                ),
              ),
              findsNothing,
            );
            if (platform == TargetPlatform.macOS) {
              final sidebarLabel = tester.widget<Text>(
                find.byKey(const ValueKey('event-details-date-label')),
              );
              expect(
                (sidebarLabel.textSpan! as TextSpan).children!
                    .cast<TextSpan>()
                    .every((s) => s.style?.color == null),
                isTrue,
              );
            }
            expect(tester.takeException(), isNull);
          }
        }
        container.read(calendarViewModeProvider.notifier).state =
            CalendarViewMode.week;
        container.read(selectedDateProvider.notifier).state = DateTime(
          2026,
          3,
          2,
        );
        container.read(appSettingsProvider.notifier).state = settings.copyWith(
          weekDayLayoutMode: WeekDayLayoutMode.list,
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find
                    .byKey(const ValueKey('week-list-weekday-2026-3-2'))
                    .hitTestable()
                    .first,
              )
              .style!
              .color,
          const Color(0xff10b981),
        );
        container.read(appSettingsProvider.notifier).state = settings.copyWith(
          weekDayLayoutMode: WeekDayLayoutMode.schedule,
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find
                    .byKey(const ValueKey('schedule-day-header-2026-3-2'))
                    .hitTestable()
                    .first,
              )
              .style!
              .color,
          const Color(0xff10b981),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets(
      '$platform quick view navigates months and preserves long list scrolling',
      (tester) async {
        tester.view.physicalSize = platform == TargetPlatform.macOS
            ? const Size(1440, 900)
            : const Size(393, 852);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'appStartView': AppStartView.quickView.name,
        });
        final preferences = await SharedPreferences.getInstance();
        final repository = SettingsRepository(preferences: preferences);
        final events = List.generate(
          50,
          (index) => CalendarEvent(
            id: 'quick-long-$index',
            title: '일정 $index',
            startAt: DateTime(2026, 9, 15, 9),
            endAt: DateTime(2026, 9, 15, 10),
            allDay: false,
            category: EventCategory.basic,
            colorValue: EventCategory.basic.colorValue,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(repository),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(_FakeSync()),
              eventRepositoryProvider.overrideWithValue(
                _StreamingEventRepository(events),
              ),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(DailyApp)),
        );
        final region = find.byKey(
          const ValueKey('quick-view-pointer-navigation'),
        );
        Future<void> wheel(Offset delta) => tester.sendEventToBinding(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: tester.getCenter(region),
            scrollDelta: delta,
          ),
        );
        Future<void> month(DateTime date) async {
          container.read(visibleMonthProvider.notifier).state = date;
          await tester.pumpAndSettle();
        }

        for (final mode in MonthNavigationMode.values) {
          container.read(appSettingsProvider.notifier).state = container
              .read(appSettingsProvider)
              .copyWith(monthNavigationMode: mode);
          await tester.pumpAndSettle();
          await month(DateTime(2026, 12));
          const offset = Offset(-260, 0);
          expect(
            tester
                .widget<PageView>(
                  find.byKey(const ValueKey('quick-view-month-pages')),
                )
                .scrollDirection,
            Axis.horizontal,
          );
          if (platform == TargetPlatform.macOS) {
            await wheel(const Offset(1, 0));
          } else {
            await tester.fling(region, offset, 1000);
          }
          await tester.pumpAndSettle();
          expect(
            container.read(visibleMonthProvider),
            DateTime(2027, 1),
            reason: '$mode next',
          );
          if (platform == TargetPlatform.macOS) {
            for (var tick = 0; tick < 4; tick++) {
              await wheel(const Offset(1, 0));
              await tester.pump(const Duration(milliseconds: 20));
            }
            await tester.pumpAndSettle();
            expect(
              container.read(visibleMonthProvider),
              DateTime(2027, 5),
              reason: '$mode rapid ticks',
            );
            await wheel(const Offset(-1, 0));
            await tester.pumpAndSettle();
            expect(container.read(visibleMonthProvider), DateTime(2027, 4));
            await wheel(const Offset(0, 1));
            await tester.pumpAndSettle();
            expect(
              container.read(visibleMonthProvider),
              DateTime(2027, 5),
              reason: '$mode vertical wheel',
            );
            await tester.trackpadFling(region, offset, 1000);
            await tester.pumpAndSettle();
            expect(
              container.read(visibleMonthProvider),
              DateTime(2027, 6),
              reason: '$mode trackpad',
            );
          } else {
            await tester.fling(region, -offset, 1000);
            await tester.pumpAndSettle();
            expect(
              container.read(visibleMonthProvider),
              DateTime(2026, 12),
              reason: '$mode previous',
            );
          }
        }
        await month(DateTime(2026, 9));
        final list = find
            .byKey(const ValueKey('quick-view-list'))
            .hitTestable()
            .first;
        final listState = tester.state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        );
        expect(listState.position.maxScrollExtent, greaterThan(500));
        if (platform == TargetPlatform.macOS) {
          await wheel(const Offset(0, 80));
        } else {
          await tester.drag(list, const Offset(0, -180));
        }
        await tester.pumpAndSettle();
        expect(listState.position.pixels, greaterThan(0));
        expect(container.read(visibleMonthProvider), DateTime(2026, 9));
        listState.position.jumpTo(listState.position.maxScrollExtent);
        await tester.pumpAndSettle();
        if (platform == TargetPlatform.macOS) {
          await wheel(const Offset(0, 1));
        } else {
          await tester.drag(list, const Offset(0, -160));
          await tester.pumpAndSettle();
          expect(container.read(visibleMonthProvider), DateTime(2026, 9));
          await tester.fling(region, const Offset(-260, 0), 1000);
        }
        await tester.pumpAndSettle();
        expect(container.read(visibleMonthProvider), DateTime(2026, 10));
        // Quick view remains month-based even when opened from a day calendar.
        container.read(calendarViewModeProvider.notifier).state =
            CalendarViewMode.day;
        await tester.pumpAndSettle();
        if (platform == TargetPlatform.macOS) {
          await tester.tap(find.byTooltip('다음'));
          await tester.pumpAndSettle();
          expect(container.read(visibleMonthProvider), DateTime(2026, 11));
        }
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets(
      '$platform double tap toggles only its event across calendar and detail entries',
      (tester) async {
        tester.view.physicalSize =
            platform == TargetPlatform.macOS ||
                platform == TargetPlatform.windows
            ? const Size(1440, 900)
            : const Size(393, 852);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
        final preferences = await SharedPreferences.getInstance();
        final settings = SettingsRepository(preferences: preferences);
        final date = DateTime(2026, 9, 7);
        CalendarEvent event(String id, {bool allDay = false}) => CalendarEvent(
          id: id,
          title: '동일 제목',
          startAt: date.add(Duration(hours: allDay ? 0 : 9)),
          endAt: date.add(Duration(hours: allDay ? 24 : 10)),
          allDay: allDay,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: date,
          updatedAt: date,
        );
        final repository = _CompletionEventRepository([
          event('double-first'),
          event('double-other'),
          event('double-all-day', allDay: true),
        ]);
        addTearDown(() => unawaited(repository.close()));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settings),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(_FakeSync()),
              eventRepositoryProvider.overrideWithValue(repository),
              eventCommandServiceProvider.overrideWithValue(
                EventCommandService(
                  repository: repository,
                  settingsRepository: settings,
                  notificationService: _FakeNotification(),
                  syncService: _FakeSync(),
                ),
              ),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(DailyApp)),
        );
        container.read(visibleMonthProvider.notifier).state = DateTime(2026, 9);
        container.read(selectedDateProvider.notifier).state = date;
        await tester.pumpAndSettle();
        Finder action(String id, {Finder? within}) {
          final finder = find.byWidgetPredicate(
            (w) => w is EventCompletionAction && w.event.id == id,
          );
          return (within == null
                  ? finder
                  : find.descendant(of: within, matching: finder))
              .hitTestable()
              .first;
        }

        Future<void> toggle(Finder target, String id, bool expected) async {
          final kind =
              platform == TargetPlatform.macOS ||
                  platform == TargetPlatform.windows
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch;
          await tester.tap(target, kind: kind);
          await tester.pump(const Duration(milliseconds: 60));
          await tester.tap(target, kind: kind);
          await tester.pumpAndSettle();
          expect((await repository.findById(id))!.completed, expected);
          expect((await repository.findById('double-other'))!.completed, false);
          expect(
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_EventDetailSheet',
            ),
            findsNothing,
          );
        }

        for (final (mode, layout) in [
          (CalendarViewMode.month, WeekDayLayoutMode.list),
          (CalendarViewMode.week, WeekDayLayoutMode.list),
          (CalendarViewMode.day, WeekDayLayoutMode.list),
          (CalendarViewMode.week, WeekDayLayoutMode.schedule),
          (CalendarViewMode.day, WeekDayLayoutMode.schedule),
        ]) {
          container.read(calendarViewModeProvider.notifier).state = mode;
          container.read(appSettingsProvider.notifier).state = container
              .read(appSettingsProvider)
              .copyWith(weekDayLayoutMode: layout);
          await tester.pumpAndSettle();
          final region = find.byKey(
            ValueKey('${mode.name}-pointer-navigation'),
          );
          await toggle(
            action('double-first', within: region),
            'double-first',
            true,
          );
          expect(
            find.byType(BottomSheet),
            findsNothing,
            reason: '$mode/$layout double tap must not open day details',
          );
          await toggle(
            action('double-first', within: region),
            'double-first',
            false,
          );
          if (layout == WeekDayLayoutMode.schedule) {
            await toggle(
              action('double-all-day', within: region),
              'double-all-day',
              true,
            );
            await toggle(
              action('double-all-day', within: region),
              'double-all-day',
              false,
            );
          }
        }
        container.read(calendarViewModeProvider.notifier).state =
            CalendarViewMode.month;
        await tester.pumpAndSettle();
        // One tap still selects the day; its list supports the same double tap.
        await tester.tap(
          action(
            'double-first',
            within: find.byKey(const ValueKey('month-pointer-navigation')),
          ),
        );
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        final dayEntry = find
            .byKey(const ValueKey('event-open-double-first'))
            .hitTestable()
            .first;
        await toggle(dayEntry, 'double-first', true);
        await toggle(dayEntry, 'double-first', false);
        if (find.byType(BottomSheet).evaluate().isNotEmpty) {
          await tester.tapAt(const Offset(15, 150));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('검색').first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '동일 제목');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        final inline = find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_InlineSearchPanel',
        );
        await toggle(
          action('double-first', within: inline),
          'double-first',
          true,
        );
        await toggle(
          action('double-first', within: inline),
          'double-first',
          false,
        );
        expect(find.byType(TextField), findsWidgets);
        await tester.tap(find.byTooltip('검색 닫기').first);
        await tester.pumpAndSettle();
        unawaited(
          Navigator.of(
            tester.element(find.byType(MonthCalendarPage)),
          ).push(MaterialPageRoute<void>(builder: (_) => const SearchPage())),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '동일 제목');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await toggle(
          action('double-first', within: find.byType(SearchPage)),
          'double-first',
          true,
        );
        await toggle(
          action('double-first', within: find.byType(SearchPage)),
          'double-first',
          false,
        );
        expect(find.byType(SearchPage), findsOneWidget);
        Navigator.of(tester.element(find.byType(SearchPage))).pop();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('빠른 보기').first);
        await tester.pumpAndSettle();
        await toggle(
          find.byKey(const ValueKey('quick-todo-open-double-first')),
          'double-first',
          true,
        );
        await toggle(
          find.byKey(const ValueKey('quick-todo-open-double-first')),
          'double-first',
          false,
        );
        await tester.tap(
          find.byKey(const ValueKey('quick-todo-open-double-first')),
        );
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_EventDetailSheet',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'completion gesture preserves protected records and retries failed saves',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final date = DateTime(2026, 9, 7, 9);
      final event = CalendarEvent(
        id: 'protected-completion',
        title: '일정',
        startAt: date,
        endAt: date.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: date,
        updatedAt: date,
      );
      final repository = _CompletionEventRepository([event]);
      addTearDown(() => unawaited(repository.close()));
      final container = ProviderContainer(
        overrides: [
          universityRegionsFromAsset(),
          eventRepositoryProvider.overrideWithValue(repository),
          eventCommandServiceProvider.overrideWithValue(
            EventCommandService(
              repository: repository,
              settingsRepository: settings,
              notificationService: _FakeNotification(),
              syncService: _FakeSync(),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      var opened = 0;
      Future<void> show(CalendarEvent displayed) => tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: EventCompletionAction(
                  event: displayed,
                  builder: (onDoubleTap) => GestureDetector(
                    onTap: () => opened++,
                    onDoubleTap: onDoubleTap,
                    child: const SizedBox(
                      width: 200,
                      height: 80,
                      child: Text('일정'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> doubleTap() async {
        await tester.tap(find.text('일정'));
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tap(find.text('일정'));
        await tester.pumpAndSettle();
      }

      for (final protected in [
        event.copyWith(readOnly: true),
        event.copyWith(holiday: true),
        event.copyWith(systemEvent: true),
      ]) {
        await show(protected);
        await doubleTap();
        expect((await repository.findById(event.id))!.completed, false);
      }
      expect(opened, 6);
      await repository.save(event.copyWith(readOnly: true));
      await show(event);
      await doubleTap();
      expect((await repository.findById(event.id))!.completed, false);
      await repository.save(event.copyWith(deletedAt: date));
      await doubleTap();
      expect((await repository.findById(event.id))!.completed, false);
      await repository.save(event.copyWith(completed: true));
      await doubleTap();
      expect(
        (await repository.findById(event.id))!.completed,
        false,
        reason: 'Toggle the current record, not stale search completion state',
      );
      repository.failNextSave = true;
      await doubleTap();
      expect((await repository.findById(event.id))!.completed, false);
      expect(find.byType(SnackBar), findsOneWidget);
      await doubleTap();
      expect((await repository.findById(event.id))!.completed, true);
      expect(opened, 6);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'completion gesture changes only the selected recurring occurrence',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final date = DateTime(2026, 9, 7, 9);
      final source = CalendarEvent(
        id: 'series-completion',
        title: '반복 일정',
        startAt: date,
        endAt: date.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: date,
        updatedAt: date,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      final occurrence = source.copyWith(
        occurrenceId: 'series-completion@2026-09-08',
        startAt: date.add(const Duration(days: 1)),
        endAt: date.add(const Duration(days: 1, hours: 1)),
      );
      final repository = _CompletionEventRepository([source]);
      addTearDown(() => unawaited(repository.close()));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            eventRepositoryProvider.overrideWithValue(repository),
            eventCommandServiceProvider.overrideWithValue(
              EventCommandService(
                repository: repository,
                settingsRepository: settings,
                notificationService: _FakeNotification(),
                syncService: _FakeSync(),
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: EventCompletionAction(
                  event: occurrence,
                  builder: (onDoubleTap) => GestureDetector(
                    onDoubleTap: onDoubleTap,
                    child: const Text('반복 일정'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('반복 일정'));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.text('반복 일정'));
      await tester.pumpAndSettle();
      final series = (await repository.findById(source.id))!;
      expect(series.completed, false);
      expect(series.recurrence.excludedDates, [DateTime(2026, 9, 8)]);
      final detached = (await repository.search(
        '반복 일정',
      )).singleWhere((e) => e.id != source.id);
      expect(detached.completed, true);
      expect(detached.startAt, occurrence.startAt);
      expect(detached.occurrenceId, isNull);
      expect(detached.recurrence.isRepeating, false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('macOS schedule day view includes the selected-day sidebar', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'day',
      'weekDayLayoutMode': 'schedule',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('schedule-timeline')), findsOneWidget);
    expect(
      MediaQuery.sizeOf(tester.element(find.byType(MonthCalendarPage))).width,
      greaterThanOrEqualTo(720),
    );
    expect(
      Theme.of(tester.element(find.byType(MonthCalendarPage))).platform,
      TargetPlatform.macOS,
    );
    expect(
      find.byKey(const ValueKey('calendar-event-sidebar')),
      findsOneWidget,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    final sidebarBefore = tester.getRect(
      find.byKey(const ValueKey('calendar-event-sidebar')),
    );
    container.read(calendarViewModeProvider.notifier).state =
        CalendarViewMode.week;
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.getRect(find.byKey(const ValueKey('calendar-event-sidebar'))),
      sidebarBefore,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('calendar-event-sidebar')),
      findsOneWidget,
    );

    container.read(calendarViewModeProvider.notifier).state =
        CalendarViewMode.month;
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.getRect(find.byKey(const ValueKey('calendar-event-sidebar'))),
      sidebarBefore,
    );
    await tester.pumpAndSettle();

    container.read(calendarViewModeProvider.notifier).state =
        CalendarViewMode.day;
    container.read(appSettingsProvider.notifier).state = container
        .read(appSettingsProvider)
        .copyWith(weekDayLayoutMode: WeekDayLayoutMode.list);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester
          .getSize(
            find.byKey(const ValueKey('calendar-event-sidebar-transition')),
          )
          .width,
      inExclusiveRange(0, 360),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('calendar-event-sidebar')), findsNothing);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('macOS event feedback follows the month and sidebar surfaces', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final now = DateTime.now();
    final event = CalendarEvent(
      id: 'adaptive-feedback-event',
      title: '표면에 맞는 일정',
      startAt: DateTime(now.year, now.month, 12, 9),
      endAt: DateTime(now.year, now.month, 12, 10),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            _PendingSaveStreamingEventRepository([event]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    final calendarSurface = find.byKey(
      const ValueKey('calendar-content-repaint-boundary'),
    );
    final calendarEvent = find
        .descendant(
          of: calendarSurface,
          matching: find.byKey(
            const ValueKey('calendar-month-event-drag-adaptive-feedback-event'),
          ),
        )
        .first;
    final sidebar = find.byKey(const ValueKey('calendar-event-sidebar'));
    expect(calendarEvent, findsOneWidget);
    expect(sidebar, findsOneWidget);

    final gesture = await tester.startGesture(
      tester.getCenter(calendarEvent),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 360));
    final feedback = find.byKey(
      const ValueKey('calendar-event-drag-feedback-adaptive-feedback-event'),
    );
    expect(feedback, findsOneWidget);
    final monthFeedbackSize = tester.getSize(feedback);

    await gesture.moveTo(tester.getCenter(sidebar));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 85));
    expect(
      tester.getSize(feedback).height,
      greaterThan(monthFeedbackSize.height),
    );
    expect(tester.getSize(feedback).height, lessThan(76));
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.getSize(feedback), const Size(328, 76));
    await gesture.moveTo(tester.getCenter(calendarEvent));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 85));
    expect(
      tester.getSize(feedback).height,
      greaterThan(monthFeedbackSize.height),
    );
    expect(tester.getSize(feedback).height, lessThan(76));
    await tester.pump(const Duration(milliseconds: 220));
    expect(tester.getSize(feedback), monthFeedbackSize);

    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(feedback, findsNothing);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('dragging a multi-day event by one of its days (#1365)', () {
    // Monday to Wednesday, and Friday to Tuesday across two week rows.
    final trip = _multiDayEvent('trip', DateTime(2026, 9, 14), 3);
    final crossWeek = _multiDayEvent('cross-week', DateTime(2026, 9, 18), 5);

    Future<(List<CalendarEvent>, SettingsRepository)> pumpApp(
      WidgetTester tester, {
      required TargetPlatform platform,
      required Size size,
      required List<CalendarEvent> events,
      required int selectedDay,
      String view = 'month',
      String layout = 'list',
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': view,
        'weekDayLayoutMode': layout,
        'calendarShowHolidays': false,
      });
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final repository = _StreamingEventRepository(events);
      // Records the drop's save without the app's follow-up work.
      final commands = _GatedSaveCommands(repository, settings)
        ..gate.complete();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            visibleMonthProvider.overrideWith((ref) => DateTime(2026, 9)),
            selectedDateProvider.overrideWith(
              (ref) => DateTime(2026, 9, selectedDay),
            ),
            eventRepositoryProvider.overrideWithValue(repository),
            eventCommandServiceProvider.overrideWithValue(commands),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      return (commands.saved, settings);
    }

    Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
      final gesture = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(to);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(activeCalendarEventDrag.value, isNull);
    }

    Future<void> close(WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    }

    Finder monthCell(int day) =>
        find.byKey(ValueKey('day-cell-2026-9-$day')).hitTestable().first;

    void expectSpan(CalendarEvent event, int first, int endExclusive) {
      expect(event.startAt, DateTime(2026, 9, first));
      expect(event.endAt, DateTime(2026, 9, endExclusive));
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      for (final day in [14, 15, 16]) {
        testWidgets('$platform list of day $day only changes its order', (
          tester,
        ) async {
          final other = _multiDayEvent('other', DateTime(2026, 9, day), 1);
          final (saved, settings) = await pumpApp(
            tester,
            platform: platform,
            size: platform == TargetPlatform.iOS
                ? const Size(393, 852)
                : const Size(1440, 900),
            events: [trip, other],
            selectedDay: day,
          );
          if (platform == TargetPlatform.iOS) {
            await tester.tapAt(
              tester.getRect(monthCell(day)).topCenter + const Offset(0, 4),
            );
            await tester.pumpAndSettle();
          }
          final source = find.byKey(const ValueKey('event-drag-trip'));
          final target = find.byKey(const ValueKey('event-drag-other'));

          final inPlace = tester.getCenter(source);
          await drag(tester, inPlace, inPlace);
          expect(saved, isEmpty);

          final sourceRect = tester.getRect(source);
          final targetRect = tester.getRect(target);
          final below = targetRect.top > sourceRect.top;
          await drag(
            tester,
            sourceRect.center,
            Offset(
              targetRect.center.dx,
              below ? targetRect.bottom - 2 : targetRect.top + 2,
            ),
          );
          expect(saved, isEmpty);
          final orders = settings.load().calendarManualEventOrders;
          expect(orders.keys, ['2026-09-$day']);
          expect(
            orders.values.single.eventKeys,
            below ? ['other', 'trip'] : ['trip', 'other'],
          );
          await close(tester);
        });
      }
    }

    testWidgets('month bar moves by the days between grab and drop', (
      tester,
    ) async {
      final (saved, settings) = await pumpApp(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1440, 900),
        events: [trip, crossWeek],
        selectedDay: 1,
      );
      Offset at(String id, int day) => Offset(
        tester.getCenter(monthCell(day)).dx,
        tester
            .getCenter(
              find.byKey(
                ValueKey(
                  'event-span-$id-2026-9-${day - DateTime(2026, 9, day).weekday % 7}',
                ),
              ),
            )
            .dy,
      );

      for (final day in [14, 15, 16]) {
        await drag(tester, at('trip', day), at('trip', day));
      }
      // The very edge of a day still belongs to the cell it is dropped on.
      final edge = Offset(
        tester.getRect(monthCell(15)).left + 1,
        at('trip', 15).dy,
      );
      await drag(tester, edge, edge);
      await drag(tester, at('cross-week', 21), at('cross-week', 21));
      expect(saved, isEmpty);

      final orders = settings.load().calendarManualEventOrders;
      await drag(tester, at('trip', 15), tester.getCenter(monthCell(16)));
      expectSpan(saved.removeLast(), 15, 18);
      // The 15th still shows the event, so its order is not rewritten.
      expect(
        settings.load().calendarManualEventOrders['2026-09-15']!.updatedAt,
        orders['2026-09-15']!.updatedAt,
      );
      await drag(tester, at('trip', 16), tester.getCenter(monthCell(15)));
      expectSpan(saved.removeLast(), 13, 16);
      await drag(tester, at('trip', 14), tester.getCenter(monthCell(16)));
      expectSpan(saved.removeLast(), 16, 19);
      // Grabbed on the second week row, then on the first.
      await drag(tester, at('cross-week', 21), tester.getCenter(monthCell(23)));
      expectSpan(saved.removeLast(), 20, 25);
      await drag(tester, at('cross-week', 19), tester.getCenter(monthCell(21)));
      expectSpan(saved.removeLast(), 20, 25);
      expect(saved, isEmpty);

      // The preview shows the days the drop would save.
      final gesture = await tester.startGesture(at('trip', 15));
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(tester.getCenter(monthCell(16)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      final preview = tester.getRect(
        find.byKey(const ValueKey('event-span-trip-2026-9-13-preview')),
      );
      expect(preview.left, closeTo(tester.getRect(monthCell(15)).left, 6));
      expect(preview.right, closeTo(tester.getRect(monthCell(17)).right, 6));
      await gesture.cancel();
      await tester.pumpAndSettle();
      await close(tester);
    });

    testWidgets('week list moves by the days between grab and drop', (
      tester,
    ) async {
      final (saved, _) = await pumpApp(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1440, 900),
        events: [trip],
        selectedDay: 15,
        view: 'week',
      );
      Offset at(int day) => tester.getCenter(
        find.byKey(ValueKey('week-event-drag-trip@2026-09-$day')),
      );
      for (final day in [14, 15, 16]) {
        await drag(tester, at(day), at(day));
      }
      expect(saved, isEmpty);
      await drag(
        tester,
        at(15),
        tester.getCenter(
          find.byKey(const ValueKey('week-day-panel-2026-9-17')),
        ),
      );
      expectSpan(saved.single, 16, 19);
      await close(tester);
    });

    testWidgets('all-day row moves by the days between grab and drop', (
      tester,
    ) async {
      final (saved, _) = await pumpApp(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1440, 900),
        events: [trip],
        selectedDay: 15,
        view: 'week',
        layout: 'schedule',
      );
      Offset at(int day) => Offset(
        tester
            .getCenter(find.byKey(ValueKey('schedule-day-header-2026-9-$day')))
            .dx,
        tester
            .getCenter(
              find.byKey(const ValueKey('schedule-all-day-letterbox-trip')),
            )
            .dy,
      );
      for (final day in [14, 15, 16]) {
        await drag(tester, at(day), at(day));
      }
      expect(saved, isEmpty);
      await drag(tester, at(15), at(16));
      expectSpan(saved.removeLast(), 15, 18);
      // The date header above the row is a drop target too.
      await drag(
        tester,
        at(16),
        tester.getCenter(
          find.byKey(const ValueKey('schedule-day-header-2026-9-18')),
        ),
      );
      expectSpan(saved.single, 16, 19);
      await close(tester);
    });

    testWidgets('day schedule keeps the dates of an event dropped in place', (
      tester,
    ) async {
      final (saved, _) = await pumpApp(
        tester,
        platform: TargetPlatform.iOS,
        size: const Size(393, 852),
        events: [trip],
        selectedDay: 15,
        view: 'day',
        layout: 'schedule',
      );
      final center = tester.getCenter(
        find.byKey(const ValueKey('schedule-all-day-letterbox-trip')),
      );
      await drag(tester, center, center);
      expect(saved, isEmpty);
      await close(tester);
    });

    testWidgets('sidebar row dropped on its own day of the schedule stays', (
      tester,
    ) async {
      final night = _multiDayEvent('night', DateTime(2026, 9, 14), 1).copyWith(
        startAt: DateTime(2026, 9, 14, 22),
        endAt: DateTime(2026, 9, 15, 6),
        allDay: false,
      );
      final (saved, _) = await pumpApp(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1440, 900),
        events: [night],
        selectedDay: 15,
        view: 'week',
        layout: 'schedule',
      );
      final source = tester.getCenter(
        find.byKey(const ValueKey('event-drag-night')),
      );
      Offset column(int day) => Offset(
        tester
            .getCenter(find.byKey(ValueKey('schedule-day-header-2026-9-$day')))
            .dx,
        source.dy + 200,
      );
      await drag(tester, source, column(15));
      expect(saved, isEmpty);
      await drag(tester, source, column(16));
      expect(saved.single.startAt, DateTime(2026, 9, 15, 22));
      expect(saved.single.endAt, DateTime(2026, 9, 16, 6));
      await close(tester);
    });
  });

  testWidgets('week view highlight follows the selected date within a week', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'week',
      'weekDayLayoutMode': 'list',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    Finder panel(DateTime day) => find.byKey(
      ValueKey('week-day-panel-${day.year}-${day.month}-${day.day}'),
    );
    bool panelSelected(DateTime day) {
      final box = tester.widget<Container>(
        find.descendant(of: panel(day), matching: find.byType(Container)).first,
      );
      final border = (box.decoration! as BoxDecoration).border! as Border;
      return border.top.width == 1.4;
    }

    DateTime weekStartOf(DateTime date) {
      final mondayStart = container
          .read(appSettingsProvider)
          .weekStartsOnMonday;
      final offset = mondayStart ? date.weekday - 1 : date.weekday % 7;
      return DateTime(date.year, date.month, date.day - offset);
    }

    void expectOnlySelected(DateTime selected) {
      final start = weekStartOf(selected);
      for (var i = 0; i < 7; i++) {
        final day = DateTime(start.year, start.month, start.day + i);
        expect(
          panelSelected(day),
          day == selected,
          reason: '$day selected=$selected',
        );
      }
    }

    final initial = container.read(selectedDateProvider);
    final start = weekStartOf(initial);
    final other = DateTime(
      start.year,
      start.month,
      start.day + (initial.day == start.day ? 1 : 0),
    );
    expectOnlySelected(initial);

    await tester.tap(panel(other));
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), other);
    expectOnlySelected(other);
    // 날짜 선택이 연 일자 시트를 닫는다.
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), other);
    expectOnlySelected(other);

    await tester.tap(find.byTooltip('다음'));
    await tester.pumpAndSettle();
    final nextWeek = DateTime(other.year, other.month, other.day + 7);
    expect(container.read(selectedDateProvider), nextWeek);
    expectOnlySelected(nextWeek);

    final external = DateTime(nextWeek.year, nextWeek.month, nextWeek.day + 3);
    container.read(selectedDateProvider.notifier).state = external;
    await tester.pumpAndSettle();
    expectOnlySelected(external);

    container.read(appSettingsProvider.notifier).state = container
        .read(appSettingsProvider)
        .copyWith(
          weekStartsOnMonday: !container
              .read(appSettingsProvider)
              .weekStartsOnMonday,
        );
    await tester.pumpAndSettle();
    expectOnlySelected(external);

    container.read(appSettingsProvider.notifier).state = container
        .read(appSettingsProvider)
        .copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule);
    await tester.pumpAndSettle();
    final scheduleViews = tester
        .widgetList<ScheduleTimelineView>(find.byType(ScheduleTimelineView))
        .where((view) => view.days.contains(external));
    expect(scheduleViews, hasLength(1));
    expect(scheduleViews.single.selectedDate, external);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('macOS uses its header toolbar without the iOS bottom bar', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('macos-calendar-toolbar')),
      findsOneWidget,
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('macos-calendar-toolbar')))
          .height,
      lessThan(64),
    );
    expect(find.byKey(const ValueKey('calendar-bottom-bar')), findsNothing);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    final startDate = container.read(selectedDateProvider);
    final weekPageView = tester.widget<PageView>(find.byType(PageView));
    expect(weekPageView.physics, isA<PageScrollPhysics>());
    final weekController = weekPageView.controller!;

    await tester.tap(find.byTooltip('이전'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(weekController.page, greaterThan(11999));
    expect(weekController.page, lessThan(12000));

    await tester.pumpAndSettle();
    expect(
      container.read(selectedDateProvider),
      DateTime(startDate.year, startDate.month, startDate.day - 7),
    );

    final weekNavigation = find.byKey(
      const ValueKey('week-pointer-navigation'),
    );
    final weekListener = tester.widget<Listener>(weekNavigation);
    weekListener.onPointerSignal!(
      const PointerScrollEvent(
        kind: PointerDeviceKind.trackpad,
        scrollDelta: Offset(30, 0),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), startDate);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position: tester.getTopLeft(weekNavigation) + const Offset(50, 12),
        scrollDelta: const Offset(0, 30),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(selectedDateProvider),
      DateTime(startDate.year, startDate.month, startDate.day + 7),
    );

    await tester.tap(find.byTooltip('이전'));
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), startDate);

    await tester.trackpadFling(weekNavigation, const Offset(-240, 0), 1200);
    await tester.pumpAndSettle();
    expect(
      container.read(selectedDateProvider),
      DateTime(startDate.year, startDate.month, startDate.day + 7),
    );
    await tester.trackpadFling(weekNavigation, const Offset(240, 0), 1200);
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), startDate);

    container.read(appSettingsProvider.notifier).state = container
        .read(appSettingsProvider)
        .copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule);
    await tester.pumpAndSettle();
    final scheduleWeekNavigation = find.byKey(
      const ValueKey('week-pointer-navigation'),
    );
    await tester.trackpadFling(
      scheduleWeekNavigation,
      const Offset(-240, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(
      container.read(selectedDateProvider),
      DateTime(startDate.year, startDate.month, startDate.day + 7),
    );
    await tester.trackpadFling(
      scheduleWeekNavigation,
      const Offset(240, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), startDate);
    container.read(appSettingsProvider.notifier).state = container
        .read(appSettingsProvider)
        .copyWith(weekDayLayoutMode: WeekDayLayoutMode.list);
    await tester.pumpAndSettle();

    final macToolbarBeforeTransition = tester.getRect(
      find.byKey(const ValueKey('macos-calendar-toolbar')),
    );
    container.read(calendarViewModeProvider.notifier).state =
        CalendarViewMode.day;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      tester.getRect(find.byKey(const ValueKey('macos-calendar-toolbar'))),
      macToolbarBeforeTransition,
    );
    final viewTransitions = tester
        .widgetList<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('calendar-content-switcher')),
            matching: find.byType(SlideTransition),
          ),
        )
        .where((transition) => transition.child?.key is ValueKey<int>)
        .toList();
    expect(
      viewTransitions
          .singleWhere(
            (transition) => transition.child?.key == const ValueKey<int>(3),
          )
          .position
          .value
          .dx,
      greaterThan(0),
    );
    expect(
      viewTransitions
          .singleWhere(
            (transition) => transition.child?.key == const ValueKey<int>(1),
          )
          .position
          .value
          .dx,
      lessThan(0),
    );
    await tester.pumpAndSettle();
    final dayListener = tester.widget<Listener>(
      find.byKey(const ValueKey('day-pointer-navigation')),
    );
    expect(
      tester.widget<PageView>(find.byType(PageView)).physics,
      isA<PageScrollPhysics>(),
    );
    dayListener.onPointerSignal!(
      const PointerScrollEvent(
        kind: PointerDeviceKind.trackpad,
        scrollDelta: Offset(30, 0),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(selectedDateProvider),
      DateTime(startDate.year, startDate.month, startDate.day + 1),
    );

    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position:
            tester.getTopLeft(
              find.byKey(const ValueKey('day-pointer-navigation')),
            ) +
            const Offset(50, 12),
        scrollDelta: const Offset(0, 30),
      ),
    );
    await tester.pumpAndSettle();
    final listDateAfterVerticalWheel = DateTime(
      startDate.year,
      startDate.month,
      startDate.day + 2,
    );
    expect(container.read(selectedDateProvider), listDateAfterVerticalWheel);
    await tester.trackpadFling(
      find.byKey(const ValueKey('day-pointer-navigation')),
      const Offset(-240, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(
      container.read(selectedDateProvider),
      DateTime(startDate.year, startDate.month, startDate.day + 3),
    );
    await tester.trackpadFling(
      find.byKey(const ValueKey('day-pointer-navigation')),
      const Offset(240, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), listDateAfterVerticalWheel);

    container.read(appSettingsProvider.notifier).state = container
        .read(appSettingsProvider)
        .copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule);
    await tester.pumpAndSettle();
    expect(container.read(calendarViewModeProvider), CalendarViewMode.day);
    expect(
      container.read(appSettingsProvider).weekDayLayoutMode,
      WeekDayLayoutMode.schedule,
    );
    expect(find.byKey(const ValueKey('schedule-timeline')), findsWidgets);
    expect(
      find.byKey(const ValueKey('calendar-event-sidebar')),
      findsOneWidget,
    );
    final scheduleDayNavigation = find.byKey(
      const ValueKey('day-pointer-navigation'),
    );
    await tester.trackpadFling(
      scheduleDayNavigation,
      const Offset(-240, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(
      container.read(selectedDateProvider),
      DateTime(startDate.year, startDate.month, startDate.day + 3),
    );
    await tester.trackpadFling(
      scheduleDayNavigation,
      const Offset(240, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), listDateAfterVerticalWheel);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position: tester.getCenter(scheduleDayNavigation),
        scrollDelta: const Offset(0, 30),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), listDateAfterVerticalWheel);

    final scheduleTimeScroll = find
        .byKey(const ValueKey('schedule-time-scroll'))
        .first;
    final scheduleScrollable = tester.widget<SingleChildScrollView>(
      scheduleTimeScroll,
    );
    // The opening position follows the wall clock (#889); start from 07:00
    // so a late-evening run still has room to scroll down.
    scheduleScrollable.controller!.jumpTo(7 * 64);
    await tester.pump();
    final scheduleOffsetBeforeWheel = scheduleScrollable.controller!.offset;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position: tester.getCenter(scheduleTimeScroll),
        scrollDelta: const Offset(0, 120),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(selectedDateProvider), listDateAfterVerticalWheel);
    expect(
      scheduleScrollable.controller!.offset,
      greaterThan(scheduleOffsetBeforeWheel),
    );
    container.read(appSettingsProvider.notifier).state = container
        .read(appSettingsProvider)
        .copyWith(weekDayLayoutMode: WeekDayLayoutMode.list);
    await tester.pumpAndSettle();

    container.read(calendarViewModeProvider.notifier).state =
        CalendarViewMode.month;
    await tester.pumpAndSettle();
    final monthBeforeScroll = container.read(visibleMonthProvider);
    expect(
      tester
          .widget<PageView>(
            find.descendant(
              of: find.byKey(const ValueKey('month-pointer-navigation')),
              matching: find.byType(PageView),
            ),
          )
          .physics,
      isA<PageScrollPhysics>(),
    );
    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position: tester.getCenter(
          find.byKey(const ValueKey('month-pointer-navigation')),
        ),
        scrollDelta: const Offset(0, 1),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(visibleMonthProvider),
      DateTime(monthBeforeScroll.year, monthBeforeScroll.month + 1),
    );

    for (var index = 0; index < 4; index++) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: tester.getCenter(
            find.byKey(const ValueKey('month-pointer-navigation')),
          ),
          scrollDelta: const Offset(1, 0),
        ),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pump(const Duration(milliseconds: 260));
    expect(
      container.read(visibleMonthProvider),
      DateTime(monthBeforeScroll.year, monthBeforeScroll.month + 5),
    );
    await tester.pumpAndSettle();
    await tester.trackpadFling(
      find.byKey(const ValueKey('month-pointer-navigation')),
      const Offset(-240, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(
      container.read(visibleMonthProvider),
      DateTime(monthBeforeScroll.year, monthBeforeScroll.month + 6),
    );
    await tester.trackpadFling(
      find.byKey(const ValueKey('month-pointer-navigation')),
      const Offset(240, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(
      container.read(visibleMonthProvider),
      DateTime(monthBeforeScroll.year, monthBeforeScroll.month + 5),
    );

    await tester.tap(find.byTooltip('빠른 보기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final quickAccessTransitions = tester
        .widgetList<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('calendar-content-switcher')),
            matching: find.byType(SlideTransition),
          ),
        )
        .where((transition) => transition.child?.key is ValueKey<int>)
        .toList();
    expect(
      quickAccessTransitions
          .singleWhere(
            (transition) => transition.child?.key == const ValueKey<int>(0),
          )
          .position
          .value
          .dx,
      lessThan(0),
    );
    expect(
      quickAccessTransitions
          .singleWhere(
            (transition) => transition.child?.key == const ValueKey<int>(2),
          )
          .position
          .value
          .dx,
      greaterThan(0),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('quick-view-month-pages')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('macos-calendar-toolbar')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('calendar-bottom-bar')), findsNothing);

    final viewSwitch = find.byType(SegmentedButton<CalendarViewMode>);
    for (final entry in const [
      (CalendarViewMode.week, '주'),
      (CalendarViewMode.month, '월'),
      (CalendarViewMode.day, '일'),
    ]) {
      container.read(calendarViewModeProvider.notifier).state = entry.$1;
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('빠른 보기'));
      await tester.pumpAndSettle();

      final segment = find.descendant(
        of: viewSwitch,
        matching: find.text(entry.$2),
      );
      await tester.tap(segment);
      await tester.pumpAndSettle();

      expect(find.byType(PageView), findsOneWidget);
      expect(container.read(calendarViewModeProvider), entry.$1);
    }

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'macOS real mouse signals move every single tick without pixel-scroll competition',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'defaultCalendarView': 'month',
          'monthNavigationMode': 'horizontal',
        });
        final preferences = await SharedPreferences.getInstance();
        final repository = SettingsRepository(preferences: preferences);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(repository),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(_FakeSync()),
              eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(DailyApp)),
        );
        for (final (mode, layout) in [
          (CalendarViewMode.month, WeekDayLayoutMode.list),
          (CalendarViewMode.week, WeekDayLayoutMode.list),
          (CalendarViewMode.day, WeekDayLayoutMode.list),
          (CalendarViewMode.week, WeekDayLayoutMode.schedule),
          (CalendarViewMode.day, WeekDayLayoutMode.schedule),
        ]) {
          container.read(appSettingsProvider.notifier).state = container
              .read(appSettingsProvider)
              .copyWith(
                weekDayLayoutMode: layout,
                monthNavigationMode: MonthNavigationMode.horizontal,
              );
          container.read(calendarViewModeProvider.notifier).state = mode;
          await tester.pumpAndSettle();
          final region = find.byKey(
            ValueKey('${mode.name}-pointer-navigation'),
          );
          final page = tester
              .widget<PageView>(
                find.descendant(of: region, matching: find.byType(PageView)),
              )
              .controller!;
          final start = page.page!;
          Future<void> wheel(double delta) => tester.sendEventToBinding(
            PointerScrollEvent(
              kind: PointerDeviceKind.mouse,
              position: tester.getCenter(region),
              scrollDelta: Offset(delta, 0),
            ),
          );
          await wheel(1);
          await tester.pump();
          expect(
            page.page,
            closeTo(start, .001),
            reason: '$mode/$layout must animate, not pixel-jump',
          );
          await tester.pumpAndSettle();
          expect(
            page.page,
            closeTo(start + 1, .001),
            reason: '$mode/$layout single horizontal tick',
          );
          for (var tick = 0; tick < 4; tick++) {
            await wheel(1);
            await tester.pump(const Duration(milliseconds: 20));
          }
          await tester.pumpAndSettle();
          expect(
            page.page,
            closeTo(start + 5, .001),
            reason: '$mode/$layout rapid ticks',
          );
          await wheel(-1);
          await tester.pumpAndSettle();
          expect(
            page.page,
            closeTo(start + 4, .001),
            reason: '$mode/$layout reverse tick',
          );
          await tester.trackpadFling(region, const Offset(-240, 0), 1200);
          await tester.pumpAndSettle();
          expect(
            page.page,
            closeTo(start + 5, .001),
            reason: '$mode/$layout trackpad remains enabled',
          );
          if (layout == WeekDayLayoutMode.schedule) {
            final scroll = find
                .descendant(
                  of: region,
                  matching: find.byKey(const ValueKey('schedule-time-scroll')),
                )
                .hitTestable()
                .first;
            final controller = tester
                .widget<SingleChildScrollView>(scroll)
                .controller!;
            // The opening position follows the wall clock (#889); start
            // from 07:00 so a late-evening run still has room to scroll down.
            controller.jumpTo(7 * 64);
            await tester.pump();
            final before = controller.offset;
            await tester.sendEventToBinding(
              PointerScrollEvent(
                kind: PointerDeviceKind.mouse,
                position: tester.getCenter(scroll),
                scrollDelta: const Offset(0, 80),
              ),
            );
            await tester.pumpAndSettle();
            expect(controller.offset, greaterThan(before));
            expect(page.page, closeTo(start + 5, .001));
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'Windows mouse wheel bursts move week day and month one page at a time',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );
      final startDate = container.read(selectedDateProvider);

      Future<void> sendMouseWheel(Finder region, Offset delta) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: tester.getCenter(region),
            scrollDelta: delta,
          ),
        );
      }

      container.read(calendarViewModeProvider.notifier).state =
          CalendarViewMode.week;
      await tester.pumpAndSettle();
      final weekNavigation = find.byKey(
        const ValueKey('week-pointer-navigation'),
      );
      await sendMouseWheel(weekNavigation, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(
        container.read(selectedDateProvider),
        DateTime(startDate.year, startDate.month, startDate.day + 7),
      );
      await sendMouseWheel(weekNavigation, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(container.read(selectedDateProvider), startDate);

      container.read(calendarViewModeProvider.notifier).state =
          CalendarViewMode.day;
      await tester.pumpAndSettle();
      final dayNavigation = find.byKey(
        const ValueKey('day-pointer-navigation'),
      );
      await sendMouseWheel(dayNavigation, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(
        container.read(selectedDateProvider),
        DateTime(startDate.year, startDate.month, startDate.day + 1),
      );
      await sendMouseWheel(dayNavigation, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(container.read(selectedDateProvider), startDate);

      container.read(appSettingsProvider.notifier).state = container
          .read(appSettingsProvider)
          .copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule);
      await tester.pumpAndSettle();
      final scheduleTimeScroll = find
          .byKey(const ValueKey('schedule-time-scroll'))
          .first;
      final scheduleScrollable = tester.widget<SingleChildScrollView>(
        scheduleTimeScroll,
      );
      // The opening position follows the wall clock (#889); start from 07:00
      // so a late-evening run still has room to scroll down.
      scheduleScrollable.controller!.jumpTo(7 * 64);
      await tester.pump();
      final scheduleOffsetBeforeWheel = scheduleScrollable.controller!.offset;
      await sendMouseWheel(scheduleTimeScroll, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(container.read(selectedDateProvider), startDate);
      expect(
        scheduleScrollable.controller!.offset,
        greaterThan(scheduleOffsetBeforeWheel),
      );

      container.read(calendarViewModeProvider.notifier).state =
          CalendarViewMode.month;
      await tester.pumpAndSettle();
      final monthNavigation = find.byKey(
        const ValueKey('month-pointer-navigation'),
      );
      final startMonth = container.read(visibleMonthProvider);

      for (var index = 0; index < 4; index++) {
        await sendMouseWheel(monthNavigation, const Offset(0, 30));
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();
      expect(
        container.read(visibleMonthProvider),
        DateTime(startMonth.year, startMonth.month + 1),
      );

      final monthPageView = tester.widget<PageView>(
        find.descendant(of: monthNavigation, matching: find.byType(PageView)),
      );
      final pageBeforeHorizontalTilt = monthPageView.controller!.page!;
      for (var index = 0; index < 4; index++) {
        await sendMouseWheel(monthNavigation, const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(
        monthPageView.controller!.page,
        closeTo(pageBeforeHorizontalTilt, 0.001),
      );
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        monthPageView.controller!.page,
        greaterThan(pageBeforeHorizontalTilt),
      );
      expect(
        container.read(visibleMonthProvider),
        DateTime(startMonth.year, startMonth.month + 1),
        reason:
            'Windows must not rebuild the calendar provider tree while the '
            'page transition is still animating.',
      );
      await tester.pumpAndSettle();
      expect(
        container.read(visibleMonthProvider),
        DateTime(startMonth.year, startMonth.month + 2),
      );
      await sendMouseWheel(monthNavigation, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(
        container.read(visibleMonthProvider),
        DateTime(startMonth.year, startMonth.month + 1),
      );

      await sendMouseWheel(monthNavigation, const Offset(120, 0));
      await tester.trackpadFling(monthNavigation, const Offset(-240, 0), 1200);
      await tester.pumpAndSettle();
      expect(
        container.read(visibleMonthProvider),
        DateTime(startMonth.year, startMonth.month + 2),
      );

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('PIN legacy length write failure keeps lock and permits retry', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'appLockEnabled': true,
    });
    final preferences = await SharedPreferences.getInstance();
    final secureStorage = _FailingPinStorage();
    final settingsRepository = SettingsRepository(
      preferences: preferences,
      secureStorage: secureStorage,
    );
    await settingsRepository.saveAppLockPin('13579');
    secureStorage._values.remove('appLockPinLength');
    secureStorage.failWrite = true;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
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
    testWidgets('a PIN changed from ${oldPin.length} to ${newPin.length} digits '
        'unlocks without a restart (#1434)', (tester) async {
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'appLockEnabled': true,
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(
        preferences: preferences,
        secureStorage: _FailingPinStorage(),
      );
      await settingsRepository.saveAppLockPin(oldPin);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(account: null),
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
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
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
    });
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
        secureStorage: _MemorySecureStorage(),
      );
      await repository.saveAppLockPin('1357');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(repository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(account: null),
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
    final secureStorage = _FailingPinStorage();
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
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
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
      secureStorage._values['appLockPinHash'],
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
    final secureStorage = _FailingPinStorage();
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
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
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
      secureStorage._values['appLockPinHash'],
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
    final secureStorage = _FailingPinStorage();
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
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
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
        secureStorage: _MemorySecureStorage(),
      );
      await settingsRepository.saveAppLockPin('13579');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(account: null),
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

  group('PIN recovery when the stored PIN cannot be read (#968)', () {
    Future<SettingsRepository> pumpLockedApp(
      WidgetTester tester, {
      required FlutterSecureStorage secureStorage,
      _RecoveryDeviceAuth? deviceAuth,
      _FakeGoogleDriveAuthService? googleAuth,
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
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              googleAuth ?? _FakeGoogleDriveAuthService(account: null),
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
      expect(await repository.geminiApiKey(), isNull);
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
      final googleAuth = _FakeGoogleDriveAuthService(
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
      final storage = _MemorySecureStorage().._values['geminiApiKey'] = 'kept';
      final repository = await pumpLockedApp(tester, secureStorage: storage);

      expect(deviceButton, findsOneWidget);
      await tester.tap(deviceButton);
      await tester.pumpAndSettle();
      await enterNewPin(tester, '1357');
      expect(lockScreen, findsNothing);
      expect(await repository.verifyAppLockPin('1357'), isTrue);
      expect(await repository.geminiApiKey(), 'kept');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a readable PIN keeps the normal lock screen', (tester) async {
      final storage = _MemorySecureStorage();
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
      secureStorage: _MemorySecureStorage(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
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

    await tester.tap(find.byTooltip('설정'));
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
    final secureStorage = _MemorySecureStorage();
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
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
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

    await tester.tap(find.byTooltip('설정'));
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
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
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
    expect(find.text('잠금 상태에서는 화면을 볼 수 없어요.'), findsOneWidget);
    expect(find.text('잠금 해제'), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byKey(const ValueKey('app-lock-screen')), findsNothing);
    expect(find.byTooltip('설정'), findsOneWidget);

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
        secureStorage: _MemorySecureStorage(),
      );
      await settingsRepository.saveAppLockPin('13579');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(account: null),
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
      expect(find.byTooltip('설정'), findsOneWidget);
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
        secureStorage: _MemorySecureStorage(),
      );
      await settingsRepository.saveAppLockPin('13579');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(account: null),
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

  testWidgets(
    'Daily restores saved Google Drive session and starts sync without prompt',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final authService = _FakeGoogleDriveAuthService(
        account: null,
        restoredAccount: const GoogleDriveAccount(
          email: 'restored@example.com',
        ),
      );
      final syncService = _FakeSync();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(syncService),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(authService.restorePreviousSignInCalls, 1);
      expect(authService.authorizationHeadersCalls, 1);
      expect(authService.signInCalls, 0);
      expect(syncService.startCalls, 1);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'local-first startup retries failed auth only explicitly without prompting',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.saveGoogleAccount(
        const GoogleAccount(email: 'restored@example.com'),
      );
      final authService = _FakeGoogleDriveAuthService(
        account: null,
        restoredAccount: const GoogleDriveAccount(
          email: 'restored@example.com',
        ),
        restoreFailuresRemaining: 1,
      );
      final syncService = _FakeSync();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(syncService),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(authService.restorePreviousSignInCalls, 1);
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      expect(find.text('다시 시도'), findsOneWidget);
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();

      expect(authService.restorePreviousSignInCalls, 2);
      expect(authService.authorizationHeadersCalls, 1);
      expect(authService.signInCalls, 0);
      expect(syncService.startCalls, 1);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'resume during a pending sync restore retry reschedules the retries',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final settingsRepository = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settingsRepository.saveGoogleAccount(
        const GoogleAccount(email: 'restored@example.com'),
      );
      final authService = _TimedOutRestoreAuthService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(authService.restorePreviousSignInCalls, 1);

      // The 1s retry is pending; background and return before it fires.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(authService.restorePreviousSignInCalls, 2);

      // The resume attempt failed too, so 1s/3s/8s retries run again.
      await tester.pump(const Duration(seconds: 1));
      expect(authService.restorePreviousSignInCalls, 3);
      await tester.pump(const Duration(seconds: 3));
      expect(authService.restorePreviousSignInCalls, 4);
      await tester.pump(const Duration(seconds: 8));
      expect(authService.restorePreviousSignInCalls, 5);
      await tester.pump(const Duration(seconds: 30));
      expect(authService.restorePreviousSignInCalls, 5);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'local-first startup keeps calendar visible and resume does not duplicate sync',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'tester@example.com'),
      );
      final completion = Completer<void>();
      final sync = _FakeSync(startupCompletion: completion.future);
      final auth = _FakeGoogleDriveAuthService();
      final repository = _DelayedStartupEventRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(sync),
            eventRepositoryProvider.overrideWithValue(repository),
            googleDriveAuthServiceProvider.overrideWithValue(auth),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pump();
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      expect(sync.startCalls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(sync.startCalls, 1);
      expect(auth.signInCalls, 0);
      completion.complete();
      await tester.pump();
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      repository.ready.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (resumeBeforeFailure, startupError) in <(bool, Object)>[
    (false, TimeoutException('Drive request timed out')),
    (true, TimeoutException('Drive request timed out')),
    (
      false,
      const GoogleDriveAuthException(
        'Google Drive 권한 승인이 끝나지 않았어요. 승인 창을 닫았다면 다시 연결해 주세요.',
        timedOut: true,
      ),
    ),
  ]) {
    testWidgets(
      'startup Drive timeout during inactive retries once in the foreground '
      '(#828, resumeBeforeFailure: $resumeBeforeFailure, '
      '${startupError.runtimeType})',
      (tester) async {
        SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
        final settings = SettingsRepository(
          preferences: await SharedPreferences.getInstance(),
        );
        await settings.saveGoogleAccount(
          const GoogleAccount(email: 'tester@example.com'),
        );
        final completion = Completer<void>();
        final sync = _FakeSync(
          startupCompletion: completion.future,
          startErrors: [startupError],
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settings),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(sync),
              eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pump();
        expect(sync.startCalls, 1);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        if (resumeBeforeFailure) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        completion.complete();
        await tester.pump();
        await tester.pump();
        expect(find.text('다시 시도'), findsNothing);
        expect(sync.startCalls, resumeBeforeFailure ? 2 : 1);
        if (!resumeBeforeFailure) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        await tester.pumpAndSettle();
        expect(sync.startCalls, 2);
        expect(find.byKey(const ValueKey('startup-sync-banner')), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'startup auth failure during inactive still shows the failure (#828)',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'tester@example.com'),
      );
      final completion = Completer<void>();
      final sync = _FakeSync(
        startupCompletion: completion.future,
        startErrors: [
          const GoogleDriveAuthException(
            'Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.',
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(sync),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      completion.complete();
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.'),
        findsOneWidget,
      );
      expect(find.text('다시 시도'), findsOneWidget);
      expect(sync.startCalls, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'local-first startup failure preserves calendar and linked account',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'tester@example.com'),
      );
      final auth = _FakeGoogleDriveAuthService(authorizationAvailable: false);
      final sync = _FakeSync();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(sync),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(auth),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      expect(
        settings.dailyAccount()?.googleAccount?.email,
        'tester@example.com',
      );
      expect(auth.signOutCalls, 0);
      expect(auth.signInCalls, 0);
      expect(sync.startCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('settings shows restored Google Drive account after restart', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final authService = _FakeGoogleDriveAuthService(
      account: null,
      restoredAccount: const GoogleDriveAccount(email: 'restored@example.com'),
    );
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(authService.currentAccount?.email, 'restored@example.com');
    await _openAccountSettings(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -1600));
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
        final authService = _FakeGoogleDriveAuthService(account: null);
        final notificationService = _FakeNotification();
        final eventRepository = _FakeEventRepository();
        final driveSyncService = _FakeGoogleDriveSyncService(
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
              syncServiceProvider.overrideWithValue(_FakeSync()),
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
          find.byType(ListView),
          const Offset(0, -520),
        );
        await tester.pumpAndSettle();
        await tester.tap(aboutNavigation);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -2200));
        await tester.pumpAndSettle();

        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.data == '버전 2.7.1 (1) · 더블 클릭해서 GitHub 보기' ||
                    widget.semanticsLabel ==
                        '버전 2.7.1 (1) · 더블 클릭해서 GitHub 보기'),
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
      final authService = _FakeGoogleDriveAuthService(account: null);
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      final driveSyncService = _FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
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

      final settingsContext = tester.element(find.byType(SettingsPage));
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
      await tester.binding.setSurfaceSize(const Size(393, 852));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = SettingsRepository(preferences: preferences);
      final auth = _FakeGoogleDriveAuthService(account: null);
      final notifications = _FakeNotification();
      final events = _FakeEventRepository();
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(events),
            googleDriveAuthServiceProvider.overrideWithValue(auth),
            googleDriveSyncServiceProvider.overrideWithValue(
              _FakeGoogleDriveSyncService(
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
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final authService = _FakeGoogleDriveAuthService();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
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
      greaterThan(tester.getBottomLeft(find.text('월간 이동 방식')).dy),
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
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      final authService = _FakeGoogleDriveAuthService();
      final driveSyncService = _FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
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
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final authService = _FakeGoogleDriveAuthService();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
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
    expect((controlRect.center.dy - titleRect.center.dy).abs(), lessThan(16));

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
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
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
    const siriDescription = '시그널 단축어를 추가하고 Siri에서 Daily 명령을 사용해요.';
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
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final analytics = _FakeProductAnalytics();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          productAnalyticsProvider.overrideWithValue(analytics),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(_FakeSync()),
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

    await tester.pumpWidget(const SizedBox.shrink());
  });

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
      final secureStorage = _FailingPinStorage();
      final settingsRepository = SettingsRepository(
        preferences: preferences,
        secureStorage: secureStorage,
      );
      await settingsRepository.saveAppLockPin('13579');
      final authService = _FakeGoogleDriveAuthService(account: null);
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      final driveSyncService = _FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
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
      oldRead.complete(secureStorage._values['appLockPinHash']);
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
    final secureStorage = _FailingPinStorage();
    final settingsRepository = SettingsRepository(
      preferences: preferences,
      secureStorage: secureStorage,
    );
    await settingsRepository.saveAppLockPin('13579');
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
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
      final secureStorage = _FailingPinStorage();
      final settingsRepository = _FailingLockSettingsRepository(
        preferences: preferences,
        secureStorage: secureStorage,
      );
      await settingsRepository.saveAppLockPin('13579');
      final authService = _FakeGoogleDriveAuthService(account: null);
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      final driveSyncService = _FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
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
      final secureStorage = _FailingPinStorage();
      final settingsRepository = _FailingLockSettingsRepository(
        preferences: preferences,
        secureStorage: secureStorage,
      );
      await settingsRepository.saveAppLockPin('13579');
      final authService = _FakeGoogleDriveAuthService(account: null);
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      final driveSyncService = _FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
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
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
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

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets('category handle reorders both directions on $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final categories = [
        EventCategory.basic,
        EventCategory.holiday,
        EventCategory.custom(label: 'Study', colorValue: 0xff10b981),
        EventCategory.custom(label: 'Exercise', colorValue: 0xffef4444),
      ];
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          categories: categories,
          hiddenCategoryIds: [categories[2].id],
          calendarEventSortPriority: CalendarEventSortPriority.category,
        ),
      );
      final authService = _FakeGoogleDriveAuthService(account: null);
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(notificationService),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(
              _FakeGoogleDriveSyncService(
                authService: authService,
                eventRepository: eventRepository,
                notificationService: notificationService,
                settingsRepository: settingsRepository,
              ),
            ),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('category-settings-navigation')),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsPage).last),
      );
      final pointerKind =
          platform == TargetPlatform.iOS || platform == TargetPlatform.android
          ? PointerDeviceKind.touch
          : PointerDeviceKind.mouse;

      Future<void> dragCategory(int from, int to) async {
        final handles = find.byIcon(Icons.drag_indicator);
        final start = tester.getCenter(handles.at(from)) - const Offset(18, 0);
        final target = tester.getCenter(handles.at(to));
        final gesture = await tester.startGesture(start, kind: pointerKind);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        final end = target + Offset(0, from < to ? 2 : -2);
        for (var step = 1; step <= 10; step++) {
          await gesture.moveTo(Offset.lerp(start, end, step / 10)!);
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      void expectOrder(List<EventCategory> expected) {
        final ids = expected.map((category) => category.id).toList();
        expect(
          container.read(appSettingsProvider).categories.map((item) => item.id),
          ids,
        );
        expect(
          settingsRepository.load().categories.map((item) => item.id),
          ids,
        );
        expect(settingsRepository.load().hiddenCategoryIds, [categories[2].id]);
        expect(
          settingsRepository.load().calendarEventSortPriority,
          CalendarEventSortPriority.category,
        );
        expect(
          settingsRepository.load().categories.map((item) => item.toJson()),
          expected.map((item) => item.toJson()),
        );
        final positions = expected.map(
          (category) => tester
              .getTopLeft(find.byKey(ValueKey('category-${category.id}')))
              .dy,
        );
        expect(positions, orderedEquals(positions.toList()..sort()));
      }

      await dragCategory(3, 0);
      expectOrder([categories[3], ...categories.take(3)]);
      await dragCategory(0, 1);
      expectOrder([categories[0], categories[3], categories[1], categories[2]]);
      await dragCategory(1, 3);
      expectOrder(categories);
      await tester.tap(find.byIcon(Icons.drag_indicator).first);
      await tester.pumpAndSettle();
      expectOrder(categories);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('category-settings-navigation')),
      );
      await tester.pumpAndSettle();
      expectOrder(categories);

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('queued category order save survives closing settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final firstSaveGate = Completer<void>();
    final settingsRepository = _GatedSettingsRepository(
      preferences,
      firstSaveGate,
    );
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
      authService: authService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );
    final overrides = [
      universityRegionsFromAsset(),
      settingsRepositoryProvider.overrideWithValue(settingsRepository),
      notificationServiceProvider.overrideWithValue(notificationService),
      syncServiceProvider.overrideWithValue(_FakeSync()),
      eventRepositoryProvider.overrideWithValue(eventRepository),
      googleDriveAuthServiceProvider.overrideWithValue(authService),
      googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    void reorder() => tester
        .widget<ReorderableListView>(
          find.byKey(const ValueKey('category-reorder-list')),
        )
        .onReorderItem!(0, 1);
    reorder();
    await tester.pump();
    reorder();
    await tester.pump();
    // Close the settings screen while the first save is still pending.
    await tester.pumpWidget(const SizedBox.shrink());
    firstSaveGate.complete();
    await tester.pumpAndSettle();
    // Two swaps return to the original order; the second one must be on disk.
    expect(
      settingsRepository.load().categories.map((category) => category.id),
      [EventCategory.basic.id, EventCategory.holiday.id],
    );
  });

  testWidgets('category RGB picker renders above the category editor', (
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
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('category-reorder-list')), findsOneWidget);
    expect(find.byIcon(Icons.drag_indicator), findsNWidgets(2));
    expect(
      find.byKey(const ValueKey('event-sort-priority-slider')),
      findsOneWidget,
    );
    expect(find.byTooltip('길게 눌러 순서 변경'), findsNWidgets(2));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsPage)),
    );
    final reorderable = tester.widget<ReorderableListView>(
      find.byKey(const ValueKey('category-reorder-list')),
    );
    // onReorderItem reports the destination after removing the source item.
    reorderable.onReorderItem!(0, 1);
    expect(
      container
          .read(appSettingsProvider)
          .categories
          .map((category) => category.id),
      [EventCategory.holiday.id, EventCategory.basic.id],
    );
    await tester.pumpAndSettle();
    expect(
      settingsRepository.load().categories.map((category) => category.id),
      [EventCategory.holiday.id, EventCategory.basic.id],
    );

    await tester.tap(find.text('분류 우선'));
    await tester.pumpAndSettle();
    expect(
      settingsRepository.load().calendarEventSortPriority,
      CalendarEventSortPriority.category,
    );

    await tester.tap(find.byTooltip('분류 수정').first);
    await tester.pumpAndSettle();

    expect(find.text('분류 수정'), findsOneWidget);
    expect(
      tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .every(
            (chip) => chip.shape is CircleBorder && chip.showCheckmark == false,
          ),
      isTrue,
    );
    for (final chip in find.byType(ChoiceChip).evaluate()) {
      final size = tester.getSize(
        find.byElementPredicate((element) => element == chip),
      );
      expect(size.width, size.height);
    }
    await tester.tap(find.byTooltip('사용자 지정 색상'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    expect(find.text('사용자 지정 색상'), findsOneWidget);
    expect(find.byKey(const Key('category-color-palette')), findsOneWidget);
    expect(find.text('R'), findsOneWidget);
    expect(find.text('G'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('failed event update puts the edited category settings back', (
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
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository()..failCategoryUpdate = true;
    final driveSyncService = _FakeGoogleDriveSyncService(
      authService: authService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );
    final before = settingsRepository.load().categories;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('분류 수정').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '바뀐 이름');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    expect(find.text('선택을 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
    expect(
      settingsRepository.load().categories.map((c) => (c.id, c.label)),
      before.map((c) => (c.id, c.label)),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('adding a name whose id hash collides keeps both categories', (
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
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    // 'a~' and 'b_' share the legacy hash id custom_19470.
    for (final name in ['a~', 'b_']) {
      await tester.tap(find.text('분류 추가'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, name);
      await tester.tap(find.widgetWithText(FilledButton, '추가'));
      await tester.pumpAndSettle();
    }

    final custom = settingsRepository
        .load()
        .categories
        .where((c) => c.id.startsWith('custom_'))
        .map((c) => (c.id, c.label));
    expect(custom, [('custom_19470', 'a~'), ('custom_19470_2', 'b_')]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('category dialogs keep a category merged while they are open '
      '(#857)', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    // Stands in for a Drive merge: stored, but this screen is not rebuilt.
    Future<void> mergeFromAnotherDevice(String id) =>
        settingsRepository.ensureCategory(
          EventCategory(id: id, label: id, colorValue: 0xff7c3aed),
        );
    List<String> storedIds() =>
        settingsRepository.load().categories.map((c) => c.id).toList();

    await tester.tap(find.text('분류 추가'));
    await tester.pumpAndSettle();
    await mergeFromAnotherDevice('during-add');
    await tester.enterText(find.byType(TextField).last, '새 분류');
    await tester.tap(find.widgetWithText(FilledButton, '추가'));
    await tester.pumpAndSettle();
    expect(storedIds(), contains('during-add'));
    expect(
      settingsRepository.load().categories.map((c) => c.label),
      contains('새 분류'),
    );

    await tester.tap(find.byTooltip('분류 수정').first);
    await tester.pumpAndSettle();
    await mergeFromAnotherDevice('during-edit');
    await tester.enterText(find.byType(TextField).last, '바뀐 이름');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(storedIds(), containsAll(['during-add', 'during-edit']));
    expect(
      settingsRepository.load().categories.map((c) => c.label),
      contains('바뀐 이름'),
    );

    await tester.tap(find.byTooltip('분류 삭제').first);
    await tester.pumpAndSettle();
    await mergeFromAnotherDevice('during-delete');
    final before = storedIds().length;
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pumpAndSettle();
    expect(
      storedIds(),
      containsAll(['during-add', 'during-edit', 'during-delete']),
    );
    expect(storedIds(), hasLength(before - 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('deleting a category with events', () {
    const study = EventCategory(
      id: 'custom_study',
      label: '공부',
      colorValue: 0xff335577,
    );
    CalendarEvent studyEvent(String id, {bool weekly = false}) => CalendarEvent(
      id: id,
      title: id,
      startAt: DateTime.utc(2026, 12, 24, 1),
      endAt: DateTime.utc(2026, 12, 24, 2),
      allDay: false,
      category: study,
      colorValue: study.colorValue,
      recurrence: weekly
          ? const RecurrenceRule(frequency: RecurrenceFrequency.weekly)
          : const RecurrenceRule(),
      createdAt: DateTime.utc(2026, 12, 1),
      updatedAt: DateTime.utc(2026, 12, 1),
    );

    Future<(SettingsRepository, _CategoryDeletionRepository)> openCategories(
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.ensureCategory(study);
      final initial = settingsRepository.load();
      await settingsRepository.save(
        initial.copyWith(
          academicProfile: const AcademicProfile(
            universityId: 'smu',
            universityName: '상명대학교',
            schoolKind: 'fourYear',
            lmsCategoryId: 'custom_study',
          ),
        ),
        changedFrom: initial,
      );
      final authService = _FakeGoogleDriveAuthService(account: null);
      final notificationService = _FakeNotification();
      final eventRepository = _CategoryDeletionRepository([
        studyEvent('single'),
        studyEvent('series', weekly: true),
      ]);
      final driveSyncService = _FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
            // The real widget refresh waits on platform IO the test never runs.
            eventCommandServiceProvider.overrideWithValue(
              EventCommandService(
                repository: eventRepository,
                settingsRepository: settingsRepository,
                notificationService: notificationService,
                syncService: _FakeSync(),
              ),
            ),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('category-settings-navigation')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('category-custom_study')),
          matching: find.byTooltip('분류 삭제'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('"공부" 분류에 일정 2개가 있어요. 일정을 어떻게 할까요?'), findsOneWidget);
      return (settingsRepository, eventRepository);
    }

    List<String> categoryIds(SettingsRepository settings) =>
        settings.load().categories.map((c) => c.id).toList();

    testWidgets('cancel keeps the category and its events', (tester) async {
      final (settings, events) = await openCategories(tester);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();

      expect(categoryIds(settings), contains(study.id));
      expect(events.stored.every((e) => e.category.id == study.id), isTrue);
      expect(events.stored.every((e) => e.deletedAt == null), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('move puts every event in the chosen category first', (
      tester,
    ) async {
      final (settings, events) = await openCategories(tester);
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pumpAndSettle();

      expect(categoryIds(settings), isNot(contains(study.id)));
      expect(
        events.stored.map((e) => e.category.id),
        everyElement(EventCategory.basic.id),
      );
      expect(events.stored.every((e) => e.deletedAt == null), isTrue);
      // The LMS destination follows the events, so a refresh keeps them.
      expect(
        settings.load().academicProfile?.lmsCategoryId,
        EventCategory.basic.id,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('delete asks again, then tombstones the events', (
      tester,
    ) async {
      final (settings, events) = await openCategories(tester);
      await tester.tap(
        find.byKey(const ValueKey('category-delete-events-option')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('일정 2개를 삭제할까요? 삭제한 일정은 되돌릴 수 없어요.'), findsOneWidget);
      // Backing out of the second confirmation changes nothing.
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(categoryIds(settings), contains(study.id));
      expect(events.stored.every((e) => e.deletedAt == null), isTrue);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('category-custom_study')),
          matching: find.byTooltip('분류 삭제'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('category-delete-events-option')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('category-delete-events-confirm')),
      );
      await tester.pumpAndSettle();

      expect(categoryIds(settings), isNot(contains(study.id)));
      expect(events.stored.every((e) => e.deletedAt != null), isTrue);
      expect(
        events.stored.map((e) => e.syncStatus),
        everyElement('pending_delete'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('leaving the screen mid-move still removes the category', (
      tester,
    ) async {
      final (settings, events) = await openCategories(tester);
      events.moveGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      events.moveGate!.complete();
      await tester.pumpAndSettle();

      expect(categoryIds(settings), isNot(contains(study.id)));
      expect(
        events.stored.map((e) => e.category.id),
        everyElement(EventCategory.basic.id),
      );
    });

    testWidgets('a failed move keeps the category and says so', (tester) async {
      final (settings, events) = await openCategories(tester);
      events.failCategoryUpdate = true;
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pumpAndSettle();

      expect(
        find.text('분류의 일정을 처리하지 못해 분류를 남겼어요. 다시 시도해 주세요.'),
        findsOneWidget,
      );
      expect(categoryIds(settings), contains(study.id));
      expect(events.stored.every((e) => e.category.id == study.id), isTrue);
      expect(settings.load().academicProfile?.lmsCategoryId, study.id);
      await tester.pumpWidget(const SizedBox.shrink());
    });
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
    final authService = _FakeGoogleDriveAuthService(
      account: const GoogleDriveAccount(email: 'linked@example.com'),
      authorizationAvailable: false,
    );
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await _openAccountSettings(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -2200));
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
          final authService = _FakeGoogleDriveAuthService(
            account: const GoogleDriveAccount(email: 'linked@example.com'),
          );
          final notificationService = _FakeNotification();
          final eventRepository = _FakeEventRepository();
          final syncCompletion = Completer<void>();
          var failSync = false;
          final driveSyncService = _FakeGoogleDriveSyncService(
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
                syncServiceProvider.overrideWithValue(_FakeSync()),
              ],
              child: const MaterialApp(home: SettingsPage()),
            ),
          );
          await tester.pumpAndSettle();
          await _openAccountSettings(tester);
          await tester.drag(find.byType(ListView), const Offset(0, -2200));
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
          expect(driveSyncService.restoreNowCalls, 0);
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

  testWidgets('swiping the monthly calendar moves to the next month', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    final startMonth = container.read(visibleMonthProvider);

    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(
      container.read(visibleMonthProvider),
      DateTime(startMonth.year, startMonth.month + 1),
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'vertical month drag skips blanks and continues into the next month',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 754);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          monthNavigationMode: MonthNavigationMode.vertical,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );
      container.read(selectedDateProvider.notifier).state = DateTime(
        2026,
        8,
        31,
      );
      container.read(visibleMonthProvider.notifier).state = DateTime(2026, 8);
      await tester.pumpAndSettle();

      final list = find.byKey(const ValueKey('continuous-month-scroll'));
      await tester.drag(list, const Offset(0, -360));
      await tester.pumpAndSettle();

      final august = find.byKey(const ValueKey('continuous-month-2026-8'));
      final september = find.byKey(const ValueKey('continuous-month-2026-9'));
      final august31 = find.descendant(
        of: august,
        matching: find.byKey(const ValueKey('day-cell-2026-8-31')),
      );
      final september2 = find.descendant(
        of: september,
        matching: find.byKey(const ValueKey('day-cell-2026-9-2')),
      );
      expect(august31, findsOneWidget);
      expect(september2, findsOneWidget);

      final drag = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await drag.down(tester.getCenter(august31));
      await drag.moveTo(tester.getCenter(september2));
      await tester.pump();
      final rangedGrids = tester
          .widgetList<CalendarMonthGrid>(find.byType(CalendarMonthGrid))
          .where(
            (grid) =>
                grid.externalRangeStart != null &&
                grid.externalRangeEnd != null,
          )
          .toList();
      expect(rangedGrids, isNotEmpty);
      expect(rangedGrids.first.externalRangeStart, DateTime(2026, 8, 31));
      expect(rangedGrids.first.externalRangeEnd, DateTime(2026, 9, 2));
      expect(
        find.byKey(const ValueKey('selected-range-2026-8-30')),
        findsWidgets,
      );
      await drag.up();
      await tester.pumpAndSettle();

      expect(find.byType(EventEditorDialog), findsOneWidget);
      final editor = tester.widget<EventEditorDialog>(
        find.byType(EventEditorDialog),
      );
      expect(editor.initialDate, DateTime(2026, 8, 31));
      expect(editor.initialEndDate, DateTime(2026, 9, 2));

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('vertical month position stays fixed while search opens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 754);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    await settingsRepository.save(
      settingsRepository.load().copyWith(
        monthNavigationMode: MonthNavigationMode.vertical,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    ListView monthList() => tester.widget<ListView>(
      find.byKey(const ValueKey('continuous-month-scroll')),
    );

    final initialList = monthList();
    initialList.controller!.jumpTo(
      initialList.controller!.offset + initialList.itemExtent! * 2.25,
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    final monthBeforeSearch = container.read(visibleMonthProvider);
    final settledList = monthList();
    final itemExtentBefore = settledList.itemExtent!;
    final logicalOffsetBefore =
        settledList.controller!.offset / settledList.itemExtent!;

    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();

    final resizedList = monthList();
    final logicalOffsetAfter =
        resizedList.controller!.offset / resizedList.itemExtent!;
    expect(container.read(visibleMonthProvider), monthBeforeSearch);
    expect(resizedList.itemExtent, itemExtentBefore);
    expect(logicalOffsetAfter, closeTo(logicalOffsetBefore, 0.01));

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'vertical month scroll is not pulled back by mid-scroll rebuilds',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          monthNavigationMode: MonthNavigationMode.vertical,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );
      container.read(selectedDateProvider.notifier).state = DateTime(
        2026,
        8,
        10,
      );
      container.read(visibleMonthProvider.notifier).state = DateTime(2026, 8);
      await tester.pumpAndSettle();

      final listFinder = find.byKey(const ValueKey('continuous-month-scroll'));
      final controller = tester.widget<ListView>(listFinder).controller!;
      final itemExtent = tester.widget<ListView>(listFinder).itemExtent!;
      final startOffset = controller.offset;

      // Hold a drag across several months, then let the page rebuild while the
      // finger is still down (as async event loads or a caught fling do).
      final gesture = await tester.startGesture(tester.getCenter(listFinder));
      for (var i = 0; i < 30; i += 1) {
        await gesture.moveBy(Offset(0, -itemExtent / 10));
        await tester.pump(const Duration(milliseconds: 8));
      }
      final draggedOffset = controller.offset;
      expect(draggedOffset - startOffset, greaterThan(itemExtent * 2.5));

      (tester.element(find.byType(MonthCalendarPage)) as StatefulElement)
          .markNeedsBuild();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.offset, closeTo(draggedOffset, 1));

      await gesture.moveBy(Offset(0, -itemExtent / 10));
      await tester.pump();
      expect(controller.offset, greaterThan(draggedOffset));
      await gesture.up();
      await tester.pumpAndSettle();
      final settledMonth = container.read(visibleMonthProvider);
      expect(settledMonth.isAfter(DateTime(2026, 10)), isTrue);

      // An explicit request (Today) for the last reported month still stops a
      // fling that is carrying the calendar into later months.
      await tester.fling(listFinder, Offset(0, -itemExtent), 4000);
      await tester.pump(const Duration(milliseconds: 50));
      container.read(selectedDateProvider.notifier).state = DateTime(
        settledMonth.year,
        settledMonth.month,
        2,
      );
      await tester.pumpAndSettle();
      expect(container.read(visibleMonthProvider), settledMonth);
      final settledList = tester.widget<ListView>(listFinder);
      final settledPages = settledList.controller!.offset / itemExtent;
      expect(settledPages, closeTo(settledPages.roundToDouble(), 0.001));

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (platform, themeMode) in [
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android])
      for (final mode in [AppThemeMode.light, AppThemeMode.dark])
        (platform, mode),
  ]) {
    testWidgets(
      '$platform $themeMode day schedule sheet expands from header and empty space',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'defaultCalendarView': 'month',
        });
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(preferences: preferences);

        await settingsRepository.save(
          settingsRepository.load().copyWith(themeMode: themeMode),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settingsRepository),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(_FakeSync()),
              eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(DailyApp)),
        );
        final month = container.read(visibleMonthProvider);
        final dayCell = find
            .byWidgetPredicate((widget) {
              final key = widget.key;
              return key is ValueKey<String> &&
                  key.value.startsWith(
                    'day-cell-${month.year}-${month.month}-',
                  );
            })
            .hitTestable()
            .first;
        expect(dayCell, findsOneWidget);

        await tester.tap(dayCell);
        await tester.pumpAndSettle();

        final sheet = tester.widget<DraggableScrollableSheet>(
          find.byType(DraggableScrollableSheet),
        );
        expect(sheet.initialChildSize, 0.68);
        // Touch platforms close by dragging below the 0.4 small stage.
        expect(sheet.minChildSize, 0);
        expect(sheet.snapSizes, const [0.4, 0.68]);
        expect(sheet.maxChildSize, 0.96);
        expect(sheet.snap, isTrue);
        expect(sheet.shouldCloseOnMinExtent, isTrue);
        final bottomSheet = tester.widget<BottomSheet>(
          find.byType(BottomSheet),
        );
        expect(
          bottomSheet.backgroundColor,
          themeMode == AppThemeMode.dark
              ? const Color(0xff1c1c1e)
              : Colors.white,
        );
        expect((bottomSheet.shape! as RoundedRectangleBorder).side.width, 0.5);
        expect(
          find.byKey(const ValueKey('day-sheet-drag-handle')),
          findsOneWidget,
        );
        final controller = sheet.controller!;
        for (final fromHeader in [true, false]) {
          controller.jumpTo(0.4);
          await tester.pumpAndSettle();
          final panelRect = tester.getRect(find.byType(EventDetailsPanel));
          final point = fromHeader
              ? tester.getCenter(
                  find.byKey(const ValueKey('event-details-date-label')),
                )
              : Offset(panelRect.left + 8, panelRect.bottom - 25);
          await tester.dragFrom(point, const Offset(0, -180));
          await tester.pumpAndSettle();
          expect(controller.size, greaterThan(0.4));
        }
        controller.jumpTo(sheet.initialChildSize);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EventDetailsPanel>(find.byType(EventDetailsPanel))
              .scrollController,
          isNotNull,
        );

        final selectedDate = container.read(selectedDateProvider);
        final targetDay = selectedDate.day == 1 ? 2 : 1;
        final targetCell = find.byKey(
          ValueKey('day-cell-${month.year}-${month.month}-$targetDay'),
        );
        expect(targetCell, findsOneWidget);

        await tester.tapAt(tester.getCenter(targetCell));
        await tester.pumpAndSettle();

        expect(find.byType(EventDetailsPanel), findsNothing);
        expect(container.read(selectedDateProvider), selectedDate);

        // One long downward drag from the large stage closes the sheet.
        await tester.tap(dayCell);
        await tester.pumpAndSettle();
        final reopened = tester
            .widget<DraggableScrollableSheet>(
              find.byType(DraggableScrollableSheet),
            )
            .controller!;
        reopened.jumpTo(0.96);
        await tester.pumpAndSettle();
        final gesture = await tester.startGesture(
          tester.getCenter(
            find.byKey(const ValueKey('event-details-date-label')),
          ),
        );
        final screenHeight =
            tester.view.physicalSize.height / tester.view.devicePixelRatio;
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(Offset(0, screenHeight * .6 / 20));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byType(EventDetailsPanel), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  for (final (platform, navigationMode) in [
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android])
      for (final mode in MonthNavigationMode.values) (platform, mode),
  ]) {
    testWidgets(
      '$platform $navigationMode day sheet reveals the whole month and restores after a drag',
      (tester) async {
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'defaultCalendarView': 'month',
          'monthNavigationMode': navigationMode.name,
        });
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(preferences: preferences);
        final now = DateTime.now();
        final sourceDate = DateTime(now.year, now.month, 2);
        final targetDate = DateTime(now.year, now.month);
        final coveredDate = DateTime(now.year, now.month, 28);
        final event = CalendarEvent(
          id: 'sheet-month-drag-event',
          title: '월간 이동 일정',
          startAt: DateTime(
            sourceDate.year,
            sourceDate.month,
            sourceDate.day,
            9,
          ),
          endAt: DateTime(
            sourceDate.year,
            sourceDate.month,
            sourceDate.day,
            10,
          ),
          allDay: false,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: now,
          updatedAt: now,
        );
        final earlierEvent = event.copyWith(
          id: 'sheet-earlier-event',
          title: '앞 일정',
          startAt: event.startAt.subtract(const Duration(hours: 2)),
          endAt: event.endAt.subtract(const Duration(hours: 2)),
        );
        final eventRepository = _PendingSaveStreamingEventRepository([
          earlierEvent,
          event,
        ]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settingsRepository),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(_FakeSync()),
              eventRepositoryProvider.overrideWithValue(eventRepository),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(DailyApp)),
        );

        final sourceCell = find
            .byKey(
              ValueKey(
                'day-cell-${sourceDate.year}-${sourceDate.month}-${sourceDate.day}',
              ),
            )
            .hitTestable(at: const Alignment(0, -0.8))
            .first;
        final targetCell = find
            .byKey(
              ValueKey(
                'day-cell-${targetDate.year}-${targetDate.month}-${targetDate.day}',
              ),
            )
            .hitTestable()
            .first;
        expect(sourceCell, findsOneWidget);
        expect(targetCell, findsOneWidget);
        final targetPosition = tester.getCenter(targetCell);
        final coveredCell = find
            .byKey(
              ValueKey('day-cell-${coveredDate.year}-${coveredDate.month}-28'),
            )
            .hitTestable()
            .first;
        final coveredCellRect = tester.getRect(coveredCell);
        final calendar = find.byKey(
          const ValueKey('calendar-content-repaint-boundary'),
        );
        final calendarRect = tester.getRect(calendar);

        await tester.tapAt(
          tester.getRect(sourceCell).topCenter + const Offset(0, 4),
        );
        await tester.pumpAndSettle();

        final eventDrag = find.byKey(
          const ValueKey('event-drag-sheet-month-drag-event'),
        );
        expect(eventDrag, findsOneWidget);
        final originalEventSize = tester.getSize(eventDrag);
        final initialSheetHeight = tester
            .getSize(find.byType(EventDetailsPanel))
            .height;
        var gesture = await tester.startGesture(tester.getCenter(eventDrag));
        await tester.pump(const Duration(milliseconds: 350));

        final feedback = find.byKey(
          const ValueKey('calendar-event-drag-feedback-sheet-month-drag-event'),
        );
        expect(feedback, findsOneWidget);
        expect(
          find.byWidgetPredicate((widget) => widget is DragTarget),
          findsWidgets,
        );
        expect(tester.getSize(feedback), originalEventSize);
        final originalOpacity = tester.widget<Opacity>(
          find.descendant(of: eventDrag, matching: find.byType(Opacity)),
        );
        expect(originalOpacity.opacity, 0);
        await gesture.moveBy(const Offset(12, 8));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), originalEventSize);
        expect(
          find.byKey(const ValueKey('calendar-event-source-feedback')),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byType(EventDetailsPanel)).height,
          initialSheetHeight,
        );
        final sheetBounds = tester.getRect(find.byType(BottomSheet));
        expect(sheetBounds.contains(coveredCellRect.center), isTrue);
        await gesture.moveTo(
          Offset(sheetBounds.center.dx, sheetBounds.top + 8),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), originalEventSize);
        expect(
          tester.getSize(find.byType(EventDetailsPanel)).height,
          initialSheetHeight,
        );
        expect(
          find
              .byKey(
                ValueKey(
                  'event-drop-target-${targetDate.year}-${targetDate.month}-${targetDate.day}',
                ),
              )
              .hitTestable(),
          findsOneWidget,
        );

        await gesture.moveTo(targetPosition);
        await tester.pump();
        expect(tester.getSize(feedback), originalEventSize);
        await tester.pump(const Duration(milliseconds: 85));
        expect(tester.getSize(feedback), originalEventSize);
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          tester.getSize(find.byType(EventDetailsPanel)).height,
          initialSheetHeight,
        );
        expect(tester.getRect(calendar), calendarRect);
        expect(tester.getRect(coveredCell), coveredCellRect);
        expect(
          tester.getTopLeft(find.byType(BottomSheet)).dy,
          greaterThanOrEqualTo(calendarRect.bottom),
        );
        expect(feedback, findsOneWidget);
        expect(
          find.byKey(const ValueKey('calendar-event-source-feedback')),
          findsOneWidget,
        );
        expect(tester.getSize(feedback), originalEventSize);
        final compactSize = tester.getSize(feedback);
        await gesture.moveTo(coveredCellRect.center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), compactSize);
        expect(tester.getRect(calendar), calendarRect);
        expect(
          find
              .byKey(
                ValueKey(
                  'event-drop-target-${coveredDate.year}-${coveredDate.month}-28',
                ),
              )
              .hitTestable(),
          findsOneWidget,
        );
        final returnPosition = tester.getCenter(find.byType(BottomSheet));
        await gesture.moveTo(returnPosition);
        await tester.pump();
        expect(tester.getSize(feedback), compactSize);
        await tester.pump(const Duration(milliseconds: 85));
        final growingSize = tester.getSize(feedback);
        expect(growingSize, originalEventSize);
        expect(
          tester.getCenter(feedback),
          offsetMoreOrLessEquals(returnPosition),
        );
        expect(
          find.descendant(of: feedback, matching: find.text(event.title)),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), originalEventSize);
        expect(tester.getRect(find.byType(BottomSheet)), sheetBounds);
        expect(
          find.byKey(const ValueKey('calendar-event-source-feedback')),
          findsOneWidget,
        );
        expect(eventRepository.savedEvents, isEmpty);

        final earlierDrag = find.byKey(
          const ValueKey('event-drag-sheet-earlier-event'),
        );
        final earlierRect = tester.getRect(earlierDrag);
        await gesture.moveTo(
          Offset(earlierRect.center.dx, earlierRect.top + 2),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), originalEventSize);
        await gesture.moveBy(const Offset(0, 1));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          container
              .read(appSettingsProvider)
              .calendarManualEventOrders
              .values
              .single
              .eventKeys
              .where({event.id, earlierEvent.id}.contains),
          [event.id, earlierEvent.id],
        );
        expect(eventRepository.savedEvents, isEmpty);
        expect(tester.getRect(find.byType(BottomSheet)), sheetBounds);

        gesture = await tester.startGesture(tester.getCenter(eventDrag));
        await tester.pump(const Duration(milliseconds: 350));
        await gesture.moveTo(targetPosition);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 85));
        expect(tester.getSize(feedback), originalEventSize);
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), compactSize);
        await gesture.cancel();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(eventRepository.savedEvents, isEmpty);
        expect(tester.getRect(find.byType(BottomSheet)), sheetBounds);
        expect(feedback, findsNothing);

        final dropGesture = await tester.startGesture(
          tester.getCenter(eventDrag),
        );
        await tester.pump(const Duration(milliseconds: 350));
        await dropGesture.moveTo(targetPosition);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        await dropGesture.moveTo(coveredCellRect.center);
        await tester.pump();
        await dropGesture.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getRect(find.byType(BottomSheet)), sheetBounds);

        expect(eventRepository.savedEvents, hasLength(1));
        expect(
          find.byKey(
            ValueKey(
              'event-drop-target-${targetDate.year}-${targetDate.month}-${targetDate.day}',
            ),
          ),
          findsNothing,
        );
        final saved = eventRepository.savedEvents.single;
        expect(saved.startAt, DateTime(now.year, now.month, 28, 9));
        expect(saved.endAt, DateTime(now.year, now.month, 28, 10));

        await tester.tapAt(targetPosition);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(EventDetailsPanel), findsNothing);
        expect(container.read(selectedDateProvider), sourceDate);

        await tester.tap(coveredCell);
        await tester.pump();
        expect(container.read(selectedDateProvider), coveredDate);

        eventRepository.completeSave();
        await tester.pumpAndSettle();

        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets(
    'month grid drop orders the day by the rows shown under a search (#860)',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, 10);
      CalendarEvent eventOn(DateTime day, String id, String title, int hour) =>
          CalendarEvent(
            id: id,
            title: title,
            startAt: DateTime(day.year, day.month, day.day, hour),
            endAt: DateTime(day.year, day.month, day.day, hour + 1),
            allDay: false,
            category: EventCategory.basic,
            colorValue: EventCategory.basic.colorValue,
            createdAt: now,
            updatedAt: now,
          );
      final shownFirst = eventOn(day, 'search-drop-shown', '팀 회의', 9);
      final moving = eventOn(day, 'search-drop-moving', '이동 회의', 10);
      // Filtered out by the search, so the drop must not order it.
      final hiddenTarget = eventOn(day, 'search-drop-hidden', '점심 약속', 8);
      final eventRepository = _RecordingStreamingEventRepository([
        shownFirst,
        moving,
        hiddenTarget,
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );
      container.read(calendarSearchQueryProvider.notifier).state = '회의';
      await tester.pumpAndSettle();

      final flag = find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'event-span-${moving.id}-',
                ),
          )
          .hitTestable();
      expect(flag, findsOneWidget);
      final shownFlag = find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'event-span-${shownFirst.id}-',
                ),
          )
          .hitTestable();
      final shownRect = tester.getRect(shownFlag);
      final gesture = await tester.startGesture(tester.getCenter(flag));
      await tester.pump(const Duration(milliseconds: 360));
      await gesture.moveTo(Offset(shownRect.center.dx, shownRect.top + 1));
      await tester.pump(const Duration(milliseconds: 150));
      await gesture.moveBy(const Offset(0, 1));
      await tester.pump(const Duration(milliseconds: 150));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(eventRepository.savedEvents, isEmpty);
      // The hidden row keeps its time slot instead of being pinned by a
      // drop the user made without seeing it.
      expect(
        container
            .read(appSettingsProvider)
            .calendarManualEventOrders[calendarDateKey(day)]
            ?.eventKeys,
        [moving.id, shownFirst.id],
      );

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('canceling an event drag restores the lifted event in place', (
    tester,
  ) async {
    final now = DateTime.now();
    final event = CalendarEvent(
      id: 'cancel-drag-event',
      title: '취소 복귀 일정',
      startAt: now,
      endAt: now.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              child: CalendarEventDraggable(
                key: const ValueKey('cancel-event-drag'),
                event: event,
                child: const Material(
                  child: SizedBox(
                    height: 64,
                    child: Center(child: Text('취소 복귀 일정')),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final draggable = find.byKey(const ValueKey('cancel-event-drag'));
    final gesture = await tester.startGesture(tester.getCenter(draggable));
    await tester.pump(const Duration(milliseconds: 350));

    final feedback = find.byKey(
      const ValueKey('calendar-event-drag-feedback-cancel-drag-event'),
    );
    expect(feedback, findsOneWidget);
    expect(
      tester
          .widget<Opacity>(
            find.descendant(of: draggable, matching: find.byType(Opacity)),
          )
          .opacity,
      0,
    );

    await gesture.moveBy(const Offset(120, -80));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(feedback, findsNothing);
    expect(find.text('취소 복귀 일정'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Daily reschedules saved event notifications on app start', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final event = CalendarEvent(
      id: 'event-notify',
      title: '알림 테스트',
      startAt: DateTime.now().add(const Duration(hours: 1)),
      endAt: DateTime.now().add(const Duration(hours: 2)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      reminderMinutesBefore: 0,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    final notificationService = _FakeNotification();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            _FakeEventRepository(events: [event]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(notificationService.initializeCalls, 1);
    expect(notificationService.scheduledEventIds, ['event-notify']);
    expect(notificationService.scheduledImmediateFlags, [false]);

    await tester.pumpWidget(const SizedBox.shrink());
  });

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
      final authService = _FakeGoogleDriveAuthService(account: null);
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      final driveSyncService = _FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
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
      await tester.tap(find.byTooltip('설정'));
      await tester.pumpAndSettle();
      await _openAccountSettings(tester);
      await tester.drag(find.byType(ListView), const Offset(0, -2200));
      await tester.pumpAndSettle();

      await tester.tap(find.text('로컬 데이터 초기화'));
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
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(account: null),
          ),
          syncServiceProvider.overrideWithValue(_FakeSync()),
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
      final authService = _FakeGoogleDriveAuthService(
        account: null,
        signInAccount: const GoogleDriveAccount(email: 'new@example.com'),
      );
      final eventRepository = _FakeEventRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            universityDirectoryProvider.overrideWith(
              (_) async => universityDirectory,
            ),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            alarmServiceProvider.overrideWithValue(
              const UnsupportedAlarmService(),
            ),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(
              _FakeGoogleDriveSyncService(
                authService: authService,
                eventRepository: eventRepository,
                notificationService: _FakeNotification(),
                settingsRepository: settingsRepository,
              ),
            ),
            syncServiceProvider.overrideWithValue(_FakeSync()),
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
      await _openWelcomeStartPage(tester);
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
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      final authService = _FakeGoogleDriveAuthService(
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
              _FakeGoogleDriveSyncService(
                authService: authService,
                eventRepository: eventRepository,
                notificationService: notificationService,
                settingsRepository: settingsRepository,
              ),
            ),
            syncServiceProvider.overrideWithValue(_FakeSync()),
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
        await _openWelcomeStartPage(tester);
      } else {
        await tester.tap(find.byTooltip('설정'));
        await tester.pumpAndSettle();
        await _openAccountSettings(tester);
        await tester.drag(find.byType(ListView), const Offset(0, -2200));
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
    final notificationService = _FakeNotification();
    final alarmService = _FailingCancelAlarms();
    final start = DateTime.now().add(const Duration(days: 2));
    final eventRepository = _FakeEventRepository(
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
          _FakeGoogleDriveAuthService(account: null),
        ),
        syncServiceProvider.overrideWithValue(_FakeSync()),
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
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(account: null),
            ),
            syncServiceProvider.overrideWithValue(_FakeSync()),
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
        final authService = _FakeGoogleDriveAuthService();
        final notificationService = _FakeNotification();
        final alarmService = _RecordingAlarmService();
        final eventRepository = _FakeEventRepository();
        final driveSyncService = _FakeGoogleDriveSyncService(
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
              syncServiceProvider.overrideWithValue(_FakeSync()),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('설정'));
        await tester.pumpAndSettle();
        await _openAccountSettings(tester);
        await tester.drag(find.byType(ListView), const Offset(0, -2200));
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
    final authService = _FakeGoogleDriveAuthService(account: null);
    final notificationService = _FakeNotification(
      failCancelEventReminder: true,
      failCancelMorningBriefing: true,
    );
    final eventRepository = _FakeEventRepository(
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
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('설정'));
    await tester.pumpAndSettle();
    await _openAccountSettings(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -2200));
    await tester.pumpAndSettle();

    await tester.tap(find.text('로컬 데이터 초기화'));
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
    'day schedule sheet swipes to the previous and next day across a month boundary (#693)',
    (tester) async {
      final now = DateTime.now();
      final lastDay = DateTime(now.year, now.month + 1, 0);
      final nextDay = DateTime(now.year, now.month + 1, 1);
      final container = await _pumpDaySheetSwipeApp(tester, lastDay, nextDay);
      final panel = find.byType(EventDetailsPanel);
      Finder inPanel(String text) =>
          find.descendant(of: panel, matching: find.text(text));

      await tester.tap(
        find
            .byKey(
              ValueKey(
                'day-number-${lastDay.year}-${lastDay.month}-${lastDay.day}',
              ),
            )
            .hitTestable()
            .first,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<EventDetailsPanel>(panel).date, lastDay);
      expect(inPanel('월말 일정'), findsOneWidget);

      // Left swipe: next day, crossing into the next month without reopening.
      await tester.drag(
        find.byKey(const ValueKey('event-details-date-label')),
        const Offset(-200, 0),
      );
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(tester.widget<EventDetailsPanel>(panel).date, nextDay);
      expect(container.read(selectedDateProvider), nextDay);
      expect(
        container.read(visibleMonthProvider),
        DateTime(nextDay.year, nextDay.month),
      );
      expect(inPanel('월초 일정'), findsOneWidget);
      expect(inPanel('월말 일정'), findsNothing);

      // Right swipes: back to the month end, then to an empty earlier day.
      for (final expected in [
        lastDay,
        DateTime(lastDay.year, lastDay.month, lastDay.day - 1),
      ]) {
        await tester.drag(
          find.byKey(const ValueKey('event-details-date-label')),
          const Offset(200, 0),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<EventDetailsPanel>(panel).date, expected);
        expect(container.read(selectedDateProvider), expected);
      }
      expect(inPanel('월말 일정'), findsNothing);
      expect(inPanel('월초 일정'), findsNothing);
      expect(inPanel('일정이 없어요.'), findsOneWidget);

      // A short horizontal nudge below both thresholds keeps the date.
      await tester.timedDrag(
        find.byKey(const ValueKey('event-details-date-label')),
        const Offset(-30, 0),
        const Duration(milliseconds: 600),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<EventDetailsPanel>(panel).date,
        DateTime(lastDay.year, lastDay.month, lastDay.day - 1),
      );

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a day sheet closes once the widened window shows the sidebar (#966)',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 860);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now();
      final lastDay = DateTime(now.year, now.month + 1, 0);
      final nextDay = DateTime(now.year, now.month + 1, 1);
      await _pumpDaySheetSwipeApp(tester, lastDay, nextDay);
      await tester.tap(
        find
            .byKey(
              ValueKey(
                'day-number-${lastDay.year}-${lastDay.month}-${lastDay.day}',
              ),
            )
            .hitTestable()
            .first,
      );
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('day-sheet-swipe-navigator'));
      expect(sheet, findsOneWidget);

      tester.view.physicalSize = const Size(1400, 1000);
      await tester.pumpAndSettle();
      // Only the sidebar lists the day now; the sheet would repeat it.
      expect(sheet, findsNothing);
      expect(find.byType(EventDetailsPanel), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'day schedule sheet slides with the finger and in the swipe direction (#788)',
    (tester) async {
      final now = DateTime.now();
      final lastDay = DateTime(now.year, now.month + 1, 0);
      final nextDay = DateTime(now.year, now.month + 1, 1);
      await _pumpDaySheetSwipeApp(tester, lastDay, nextDay);
      final panel = find.byType(EventDetailsPanel);
      final label = find.byKey(const ValueKey('event-details-date-label'));
      DateTime shownDate() => tester.widget<EventDetailsPanel>(panel).date;
      double offset() => tester
          .widget<Transform>(
            find.byKey(const ValueKey('day-sheet-swipe-offset')),
          )
          .transform
          .getTranslation()
          .x;

      await tester.tap(
        find
            .byKey(
              ValueKey(
                'day-number-${lastDay.year}-${lastDay.month}-${lastDay.day}',
              ),
            )
            .hitTestable()
            .first,
      );
      await tester.pumpAndSettle();
      expect(shownDate(), lastDay);
      expect(offset(), 0);
      // Both neighbouring days are already loading, so a swipe does not
      // flash a loading indicator while the new day's query starts.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(EventDetailsPanel)),
      );
      for (final day in [
        DateTime(lastDay.year, lastDay.month, lastDay.day - 1),
        nextDay,
      ]) {
        expect(
          container.exists(
            eventsInRangeProvider(
              CalendarRange(day, DateTime(day.year, day.month, day.day + 1)),
            ),
          ),
          isTrue,
          reason: '$day',
        );
      }

      // While dragging, the content follows the finger.
      final gesture = await tester.startGesture(tester.getCenter(label));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(-10, 0));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(offset(), lessThan(-20));
      // Back below the thresholds: released slowly, it returns in place.
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(8, 0));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(shownDate(), lastDay);
      expect(offset(), 0);

      // Left swipe: the next day enters from the right.
      await tester.drag(label, const Offset(-200, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      await tester.pump(const Duration(milliseconds: 40));
      expect(shownDate(), nextDay);
      expect(offset(), greaterThan(0));
      await tester.pumpAndSettle();
      expect(offset(), 0);

      // Accessibility "previous day": same direction rules, entering from
      // the left.
      final semantics = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('day-sheet-swipe-navigator')),
              matching: find.byType(Semantics),
            )
            .first,
      );
      final actions = semantics.properties.customSemanticsActions!;
      actions.entries.firstWhere((e) => e.key.label == '이전 날').value();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      await tester.pump(const Duration(milliseconds: 40));
      expect(shownDate(), lastDay);
      expect(offset(), lessThan(0));
      await tester.pumpAndSettle();
      expect(offset(), 0);

      // A gesture canceled during the slide-out (vertical scroll won the
      // arena) still completes the requested day change.
      await tester.drag(label, const Offset(-200, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(shownDate(), lastDay);
      tester
          .widget<GestureDetector>(
            find.byKey(const ValueKey('day-sheet-swipe-navigator')),
          )
          .onHorizontalDragCancel!();
      await tester.pumpAndSettle();
      expect(shownDate(), nextDay);
      expect(offset(), 0);
      actions.entries.firstWhere((e) => e.key.label == '이전 날').value();
      await tester.pumpAndSettle();
      expect(shownDate(), lastDay);

      // Reduce motion: the date changes at once without sliding.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      await tester.drag(label, const Offset(-200, 0));
      await tester.pump();
      expect(shownDate(), nextDay);
      expect(offset(), 0);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  group('calendar toolbar LMS sync button (#348)', () {
    Future<_ToolbarLms> pumpToolbar(
      WidgetTester tester, {
      required bool connected,
      bool needsLogin = false,
      bool? integrationEnabled,
      TargetPlatform platform = TargetPlatform.windows,
      Size size = const Size(1440, 900),
      Completer<void>? refreshWait,
      List<bool>? refreshes,
      String? savedLogin,
      List<bool>? driveSyncs,
      bool automaticRefreshing = false,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': CalendarViewMode.month.name,
      });
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      if (integrationEnabled != null) {
        await settings.saveGoogleAccount(
          const GoogleAccount(email: 'student@example.com'),
        );
        await settings.saveAcademicProfile(
          const AcademicProfile(
            universityId: 'institution:academyinfo:0000117',
            universityName: '상명대학교',
            schoolKind: 'fourYear',
          ).withLmsConnection(enabled: integrationEnabled),
          expectedGoogleEmail: 'student@example.com',
        );
      }
      final auth = _FakeGoogleDriveAuthService();
      final events = _FakeEventRepository();
      final notifications = _FakeNotification();
      final drive = _FakeGoogleDriveSyncService(
        authService: auth,
        eventRepository: events,
        notificationService: notifications,
        settingsRepository: settings,
        onSyncPending: () async => driveSyncs?.add(true),
      );
      late _ToolbarLms controller;
      // A successful school sign-in ends the lost-login state.
      var loginLost = needsLogin;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(notifications),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(events),
            googleDriveAuthServiceProvider.overrideWithValue(auth),
            googleDriveSyncServiceProvider.overrideWithValue(drive),
            lmsControllerProvider.overrideWith(
              (ref) => controller = _ToolbarLms(
                settings: ref.watch(settingsRepositoryProvider),
                repository: ref.watch(eventRepositoryProvider),
                commands: ref.watch(eventCommandServiceProvider),
                isConnected: () => connected,
                isNeedsLogin: () => loginLost,
                refreshWait: refreshWait,
                onRefresh: (force) {
                  refreshes?.add(force);
                  // The startup refresh is not forced and signs in nothing.
                  if (force) loginLost = false;
                },
                savedLogin: savedLogin,
              )..automaticRefreshing = automaticRefreshing,
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      return controller;
    }

    Future<void> finish(WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    }

    // The narrowest window allows 640; Windows counts its borders in that.
    for (final (platform, width) in [
      (TargetPlatform.windows, 624.0),
      (TargetPlatform.linux, 640.0),
    ]) {
      testWidgets('the whole toolbar fits the narrowest $platform (#1519)', (
        tester,
      ) async {
        addTearDown(tester.platformDispatcher.clearLocalesTestValue);
        for (final locale in const [
          Locale('ko'),
          Locale('en'),
          Locale('ja'),
          Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        ]) {
          tester.platformDispatcher.localesTestValue = [locale];
          await pumpToolbar(
            tester,
            connected: false,
            needsLogin: true,
            integrationEnabled: true,
            platform: platform,
            size: Size(width, 480),
          );
          expect(tester.takeException(), isNull, reason: '$locale');
          final sync = find.byIcon(Icons.sync_rounded);
          final settings = find.byIcon(Icons.settings_rounded);
          for (final control in [
            sync,
            settings,
            find.byType(SegmentedButton<CalendarViewMode>),
          ]) {
            expect(control.hitTestable(), findsOneWidget, reason: '$locale');
            expect(tester.getRect(control).right, lessThanOrEqualTo(width));
          }
          final month = find.descendant(
            of: find.byKey(const ValueKey('calendar-period-button')),
            matching: find.text(
              DateFormat.yMMMM(locale.toLanguageTag()).format(DateTime.now()),
              findRichText: true,
            ),
          );
          expect(month, findsOneWidget, reason: '$locale');
          expect(tester.getRect(month).width, greaterThan(24));
          await finish(tester);
        }
      });
    }

    testWidgets('is hidden when the school is not connected', (tester) async {
      await pumpToolbar(tester, connected: false);
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets('is hidden after the user disconnected the school', (
      tester,
    ) async {
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: false,
      );
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets('is hidden while the school login holds', (tester) async {
      await pumpToolbar(tester, connected: true);
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets('is shown when a connected school needs a new login', (
      tester,
    ) async {
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
      );
      expect(find.byTooltip('지금 동기화'), findsOneWidget);
      await finish(tester);
    });

    testWidgets(
      'starts the school refresh only after the window is resumed (#829)',
      (tester) async {
        final refreshes = <bool>[];
        await pumpToolbar(tester, connected: true, refreshes: refreshes);
        // Before the first lifecycle message the private school browser has no
        // active window to run in.
        expect(tester.binding.lifecycleState, isNull);
        expect(refreshes, isEmpty);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(refreshes, isNotEmpty);
        expect(refreshes, everyElement(isFalse));
        await finish(tester);
      },
    );

    testWidgets('refreshes with force and reports completion', (tester) async {
      final refreshes = <bool>[];
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        refreshes: refreshes,
      );
      final before = refreshes.length;
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pumpAndSettle();
      expect(refreshes.skip(before), [true]);
      expect(find.text('동기화 완료'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('signs in with the saved login instead of a plain refresh', (
      tester,
    ) async {
      final refreshes = <bool>[];
      final driveSyncs = <bool>[];
      final controller = await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        savedLogin: 'student',
        refreshes: refreshes,
        driveSyncs: driveSyncs,
      );
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pumpAndSettle();
      expect(controller.retries, 1);
      expect(driveSyncs, [true]);
      await finish(tester);
    });

    testWidgets('reports an incomplete refresh instead of success', (
      tester,
    ) async {
      final controller = await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
      );
      controller.sync.lastResult = const LmsSyncResult(
        courses: 1,
        activities: 1,
        unscheduled: 0,
        added: 0,
        updated: 0,
        deleted: 0,
        unchanged: 1,
        unresolvedQuizStatuses: 1,
      );
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pumpAndSettle();
      expect(find.text('동기화 완료'), findsNothing);
      expect(find.text('학교 정보를 동기화했어요. 일부는 확인하지 못했어요.'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('keeps the compact phone toolbar inside its width', (
      tester,
    ) async {
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        platform: TargetPlatform.iOS,
        size: const Size(360, 800),
      );
      expect(
        find.byKey(const ValueKey('ios-calendar-toolbar')),
        findsOneWidget,
      );
      expect(find.byTooltip('지금 동기화'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('puts the iOS toolbar right below the safe area (#1307)', (
      tester,
    ) async {
      // Dynamic Island inset: the safe area already clears the status bar.
      tester.view.padding = const FakeViewPadding(top: 62);
      addTearDown(tester.view.resetPadding);
      for (final (platform, key, gap) in [
        (TargetPlatform.iOS, 'ios-calendar-toolbar', 0.0),
        (TargetPlatform.android, 'android-calendar-toolbar', 8.0),
      ]) {
        await pumpToolbar(
          tester,
          connected: false,
          platform: platform,
          size: const Size(393, 852),
        );
        expect(tester.getTopLeft(find.byKey(ValueKey(key))).dy, 62);
        final period = tester.getRect(
          find.byKey(const ValueKey('calendar-period-button')),
        );
        expect(period.top, 62 + gap);
        expect(period.height, 44);
        for (final tooltip in ['오늘', '검색', '검색/필터', '설정']) {
          final action = tester.getRect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is DailyIconAction && widget.tooltip == tooltip,
            ),
          );
          expect(action.top, greaterThanOrEqualTo(62));
          expect(action.center.dy, closeTo(period.center.dy, 0.1));
        }
        await finish(tester);
      }
    });

    IconButton syncButton(WidgetTester tester) => tester.widget<IconButton>(
      find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is DailyIconAction && widget.tooltip == '지금 동기화',
        ),
        matching: find.byType(IconButton),
      ),
    );

    testWidgets('waits for an automatic recovery before it appears (#830)', (
      tester,
    ) async {
      final controller = await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
      );
      controller.setAutomaticRefreshing(true);
      await tester.pump();
      expect(find.byTooltip('지금 동기화'), findsNothing);
      // The recovery ended and the school still asks for a login.
      controller.setAutomaticRefreshing(false);
      await tester.pump();
      expect(find.byTooltip('지금 동기화'), findsOneWidget);
      expect(syncButton(tester).onPressed, isNotNull);
      await finish(tester);
    });

    testWidgets('never appears when an automatic recovery succeeds (#830)', (
      tester,
    ) async {
      final controller = await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        automaticRefreshing: true,
      );
      expect(find.byTooltip('지금 동기화'), findsNothing);
      controller.loginRecovered = true;
      controller.setAutomaticRefreshing(false);
      await tester.pump();
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets('stays disabled while the requested sync runs (#830)', (
      tester,
    ) async {
      final wait = Completer<void>();
      final refreshes = <bool>[];
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        refreshWait: wait,
        refreshes: refreshes,
      );
      final before = refreshes.length;
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pump();
      // The login state already cleared, but the user's request is running.
      expect(find.byTooltip('지금 동기화'), findsOneWidget);
      expect(syncButton(tester).onPressed, isNull);
      await tester.tap(find.byTooltip('지금 동기화'), warnIfMissed: false);
      await tester.pump();
      expect(refreshes.skip(before), [true]);
      wait.complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets(
      'a sync of the previous school account does not hold the next one (#966)',
      (tester) async {
        final wait = Completer<void>();
        final controller = await pumpToolbar(
          tester,
          connected: false,
          needsLogin: true,
          integrationEnabled: true,
          refreshWait: wait,
        );
        await tester.tap(find.byTooltip('지금 동기화'));
        await tester.pump();
        expect(syncButton(tester).onPressed, isNull);

        final previous = controller.accountKey;
        final container = ProviderScope.containerOf(
          tester.element(find.byType(MonthCalendarPage)),
        );
        final settings = container.read(settingsRepositoryProvider);
        await settings.saveGoogleAccount(
          const GoogleAccount(email: 'next@example.com'),
        );
        await settings.saveAcademicProfile(
          const AcademicProfile(
            universityId: 'institution:academyinfo:0000117',
            universityName: '상명대학교',
            schoolKind: 'fourYear',
          ).withLmsConnection(enabled: true),
          expectedGoogleEmail: 'next@example.com',
        );
        container.read(appSettingsProvider.notifier).state = settings.load();
        // The next account's school also asks for a login.
        controller.needsLoginOverride = true;
        controller.setAutomaticRefreshing(false);
        await tester.pump();
        expect(controller.accountKey, isNot(previous));
        expect(syncButton(tester).onPressed, isNotNull);

        // The old result would describe the next account's state.
        wait.complete();
        await tester.pumpAndSettle();
        expect(find.text('학교에 연결하지 못했어요. 다시 시도해 주세요.'), findsNothing);
        expect(syncButton(tester).onPressed, isNotNull);
        await finish(tester);
      },
    );

    testWidgets('a refresh finishing after the screen is gone is harmless', (
      tester,
    ) async {
      final wait = Completer<void>();
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        refreshWait: wait,
      );
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pump();
      await finish(tester);
      wait.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('filter sheet usage analytics (#153)', () {
    Future<(List<AnalyticsRecord>, _GatedSaveSettingsRepository)> pumpFilter(
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': CalendarViewMode.month.name,
      });
      final settingsRepository = _GatedSaveSettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final records = <AnalyticsRecord>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            productAnalyticsProvider.overrideWithValue(
              _RecordingAnalytics(records),
            ),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      return (records, settingsRepository);
    }

    List<Object?> filterOutcomes(List<AnalyticsRecord> records) => [
      for (final record in records)
        if (record.name == AnalyticsEventName.featureUsed &&
            record.attributes['feature'] == 'filter')
          record.attributes['outcome'],
    ];

    Future<void> dismissSheet(WidgetTester tester) async {
      await tester.tapAt(const Offset(10, 10)); // the barrier
      await tester.pumpAndSettle();
    }

    testWidgets(
      'a switch dismissed before its save finishes is still applied',
      (tester) async {
        final (records, repository) = await pumpFilter(tester);
        await tester.tap(find.byIcon(Icons.tune_rounded).first);
        await tester.pumpAndSettle();
        repository.holdNextSave();
        // A failing expectation below must not leave the held save pending.
        addTearDown(repository.releaseSave);
        expect(repository.load().calendarDdayOnly, isFalse);
        await tester.tap(
          find.descendant(
            of: find.byType(SwitchListTile).first,
            matching: find.byType(Switch),
          ),
        );
        await tester.pump();
        await dismissSheet(tester); // the save has not completed yet
        expect(filterOutcomes(records), ['succeeded']);
        final heldSave = repository.heldSave;
        expect(heldSave, isNotNull);
        var saveFinished = false;
        unawaited(heldSave!.then((_) => saveFinished = true));
        await tester.pump();
        expect(saveFinished, isFalse);
        expect(repository.load().calendarDdayOnly, isFalse);
        repository.releaseSave();
        await tester.pumpAndSettle();
        expect(saveFinished, isTrue);
        expect(repository.load().calendarDdayOnly, isTrue);
        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('closing the sheet without a change is canceled', (
      tester,
    ) async {
      final (records, _) = await pumpFilter(tester);
      await tester.tap(find.byIcon(Icons.tune_rounded).first);
      await tester.pumpAndSettle();
      await dismissSheet(tester);
      expect(filterOutcomes(records), ['canceled']);
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('category chip selection scrim stays on the color dot (#724)', (
      tester,
    ) async {
      await pumpFilter(tester);
      await tester.tap(find.byIcon(Icons.tune_rounded).first);
      await tester.pumpAndSettle();
      final chips = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(FilterChip),
      );
      expect(chips, findsWidgets);
      // After the dot itself, RawChip's selection scrim must cover only the
      // 5px dot, not the whole avatar box, or chips flip to a gray disc when
      // the group repaints.
      const scrim = Color(0x60191919);
      for (final element in chips.evaluate()) {
        expect(
          element.renderObject,
          paints
            ..circle(radius: 5)
            ..circle(radius: 5, color: scrim),
        );
      }
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets(
    'settings keeps desktop Google auth active until the user cancels it',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final authService = _FakeGoogleDriveAuthService(
        account: null,
        signInCompleter: Completer<GoogleDriveAccount?>(),
        canCancelOnResume: true,
      );
      final notificationService = _FakeNotification();
      final eventRepository = _FakeEventRepository();
      final driveSyncService = _FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(_FakeSync()),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('설정'));
      await tester.pumpAndSettle();
      await _openAccountSettings(tester);
      await tester.drag(find.byType(ListView), const Offset(0, -2200));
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
    final authService = _FakeGoogleDriveAuthService();
    final notificationService = _FakeNotification();
    final eventRepository = _FakeEventRepository();
    final driveSyncService = _FakeGoogleDriveSyncService(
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
          syncServiceProvider.overrideWithValue(_FakeSync()),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('설정'));
    await tester.pumpAndSettle();
    await _openAccountSettings(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -2200));
    await tester.pumpAndSettle();

    await tester.tap(find.text('로그아웃'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '로그아웃'));
    // This welcome screen never settles, so pump a fixed time instead.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(authService.signOutCalls, 1);
    expect(driveSyncService.syncNowCalls, 0);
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

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      '$platform quick view shows two categorized Todo cards per row',
      (tester) async {
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(preferences: preferences);
        const work = EventCategory(
          id: 'work',
          label: '업무',
          colorValue: 0xff7c3aed,
        );
        await settingsRepository.save(
          settingsRepository.load().copyWith(
            categories: const [EventCategory.basic, work],
            calendarEventTitleAlignment: CalendarEventTitleAlignment.center,
          ),
        );
        final now = DateTime.now();
        CalendarEvent event(String id, String title, EventCategory category) {
          final start = DateTime(now.year, now.month, 12, 9);
          return CalendarEvent(
            id: id,
            title: title,
            startAt: start,
            endAt: start.add(const Duration(hours: 1)),
            allDay: false,
            category: category,
            colorValue: category.colorValue,
            createdAt: start,
            updatedAt: start,
          );
        }

        final eventRepository = _StreamingEventRepository([
          event('basic-todo', '개인 일정', EventCategory.basic),
          event('work-todo', '업무 일정', work).copyWith(completed: true),
        ]);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settingsRepository),
              notificationServiceProvider.overrideWithValue(
                _FakeNotification(),
              ),
              syncServiceProvider.overrideWithValue(_FakeSync()),
              eventRepositoryProvider.overrideWithValue(eventRepository),
              googleDriveAuthServiceProvider.overrideWithValue(
                _FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('빠른 보기'));
        await tester.pumpAndSettle();

        final basicCard = find.byKey(
          const ValueKey('quick-todo-category-basic'),
        );
        final workCard = find.byKey(const ValueKey('quick-todo-category-work'));
        expect(basicCard, findsOneWidget);
        expect(workCard, findsOneWidget);
        expect(tester.getTopLeft(basicCard).dy, tester.getTopLeft(workCard).dy);
        expect(find.byType(Checkbox), findsNWidgets(2));
        expect(
          tester.widget<Text>(find.text('업무 일정')).style?.decorationStyle,
          TextDecorationStyle.solid,
        );
        expect(
          tester.widget<Text>(find.text('업무 일정')).style?.decorationThickness,
          lessThan(2),
        );
        final completedTitle = tester.widget<Text>(find.text('업무 일정')).style!;
        final completedSurface = CalendarEventSurface.of(
          tester.element(find.text('업무 일정')),
        );
        expect(
          calendarEventContrast(completedTitle.color!, completedSurface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          calendarEventContrast(
            completedTitle.decorationColor!,
            completedSurface,
          ),
          greaterThanOrEqualTo(3),
        );
        expect(
          calendarEventContrast(
            completedTitle.decorationColor!,
            completedTitle.color!,
          ),
          greaterThanOrEqualTo(3),
        );
        expect(
          tester.widget<Text>(find.text('업무 일정')).textAlign,
          TextAlign.start,
        );

        await tester.tap(
          find.byKey(const ValueKey('quick-todo-open-work-todo')),
        );
        await tester.pumpAndSettle();
        expect(find.text('더 볼 내용이 없어요.'), findsOneWidget);

        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('quick view keeps category order for screen readers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final settingsRepository = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    const work = EventCategory(id: 'work', label: '업무', colorValue: 0xff7c3aed);
    const study = EventCategory(
      id: 'study',
      label: '공부',
      colorValue: 0xff0f766e,
    );
    await settingsRepository.save(
      settingsRepository.load().copyWith(
        categories: const [EventCategory.basic, work, study],
      ),
    );
    final now = DateTime.now();
    CalendarEvent event(String id, EventCategory category, int day) {
      final start = DateTime(now.year, now.month, day, 9);
      return CalendarEvent(
        id: id,
        title: id,
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        allDay: false,
        category: category,
        colorValue: category.colorValue,
        createdAt: start,
        updatedAt: start,
      );
    }

    // The tall middle category pushes the third card under the first, so the
    // columns hold categories [0, 2] and [1].
    final repository = _StreamingEventRepository([
      event('basic-1', EventCategory.basic, 5),
      for (var i = 0; i < 6; i++) event('work-$i', work, 6 + i),
      event('study-1', study, 20),
    ]);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(repository),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('빠른 보기'));
    await tester.pumpAndSettle();

    Finder card(String id) => find.byKey(ValueKey('quick-todo-category-$id'));
    final basic = tester.getTopLeft(card('basic'));
    final middle = tester.getTopLeft(card('work'));
    final third = tester.getTopLeft(card('study'));
    expect(third.dx, basic.dx, reason: 'third card sits under the first');
    expect(middle.dx, greaterThan(basic.dx));

    double sortKeyOf(String id) {
      final semantics = find.ancestor(
        of: card(id),
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.sortKey != null,
        ),
      );
      final key = tester.widget<Semantics>(semantics.first).properties.sortKey;
      return (key! as OrdinalSortKey).order;
    }

    expect(sortKeyOf('basic'), lessThan(sortKeyOf('work')));
    expect(sortKeyOf('work'), lessThan(sortKeyOf('study')));
    handle.dispose();
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'calendar filter save preserves a concurrent unrelated setting change',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': CalendarViewMode.month.name,
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = _ConcurrentCalendarSettingsRepository(
        preferences: preferences,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(_FakeNotification()),
            syncServiceProvider.overrideWithValue(_FakeSync()),
            eventRepositoryProvider.overrideWithValue(_FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              _FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );

      settingsRepository.injectThemeChangeBeforeNextSave();
      await tester.tap(find.byIcon(Icons.tune_rounded).first);
      await tester.pumpAndSettle();
      final ddaySwitch = find.descendant(
        of: find.byType(SwitchListTile).first,
        matching: find.byType(Switch),
      );
      expect(ddaySwitch, findsOneWidget);
      await tester.tap(ddaySwitch);
      await tester.pumpAndSettle();

      expect(settingsRepository.capturedChangedFrom, isNotNull);
      expect(settingsRepository.capturedChangedFrom!.calendarDdayOnly, isFalse);
      expect(settingsRepository.load().calendarDdayOnly, isTrue);
      expect(settingsRepository.load().themeMode, AppThemeMode.dark);
      expect(container.read(appSettingsProvider).themeMode, AppThemeMode.dark);

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('week list event times follow the 12/24-hour setting', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'week',
    });
    final preferences = await SharedPreferences.getInstance();
    final now = DateTime(2026, 5, 1);
    CalendarEvent timed(String title, DateTime startAt) => CalendarEvent(
      id: title,
      title: title,
      startAt: startAt,
      endAt: startAt.add(const Duration(minutes: 30)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: now,
      updatedAt: now,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(preferences: preferences),
          ),
          notificationServiceProvider.overrideWithValue(_FakeNotification()),
          syncServiceProvider.overrideWithValue(_FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            _StreamingEventRepository([
              timed('자정 일정', DateTime(2026, 5, 4)),
              timed('정오 일정', DateTime(2026, 5, 5, 12)),
              timed('오후 일정', DateTime(2026, 5, 6, 15, 5)),
            ]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            _FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    container.read(calendarViewModeProvider.notifier).state =
        CalendarViewMode.week;
    container.read(selectedDateProvider.notifier).state = DateTime(2026, 5, 4);

    for (final (use24HourTime, expected) in [
      (true, ['00:00', '12:00', '15:05']),
      (false, ['오전 12:00', '오후 12:00', '오후 3:05']),
    ]) {
      container.read(appSettingsProvider.notifier).state = container
          .read(appSettingsProvider)
          .copyWith(
            weekDayLayoutMode: WeekDayLayoutMode.list,
            use24HourTime: use24HourTime,
          );
      await tester.pumpAndSettle();
      final week = find.byKey(const ValueKey('week-pointer-navigation'));
      for (final (index, title) in ['자정 일정', '정오 일정', '오후 일정'].indexed) {
        expect(
          find.descendant(
            of: week,
            matching: find.text('$title  ${expected[index]}'),
          ),
          findsOneWidget,
          reason: 'use24HourTime=$use24HourTime',
        );
      }
    }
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
  final authService = _FakeGoogleDriveAuthService(account: null);
  final notificationService = _FakeNotification();
  final eventRepository = _FakeEventRepository();
  final driveSyncService = _FakeGoogleDriveSyncService(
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
        syncServiceProvider.overrideWithValue(_FakeSync()),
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
    tester.element(find.byType(SettingsPage)),
  );
  return (container, settingsRepository);
}

Future<void> _openAccountSettings(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('account-settings-navigation')));
  await tester.pumpAndSettle();
  expect(find.text('계정 설정'), findsOneWidget);
}

class _FakeGoogleDriveAuthService extends GoogleDriveAuthService {
  _FakeGoogleDriveAuthService({
    this.account = const GoogleDriveAccount(email: 'tester@example.com'),
    this.restoredAccount,
    this.signInAccount,
    this.signInCompleter,
    this.signInResponse,
    this.canCancelOnResume = false,
    this.restoreFailuresRemaining = 0,
    this.authorizationAvailable = true,
  });

  GoogleDriveAccount? account;
  final GoogleDriveAccount? restoredAccount;
  final GoogleDriveAccount? signInAccount;
  final Completer<GoogleDriveAccount?>? signInCompleter;
  final Future<GoogleDriveAccount?> Function()? signInResponse;
  final bool canCancelOnResume;
  int restoreFailuresRemaining;
  final bool authorizationAvailable;
  var cancelPendingSignInCalls = 0;
  var authorizationHeadersCalls = 0;
  var restorePreviousSignInCalls = 0;
  var signInCalls = 0;
  var signOutCalls = 0;

  @override
  GoogleDriveAccount? get currentAccount => account;

  @override
  bool get canCancelPendingSignInOnResume => canCancelOnResume;

  @override
  Future<void> initialize() async {}

  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async {
    restorePreviousSignInCalls += 1;
    if (restoreFailuresRemaining > 0) {
      restoreFailuresRemaining -= 1;
      throw const GoogleDriveAuthException('temporary restore failure');
    }
    account ??= restoredAccount;
    return account;
  }

  @override
  Future<GoogleDriveAccount?> signIn({
    bool forceAccountSelection = false,
  }) async {
    signInCalls += 1;
    if (signInResponse != null) return signInResponse!();
    if (signInCompleter != null) {
      return signInCompleter!.future;
    }
    account ??= signInAccount;
    return account;
  }

  @override
  void cancelPendingSignIn() {
    cancelPendingSignInCalls += 1;
  }

  @override
  Future<void> signOut() async {
    signOutCalls += 1;
  }

  @override
  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) async {
    authorizationHeadersCalls += 1;
    if (account == null || !authorizationAvailable) {
      return null;
    }
    return const {'Authorization': 'Bearer test-token'};
  }
}

class _TimedOutRestoreAuthService extends _FakeGoogleDriveAuthService {
  _TimedOutRestoreAuthService() : super(account: null);

  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async {
    restorePreviousSignInCalls += 1;
    throw TimeoutException('offline');
  }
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

class _ConcurrentCalendarSettingsRepository extends SettingsRepository {
  _ConcurrentCalendarSettingsRepository({required super.preferences});

  var _injectThemeChange = false;
  AppSettings? capturedChangedFrom;

  void injectThemeChangeBeforeNextSave() {
    capturedChangedFrom = null;
    _injectThemeChange = true;
  }

  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) async {
    if (_injectThemeChange) {
      _injectThemeChange = false;
      capturedChangedFrom = changedFrom;
      final concurrentBase = load();
      await super.save(
        concurrentBase.copyWith(themeMode: AppThemeMode.dark),
        markSyncPending: false,
        changedFrom: concurrentBase,
      );
    }
    await super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }
}

class _FakeGoogleDriveSyncService extends GoogleDriveSyncService {
  _FakeGoogleDriveSyncService({
    required super.authService,
    required super.eventRepository,
    required super.notificationService,
    required super.settingsRepository,
    this.onSyncPending,
  });

  final Future<void> Function()? onSyncPending;
  var settingsBackupCalls = 0;
  var deleteCloudBackupCalls = 0;
  var failDeleteCloudBackup = false;
  var startListeningOnlyCalls = 0;
  var syncNowCalls = 0;
  var syncOnResumeCalls = 0;
  var syncPendingChangesNowCalls = 0;
  var restoreNowCalls = 0;
  final backupPrompts = <bool>[];
  final restorePrompts = <bool>[];
  final restoreAfterBackupRequests = <bool>[];

  @override
  Future<void> queueSettingsBackup() async {
    settingsBackupCalls++;
  }

  @override
  Future<void> startListeningOnly({bool flushPendingChanges = true}) async {
    startListeningOnlyCalls += 1;
  }

  @override
  Future<void> syncNow({bool promptIfNecessary = false}) async {
    syncNowCalls += 1;
  }

  @override
  Future<void> syncOnResume({bool promptIfNecessary = false}) async {
    syncOnResumeCalls += 1;
  }

  @override
  Future<void> syncPendingChangesNow({
    bool promptIfNecessary = false,
    bool restoreAfterBackup = false,
  }) async {
    syncPendingChangesNowCalls += 1;
    backupPrompts.add(promptIfNecessary);
    restoreAfterBackupRequests.add(restoreAfterBackup);
    await onSyncPending?.call();
  }

  @override
  Future<void> restoreNow({bool promptIfNecessary = false}) async {
    restoreNowCalls += 1;
    restorePrompts.add(promptIfNecessary);
  }

  @override
  Future<void> deleteCloudBackup({
    bool promptIfNecessary = false,
    Future<void> Function()? beforeDelete,
  }) async {
    deleteCloudBackupCalls += 1;
    if (failDeleteCloudBackup) {
      throw const GoogleDriveSyncException('Google Drive에 연결하지 못했습니다.');
    }
  }
}

class _RecordingAlarmService extends UnsupportedAlarmService {
  var cancelAllCalls = 0;

  @override
  Future<void> cancelAllEventAlarms() async => cancelAllCalls += 1;
}

class _FakeNotification implements NotificationService {
  _FakeNotification({
    this.failCancelEventReminder = false,
    this.failCancelMorningBriefing = false,
    this.failScheduleEventReminder = false,
    this.initializeCompleter,
  });

  final bool failScheduleEventReminder;

  final bool failCancelEventReminder;
  final bool failCancelMorningBriefing;
  final Completer<void>? initializeCompleter;
  var cancelMorningBriefingCalls = 0;
  var initializeCalls = 0;
  final scheduledEventIds = <String>[];
  final scheduledImmediateFlags = <bool>[];

  @override
  Future<void> cancelMorningBriefing() async {
    cancelMorningBriefingCalls += 1;
    if (failCancelMorningBriefing) {
      throw Exception('cancel morning briefing failed');
    }
  }

  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {
    if (failCancelEventReminder) {
      throw Exception('cancel event reminder failed');
    }
  }

  @override
  Future<void> initialize() async {
    initializeCalls += 1;
    await initializeCompleter?.future;
  }

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {
    if (failScheduleEventReminder) {
      throw Exception('schedule event reminder failed');
    }
    scheduledEventIds.add(event.id);
    scheduledImmediateFlags.add(allowImmediate);
  }

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}

  @override
  Future<int> pendingNotificationCount() async => scheduledEventIds.length;

  @override
  Future<String> permissionSummary() async => '테스트 권한 · 예약 0개';
}

class _FailingCancelAlarms extends _RecordingAlarms {
  @override
  Future<void> cancelAllEventAlarms() async => throw StateError('cut off');
}

class _RecordingAlarms extends UnsupportedAlarmService {
  final scheduled = <String>[];

  @override
  Future<void> scheduleEventAlarm(CalendarEvent event) async =>
      scheduled.add(event.id);
}

class _FindableEventRepository extends _FakeEventRepository {
  _FindableEventRepository(List<CalendarEvent> events) : super(events: events);

  @override
  Future<CalendarEvent?> findById(String id) async =>
      _events.where((event) => event.id == id).firstOrNull;
}

class _GatedSettingsRepository extends SettingsRepository {
  _GatedSettingsRepository(SharedPreferences preferences, this.firstSaveGate)
    : super(preferences: preferences);

  final Completer<void> firstSaveGate;
  var _saves = 0;

  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) async {
    if (_saves++ == 0) await firstSaveGate.future;
    return super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }
}

class _FakeSync implements SyncService {
  _FakeSync({this.startupCompletion, List<Object>? startErrors})
    : startErrors = startErrors ?? [];
  final Future<void>? startupCompletion;
  // Thrown by successive start calls before they succeed.
  final List<Object> startErrors;
  @override
  Future<void> queueSettingsBackup() async {}

  var startCalls = 0;

  @override
  Future<void> queueEventDelete(String eventId) async {}

  @override
  Future<void> queueEventUpsert(CalendarEvent event) async {}

  @override
  Future<void> start() async {
    startCalls += 1;
    await startupCompletion;
    if (startErrors.isNotEmpty) throw startErrors.removeAt(0);
  }
}

class _FakeProductAnalytics implements ProductAnalytics {
  _FakeProductAnalytics({bool consentPromptCompleted = true}) {
    _consentPromptCompleted.value = consentPromptCompleted;
  }

  final ValueNotifier<bool> _enabled = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _consentPromptCompleted = ValueNotifier<bool>(true);
  final records = <AnalyticsRecord>[];
  var deleteCalls = 0;
  var completeConsentPromptCalls = 0;

  @override
  bool get consentPromptCompleted => _consentPromptCompleted.value;

  @override
  ValueListenable<bool> get consentPromptCompletedListenable =>
      _consentPromptCompleted;

  @override
  bool get enabled => _enabled.value;

  @override
  ValueListenable<bool> get enabledListenable => _enabled;

  @override
  int get pendingEventCount => records.length;

  @override
  Future<void> completeConsentPrompt({required bool enabled}) async {
    completeConsentPromptCalls += 1;
    await setEnabled(enabled);
    _consentPromptCompleted.value = true;
  }

  @override
  Future<void> deletePendingData() async {
    deleteCalls += 1;
    records.clear();
  }

  @override
  void dispose() {
    _enabled.dispose();
    _consentPromptCompleted.dispose();
  }

  @override
  Future<void> flush() async {}

  @override
  Future<void> initialize() async {}

  @override
  Future<void> record(AnalyticsRecord record) async {
    if (enabled) records.add(record);
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    _enabled.value = enabled;
    if (!enabled) await deletePendingData();
  }
}

class _DelayedStartupEventRepository extends _FakeEventRepository {
  final ready = Completer<void>();

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime start,
    DateTime end,
  ) async* {
    await ready.future;
    yield* super.watchEventsInRange(start, end);
  }
}

class _FakeEventRepository implements EventRepository, CategoryEventStore {
  _FakeEventRepository({
    List<CalendarEvent> events = const [],
    this.searchable = false,
  }) : _events = events;

  /// When true, `search` returns the events whose title contains the query.
  final bool searchable;

  final List<CalendarEvent> _events;
  var clearAllCalls = 0;
  var failCategoryUpdate = false;
  var searchFailures = 0;
  var searchCalls = 0;

  @override
  Future<List<CalendarEvent>> eventsInCategory(
    EventCategory category, {
    bool matchLegacyLabel = true,
  }) async => _events
      .where((e) => e.deletedAt == null && e.category.id == category.id)
      .toList();

  @override
  Future<List<CalendarEvent>> deleteEventsInCategory(
    EventCategory category, {
    required Set<String> ids,
    required bool Function(CalendarEvent event) deletable,
    required DateTime deletedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    final deleted = [
      for (final event in await eventsInCategory(category))
        if (ids.contains(event.id) && deletable(event))
          event.copyWith(deletedAt: deletedAt, syncStatus: 'pending_delete'),
    ];
    beforeWrite?.call();
    await saveAllAtomically(deleted);
    return deleted;
  }

  @override
  Future<void> delete(String eventId, {void Function()? beforeWrite}) async {}

  @override
  Future<void> save(CalendarEvent event) async {}

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {}

  @override
  Future<List<CalendarEvent>> search(String query) async {
    searchCalls += 1;
    if (searchFailures > 0) {
      searchFailures -= 1;
      throw StateError('lookup failed');
    }
    return searchable
        ? _events.where((event) => event.title.contains(query)).toList()
        : const [];
  }

  @override
  Future<CalendarEvent?> findById(String id) async => null;

  @override
  Future<List<CalendarEvent>> pendingSyncEvents() async => const [];

  @override
  Future<List<CalendarEvent>> allEventsForSync() async => _events;

  @override
  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    if (failCategoryUpdate) throw StateError('event rows were not updated');
    final affected = <CalendarEvent>[];
    for (var index = 0; index < _events.length; index++) {
      final event = _events[index];
      if (event.deletedAt != null || event.category.id != previous.id) {
        continue;
      }
      final next = event.copyWith(
        category: updated,
        colorValue: updated.colorValue,
        updatedAt: updatedAt,
        syncStatus: 'pending',
        holiday: updated.id == EventCategory.holiday.id,
      );
      _events[index] = next;
      affected.add(next);
    }
    return affected;
  }

  @override
  Future<List<CalendarEvent>> eventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) async {
    return _events
        .where(
          (event) =>
              event.deletedAt == null &&
              event.startAt.isBefore(rangeEnd) &&
              event.endAt.isAfter(rangeStart),
        )
        .toList();
  }

  @override
  Future<void> markSynced(String eventId) async {}

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async => const [];

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    return Stream.value(const []);
  }

  @override
  Future<void> hardDelete(String eventId) async {}

  @override
  Future<void> clearAll() async {
    clearAllCalls += 1;
  }
}

/// Applies tombstones written in one batch, as the database does.
class _CategoryDeletionRepository extends _FakeEventRepository {
  _CategoryDeletionRepository(List<CalendarEvent> events)
    : super(events: [...events]);

  List<CalendarEvent> get stored => _events;

  /// Holds the category move until completed, as a slow write would.
  Completer<void>? moveGate;

  @override
  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    await moveGate?.future;
    return super.updateCategoryReferences(
      previous: previous,
      updated: updated,
      updatedAt: updatedAt,
      beforeWrite: beforeWrite,
      matchLegacyLabel: matchLegacyLabel,
    );
  }

  @override
  Future<CalendarEvent?> findById(String id) async =>
      _events.where((event) => event.id == id).firstOrNull;

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {
    for (final event in events) {
      final index = _events.indexWhere((stored) => stored.id == event.id);
      if (index >= 0) _events[index] = event;
    }
  }
}

class _StreamingEventRepository extends _FakeEventRepository {
  _StreamingEventRepository(List<CalendarEvent> events) : super(events: events);

  @override
  Future<CalendarEvent?> findById(String id) async {
    for (final event in _events) {
      if (event.id == id) return event;
    }
    return null;
  }

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    return Stream.value(
      _events
          .where(
            (event) =>
                event.deletedAt == null &&
                event.startAt.isBefore(rangeEnd) &&
                event.endAt.isAfter(rangeStart),
          )
          .toList(),
    );
  }
}

class _CompletionEventRepository extends _StreamingEventRepository {
  _CompletionEventRepository(super.events);
  final _changes = StreamController<void>.broadcast();
  bool failNextSave = false;
  Future<void> close() => _changes.close();

  @override
  Future<void> save(CalendarEvent event) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('save failed');
    }
    final index = _events.indexWhere((e) => e.id == event.id);
    if (index < 0) {
      _events.add(event);
    } else {
      _events[index] = event;
    }
    _changes.add(null);
  }

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {
    for (final event in events) {
      await save(event);
    }
  }

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> incoming, {
    required RestoredEventResolver resolve,
  }) async {
    final next = {for (final event in _events) event.id: event};
    final mutations = <EventRestoreMutation>[];
    for (final event in incoming) {
      final previous = next[event.id];
      final current = resolve(previous, event);
      next[current.id] = current;
      mutations.add(EventRestoreMutation(previous: previous, current: current));
    }
    if (failNextSave) {
      failNextSave = false;
      throw StateError('save failed');
    }
    _events
      ..clear()
      ..addAll(next.values);
    _changes.add(null);
    return mutations;
  }

  @override
  Future<List<CalendarEvent>> search(String query) async =>
      _events.where((e) => e.title.contains(query)).toList();

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime start,
    DateTime end,
  ) async* {
    List<CalendarEvent> snapshot() => _events
        .where(
          (e) =>
              e.deletedAt == null &&
              e.startAt.isBefore(end) &&
              e.endAt.isAfter(start),
        )
        .toList();
    yield snapshot();
    await for (final _ in _changes.stream) {
      yield snapshot();
    }
  }
}

CalendarEvent _multiDayEvent(String id, DateTime start, int days) =>
    CalendarEvent(
      id: id,
      title: id,
      startAt: start,
      endAt: DateTime(start.year, start.month, start.day + days),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 9, 1),
      updatedAt: DateTime(2026, 9, 1),
    );

class _RecordingStreamingEventRepository extends _StreamingEventRepository {
  _RecordingStreamingEventRepository(super.events);

  final savedEvents = <CalendarEvent>[];

  @override
  Future<void> save(CalendarEvent event) async {
    savedEvents.add(event);
  }

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async {
    final mutations = <EventRestoreMutation>[];
    for (final incoming in remoteEvents) {
      final previous = _events
          .where((event) => event.id == incoming.id)
          .firstOrNull;
      final current = resolve(previous, incoming);
      if (identical(previous, current)) continue;
      await save(current);
      mutations.add(EventRestoreMutation(previous: previous, current: current));
    }
    return mutations;
  }
}

/// Holds the drop's event save open without the app's follow-up effects.
class _GatedSaveCommands extends EventCommandService {
  _GatedSaveCommands(EventRepository repository, SettingsRepository settings)
    : super(
        repository: repository,
        settingsRepository: settings,
        notificationService: _FakeNotification(),
        syncService: _FakeSync(),
      );

  final gate = Completer<void>();
  final saved = <CalendarEvent>[];

  @override
  Future<void> save(
    CalendarEvent event, {
    bool preserveCategory = false,
    EventDraft? editDraft,
    CalendarEvent Function(CalendarEvent latest)? change,
  }) async {
    saved.add(event);
    await gate.future;
  }
}

class _PendingSaveStreamingEventRepository
    extends _RecordingStreamingEventRepository {
  _PendingSaveStreamingEventRepository(super.events);

  final _saveCompleter = Completer<void>();

  @override
  Future<void> save(CalendarEvent event) async {
    savedEvents.add(event);
    await _saveCompleter.future;
  }

  void completeSave() {
    if (!_saveCompleter.isCompleted) {
      _saveCompleter.complete();
    }
  }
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

class _MemorySecureStorage extends FlutterSecureStorage {
  _MemorySecureStorage();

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

/// Android secure storage whose Keystore key is gone (#968): every call fails
/// with the plugin's key-lost code until deleteAll clears the store.
class _KeyLostSecureStorage extends _MemorySecureStorage {
  _KeyLostSecureStorage() {
    _values['appLockPinHash'] = 'sealed';
    _values['geminiApiKey'] = 'sealed';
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
    _values.clear();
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

class _FailingPinStorage extends _MemorySecureStorage {
  _FailingPinStorage();
  bool failRead = false;
  bool failWrite = false;
  Completer<String?>? pendingRead;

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
    if (failWrite && key == 'appLockPinLength') {
      throw StateError('storage write failed');
    }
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
  }) async {
    if (key == 'appLockPinHash') {
      if (failRead) throw StateError('storage read failed');
      if (pendingRead != null) return pendingRead!.future;
    }
    return _values[key];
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
  }) async {
    _values.remove(key);
  }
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

class _RecordingAnalytics extends NoopProductAnalytics {
  _RecordingAnalytics(this.records);
  final List<AnalyticsRecord> records;
  @override
  Future<void> record(AnalyticsRecord record) async => records.add(record);
}

/// A repository whose next save waits until [releaseSave] is called.
class _GatedSaveSettingsRepository extends SettingsRepository {
  _GatedSaveSettingsRepository({required super.preferences});

  // Kept until released so [releaseSave] can still reach a save already
  // waiting on it (#403).
  Completer<void>? _gate;
  bool _armed = false;

  /// The held save, set once it starts; completes after it is persisted.
  Future<void>? heldSave;

  void holdNextSave() {
    _gate = Completer<void>();
    _armed = true;
    heldSave = null;
  }

  void releaseSave() {
    final gate = _gate;
    _gate = null;
    _armed = false;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) {
    final gate = _gate;
    if (!_armed || gate == null) {
      return super.save(
        settings,
        markSyncPending: markSyncPending,
        changedFrom: changedFrom,
      );
    }
    _armed = false;
    return heldSave = gate.future.then(
      (_) => super.save(
        settings,
        markSyncPending: markSyncPending,
        changedFrom: changedFrom,
      ),
    );
  }
}

class _NoAppFolder extends PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() => throw MissingPluginException();
}

class _ToolbarLms extends LmsController {
  _ToolbarLms({
    required super.settings,
    required super.repository,
    required super.commands,
    required this.isConnected,
    required this.isNeedsLogin,
    required this.onRefresh,
    this.refreshWait,
    this.savedLogin,
  });
  final String? savedLogin;
  final bool Function() isConnected;
  final bool Function() isNeedsLogin;
  final void Function(bool force) onRefresh;
  final Completer<void>? refreshWait;
  @override
  bool get supported => true;
  @override
  bool get connected => isConnected();
  @override
  bool get needsLogin =>
      needsLoginOverride ?? (!loginRecovered && isNeedsLogin());
  @override
  String? get localLoginUsername => savedLogin;

  /// The login state of an account switched to during a test.
  bool? needsLoginOverride;

  /// The automatic recovery signed in again.
  var loginRecovered = false;
  @override
  Future<void> retryAutomaticLogin() async {
    onRefresh(true);
    retries += 1;
  }

  var retries = 0;
  @override
  Future<void> refresh({bool force = false}) async {
    onRefresh(force);
    await refreshWait?.future;
  }

  /// An automatic recovery the app started by itself, not the user.
  var automaticRefreshing = false;
  @override
  bool get refreshing => automaticRefreshing;

  void setAutomaticRefreshing(bool value) {
    automaticRefreshing = value;
    notifyListeners();
  }
}

Future<ProviderContainer> _pumpDaySheetSwipeApp(
  WidgetTester tester,
  DateTime lastDay,
  DateTime nextDay,
) async {
  SharedPreferences.setMockInitialValues({
    'onboardingCompleted': true,
    'defaultCalendarView': 'month',
  });
  final preferences = await SharedPreferences.getInstance();
  final settingsRepository = SettingsRepository(preferences: preferences);
  final now = DateTime.now();
  CalendarEvent event(String id, String title, DateTime day) => CalendarEvent(
    id: id,
    title: title,
    startAt: DateTime(day.year, day.month, day.day, 9),
    endAt: DateTime(day.year, day.month, day.day, 10),
    allDay: false,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: now,
    updatedAt: now,
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        universityRegionsFromAsset(),
        settingsRepositoryProvider.overrideWithValue(settingsRepository),
        notificationServiceProvider.overrideWithValue(_FakeNotification()),
        syncServiceProvider.overrideWithValue(_FakeSync()),
        eventRepositoryProvider.overrideWithValue(
          _StreamingEventRepository([
            event('month-end', '월말 일정', lastDay),
            event('month-start', '월초 일정', nextDay),
          ]),
        ),
        googleDriveAuthServiceProvider.overrideWithValue(
          _FakeGoogleDriveAuthService(),
        ),
      ],
      child: const DailyApp(),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(DailyApp)));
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
