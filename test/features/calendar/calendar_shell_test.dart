import 'package:daily/app/daily_app.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/features/calendar/presentation/calendar_page_navigation.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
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
