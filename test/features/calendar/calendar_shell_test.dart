import 'package:daily/app/daily_app.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/features/calendar/presentation/calendar_page_navigation.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/presentation/university_course_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';
import '../../support/page_button.dart';

/// The calendar shell: navigation, adaptive layouts and pointer paging.
void main() {
  setUpDailyApp();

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
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              FakeGoogleDriveAuthService(),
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
      expect(_chosenView(tester), '월간');
      await tester.tap(find.byTooltip('주간'));
      await tester.pumpAndSettle();
      expect(_chosenView(tester), '주간');
      await tester.tap(find.byTooltip('검색'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('design-search-page')), findsOneWidget);
      expect(tester.takeException(), isNull);

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
              notificationServiceProvider.overrideWithValue(FakeNotification()),
              syncServiceProvider.overrideWithValue(FakeSync()),
              visibleMonthProvider.overrideWith((ref) => DateTime(2026, 9)),
              selectedDateProvider.overrideWith((ref) => DateTime(2026, 9, 17)),
              eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                FakeGoogleDriveAuthService(),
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
              _expectNavigation(wide: size.width >= dailyCalendarWideMinWidth);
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
        _expectNavigation(wide: true);
        await tester.tap(pageButton('빠른 보기'));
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
        _expectNavigation(wide: false);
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
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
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
    _expectNavigation(wide: true);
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
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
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
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    final bar = find.byKey(const ValueKey('calendar-bottom-bar'));
    final toolbar = find.byKey(const ValueKey('ios-calendar-toolbar'));
    final barRect = tester.getRect(bar);
    // The bar and the add button beside it share the width of the phone.
    final add = tester.getRect(
      find.byKey(const ValueKey('calendar-add-event')),
    );
    expect(barRect.left, closeTo(393 - add.right, 0.1));
    expect(add.left, greaterThan(barRect.right));
    expect(add.center.dy, closeTo(barRect.center.dy, 0.1));
    expect(_chosenBarItem(tester), '캘린더');
    expect(_chosenView(tester), '주간');
    // The views and the quick view share a row above the calendar.
    expect(find.byKey(const ValueKey('calendar-view-button')), findsNothing);
    for (final label in ['월간', '주간', '일간', '빠른 보기']) {
      final item = tester.getRect(find.byTooltip(label));
      expect(item.top, greaterThanOrEqualTo(tester.getRect(toolbar).bottom));
      expect(item.width, greaterThanOrEqualTo(44), reason: label);
      expect(item.height, greaterThanOrEqualTo(36), reason: label);
    }
    for (final label in ['캘린더', '시간표', '잊모기']) {
      final item = tester.getRect(find.byTooltip(label));
      expect(barRect.contains(item.topLeft), isTrue, reason: label);
      expect(barRect.contains(item.bottomRight), isTrue, reason: label);
      expect(item.width, greaterThanOrEqualTo(44), reason: label);
      expect(item.height, greaterThanOrEqualTo(44), reason: label);
    }
    expect(tester.takeException(), isNull);
    expect(find.byType(PageView), findsOneWidget);
    expect(find.byKey(const ValueKey('calendar-week-strip')), findsOneWidget);
    expect(find.byIcon(Icons.graphic_eq_rounded), findsNothing);
    expect(find.byTooltip('Siri'), findsNothing);
    expect(find.widgetWithText(TextButton, '오늘'), findsOneWidget);

    final period = tester.getRect(
      find.byKey(const ValueKey('calendar-period-button')),
    );
    final header = tester.getRect(toolbar);
    expect(period.left, lessThanOrEqualTo(16));
    expect(period.right, lessThanOrEqualTo(header.right));
    expect(
      period.right,
      lessThan(tester.getRect(find.widgetWithText(TextButton, '오늘')).left),
    );
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('calendar-period-button')),
        matching: find.byType(FittedBox),
      ),
      findsOneWidget,
    );

    // Choosing the shown view again changes nothing.
    await tester.tap(find.byTooltip('주간'));
    await tester.pumpAndSettle();
    expect(_chosenView(tester), '주간');
    expect(tester.getRect(bar), barRect);

    final headerBeforeQuickView = tester.getRect(toolbar);
    // A finger that slides along the bar chooses the item under it.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byTooltip('잊모기')),
    );
    await gesture.moveTo(tester.getCenter(find.byTooltip('시간표')));
    await tester.pump();
    expect(_chosenBarItem(tester), '시간표');
    await gesture.moveTo(tester.getCenter(find.byTooltip('캘린더')));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_chosenBarItem(tester), '캘린더');
    await tester.tap(find.byTooltip('빠른 보기'));
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getRect(toolbar), headerBeforeQuickView);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('quick-view-pointer-navigation')),
      findsOneWidget,
    );
    expect(find.byType(BottomSheet), findsNothing);
    expect(_chosenView(tester), '빠른 보기');
    expect(tester.getRect(bar), barRect);

    await tester.tap(find.byTooltip('주간'));
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsOneWidget);
    expect(
      find.byKey(const ValueKey('quick-view-pointer-navigation')),
      findsNothing,
    );
    expect(_chosenView(tester), '주간');

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    final startDate = container.read(selectedDateProvider);
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(_chosenView(tester), '주간');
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
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('시간표 전용 수업', findRichText: true), findsNothing);
    await tester.tap(pageButton('시간표'));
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

    await tester.tap(find.byTooltip('캘린더'));
    await tester.pumpAndSettle();
    expect(find.textContaining('시간표 전용 수업', findRichText: true), findsNothing);
    expect(find.byKey(const ValueKey('calendar-view-button')), findsNothing);
    expect(pageButton('빠른 보기'), findsOneWidget);
    expect(find.byTooltip('주간'), findsOneWidget);
    expect(find.byTooltip('월간'), findsOneWidget);
    expect(find.byTooltip('일간'), findsOneWidget);
    expect(find.byTooltip('Siri'), findsNothing);
    expect(pageButton('시간표'), findsOneWidget);
    expect(pageButton('잊모기'), findsOneWidget);

    expect(_chosenView(tester), '주간');

    await tester.tap(pageButton('빠른 보기'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('quick-view-pointer-navigation')),
      findsOneWidget,
    );
    expect(_chosenView(tester), '빠른 보기');

    await tester.tap(find.byTooltip('월간'));
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsOneWidget);
    expect(_chosenView(tester), '월간');

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('iOS bottom bar fits English labels', (tester) async {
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
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    for (final label in ['Week', 'Month', 'Day']) {
      expect(find.byTooltip(label), findsOneWidget);
    }
    final bar = tester.getRect(
      find.byKey(const ValueKey('calendar-bottom-bar')),
    );
    expect(bar.left, greaterThanOrEqualTo(0));
    expect(bar.right, lessThanOrEqualTo(393));
    expect(find.byTooltip('Siri'), findsNothing);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('calendar-view-button')), findsNothing);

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
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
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
        .where(
          (transition) =>
              transition.child?.key is ValueKey<CalendarLineBarItem>,
        )
        .toList();
    expect(
      viewTransitions
          .singleWhere(
            (transition) =>
                transition.child?.key ==
                const ValueKey(CalendarLineBarItem.day),
          )
          .position
          .value
          .dx,
      greaterThan(0),
    );
    expect(
      viewTransitions
          .singleWhere(
            (transition) =>
                transition.child?.key ==
                const ValueKey(CalendarLineBarItem.week),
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

    await tester.tap(pageButton('빠른 보기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final quickAccessTransitions = tester
        .widgetList<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('calendar-content-switcher')),
            matching: find.byType(SlideTransition),
          ),
        )
        .where(
          (transition) =>
              transition.child?.key is ValueKey<CalendarLineBarItem>,
        )
        .toList();
    expect(
      quickAccessTransitions
          .singleWhere(
            (transition) =>
                transition.child?.key ==
                const ValueKey(CalendarLineBarItem.quickView),
          )
          .position
          .value
          .dy,
      greaterThan(0),
    );
    expect(
      quickAccessTransitions
          .singleWhere(
            (transition) =>
                transition.child?.key ==
                const ValueKey(CalendarLineBarItem.month),
          )
          .position
          .value
          .dy,
      lessThan(0),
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

    for (final mode in const [
      CalendarViewMode.week,
      CalendarViewMode.month,
      CalendarViewMode.day,
    ]) {
      container.read(calendarViewModeProvider.notifier).state = mode;
      await tester.pumpAndSettle();
      await tester.tap(pageButton('빠른 보기'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ValueKey('design-view-${mode.name}')));
      await tester.pumpAndSettle();

      expect(find.byType(PageView), findsOneWidget);
      expect(container.read(calendarViewModeProvider), mode);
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
              notificationServiceProvider.overrideWithValue(FakeNotification()),
              syncServiceProvider.overrideWithValue(FakeSync()),
              eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                FakeGoogleDriveAuthService(),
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
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              FakeGoogleDriveAuthService(),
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
}

/// The chosen view above the calendar of a phone.
String _chosenView(WidgetTester tester) => tester
    .widgetList<Semantics>(
      find.ancestor(
        of: find.byWidgetPredicate(
          (widget) => switch (widget.key) {
            ValueKey<String>(:final value) => value.startsWith('design-view-'),
            _ => false,
          },
        ),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && (widget.properties.selected ?? false),
        ),
      ),
    )
    .single
    .properties
    .label!;

/// The chosen item of the bar at the bottom of a phone.
String _chosenBarItem(WidgetTester tester) => tester
    .widgetList<Semantics>(
      find.descendant(
        of: find.byKey(const ValueKey('calendar-bottom-bar')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && (widget.properties.selected ?? false),
        ),
      ),
    )
    .single
    .properties
    .label!;

void _expectNavigation({required bool wide}) {
  expect(
    find.byKey(const ValueKey('calendar-side-bar')),
    wide ? findsOneWidget : findsNothing,
  );
  expect(
    find.byKey(const ValueKey('calendar-bottom-bar')),
    wide ? findsNothing : findsOneWidget,
  );
}
