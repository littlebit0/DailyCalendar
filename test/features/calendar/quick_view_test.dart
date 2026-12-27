import 'package:daily/app/daily_app.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/theme/daily_design.dart';
import 'package:daily/core/theme/event_completion_style.dart';
import 'package:daily/features/calendar/presentation/design_quick_view.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/presentation/design_event_row.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';
import '../../support/page_button.dart';

/// The quick view in the app.
void main() {
  setUpDailyApp();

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
    expect(find.widgetWithText(TextField, '제목, 메모, 장소 검색'), findsNothing);
    await tester.tap(find.byTooltip('검색').first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '제목, 메모, 장소 검색'), findsOneWidget);
    // Closing leaves quick view as it was.
    await tester.tap(find.text('닫기'));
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
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            FakeEventRepository(events: events, searchable: true),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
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
      final notificationService = FakeNotification();
      final eventRepository = FakeEventRepository();
      final googleAuthService = FakeGoogleDriveAuthService();
      final driveSyncService = FakeGoogleDriveSyncService(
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
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(googleAuthService),
            googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DesignQuickView), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick-view-month-pages')),
        findsOneWidget,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.byType(DesignQuickView), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick-view-month-pages')),
        findsOneWidget,
      );

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
            // A month ahead opens at its first day.
            startAt: DateTime(2101, 9, 15, 9),
            endAt: DateTime(2101, 9, 15, 10),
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
              notificationServiceProvider.overrideWithValue(FakeNotification()),
              syncServiceProvider.overrideWithValue(FakeSync()),
              eventRepositoryProvider.overrideWithValue(
                StreamingEventRepository(events),
              ),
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
        final region = find.byKey(
          const ValueKey('quick-view-pointer-navigation'),
        );
        // The wheel rests between two turns.
        var turned = Duration.zero;
        Future<void> wheel(Offset delta) => tester.sendEventToBinding(
          PointerScrollEvent(
            timeStamp: turned += const Duration(seconds: 1),
            kind: PointerDeviceKind.mouse,
            position: tester.getCenter(region),
            scrollDelta: delta,
          ),
        );
        // Notch by notch, a wheel fills the pull at the end of the list.
        Future<void> wheelPast() async {
          for (var i = 0; i < 4; i++) {
            await wheel(const Offset(0, 1));
            await tester.pump(const Duration(milliseconds: 200));
          }
        }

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
            await wheelPast();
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
        await month(DateTime(2101, 9));
        final list = find
            .byWidgetPredicate(
              (widget) => switch (widget.key) {
                ValueKey<String>(:final value) => value.startsWith(
                  'quick-view-list-',
                ),
                _ => false,
              },
            )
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
        expect(container.read(visibleMonthProvider), DateTime(2101, 9));
        listState.position.jumpTo(listState.position.maxScrollExtent);
        await tester.pumpAndSettle();
        if (platform == TargetPlatform.macOS) {
          await wheelPast();
        } else {
          // Past the end of the list comes the next month (#1883).
          await tester.drag(list, const Offset(0, -160));
        }
        await tester.pumpAndSettle();
        expect(container.read(visibleMonthProvider), DateTime(2101, 10));
        // Quick view remains month-based even when opened from a day calendar.
        container.read(calendarViewModeProvider.notifier).state =
            CalendarViewMode.day;
        await tester.pumpAndSettle();
        if (platform == TargetPlatform.macOS) {
          await tester.tap(find.byTooltip('다음'));
          await tester.pumpAndSettle();
          expect(container.read(visibleMonthProvider), DateTime(2101, 11));
        }
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      '$platform quick view lists a day with its completed events last',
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

        final eventRepository = StreamingEventRepository([
          event('basic-todo', '개인 일정', EventCategory.basic),
          event('work-todo', '업무 일정', work).copyWith(completed: true),
        ]);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settingsRepository),
              notificationServiceProvider.overrideWithValue(FakeNotification()),
              syncServiceProvider.overrideWithValue(FakeSync()),
              eventRepositoryProvider.overrideWithValue(eventRepository),
              googleDriveAuthServiceProvider.overrideWithValue(
                FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(pageButton('빠른 보기'));
        await tester.pumpAndSettle();

        final open = find.byKey(const ValueKey('quick-todo-basic-todo'));
        final done = find.byKey(const ValueKey('quick-todo-work-todo'));
        expect(tester.getTopLeft(open).dx, tester.getTopLeft(done).dx);
        expect(
          tester.getBottomLeft(open).dy,
          lessThanOrEqualTo(tester.getTopLeft(done).dy),
        );
        for (final (row, completed) in [(open, false), (done, true)]) {
          final circle = tester.widget<DesignCompletionCircle>(
            find.descendant(
              of: row,
              matching: find.byType(DesignCompletionCircle),
            ),
          );
          expect(circle.event.completed, completed);
        }
        final title = tester.widget<Text>(find.text('업무 일정'));
        final surface = DailyDesignTokens.of(tester.element(done)).background;
        expect(title.style!.decoration, TextDecoration.lineThrough);
        expect(
          calendarEventContrast(title.style!.color!, surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          calendarEventContrast(title.style!.decorationColor!, surface),
          greaterThanOrEqualTo(3),
        );
        // Titles of a list start at the same edge.
        expect(title.textAlign, anyOf(isNull, TextAlign.start));

        await tester.tap(
          find.byKey(const ValueKey('quick-todo-open-work-todo')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('event-detail-todo-work-todo')),
          findsOneWidget,
        );

        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('switching to the quick view lays each page out once (#1867)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final settingsRepository = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final now = DateTime.now();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            StreamingEventRepository([
              for (var i = 0; i < 200; i++)
                searchableEvent(
                  'e$i',
                  '일정 $i',
                  DateTime(now.year, now.month, 1 + i % 28, 9),
                ),
            ]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    final month = find.byKey(
      const ValueKey('calendar-content-repaint-boundary'),
    );
    final quick = find.byKey(const ValueKey('quick-view-month-pages'));
    final monthSize = tester.getSize(month);

    await tester.tap(pageButton('빠른 보기'));
    await tester.pump();
    final quickSize = tester.getSize(quick);
    expect(quickSize.width, monthSize.width + 360);
    for (var tick = 0; tick < 4; tick++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.getSize(quick), quickSize);
      expect(tester.getSize(month), monthSize);
    }
    await tester.pumpAndSettle();
    expect(tester.getSize(quick), quickSize);
    // Only the rows near the screen are built.
    expect(tester.widgetList(find.byType(DesignEventRow)).length, lessThan(50));

    await tester.tap(find.byKey(const ValueKey('design-view-month')));
    await tester.pump();
    for (var tick = 0; tick < 4; tick++) {
      expect(tester.getSize(quick), quickSize);
      expect(tester.getSize(month), monthSize);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(tester.getSize(month), monthSize);
    expect(quick, findsNothing);
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
