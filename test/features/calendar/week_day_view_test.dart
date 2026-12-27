import 'package:daily/app/daily_app.dart';
import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/calendar/widgets/schedule_timeline_view.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';

/// The week and day views in the app.
void main() {
  setUpDailyApp();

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
      final eventRepository = RecordingStreamingEventRepository([event]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            // The week before a daylight-saving change, whatever today is.
            selectedDateProvider.overrideWith((ref) => DateTime(2026, 3, 4)),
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
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            RecordingStreamingEventRepository([first, second]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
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
      final repository = RecordingStreamingEventRepository([event]);
      final commands = GatedSaveCommands(repository, settingsRepository);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(repository),
            eventCommandServiceProvider.overrideWithValue(commands),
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
    // The hours of a week use the whole window.
    expect(find.byKey(const ValueKey('calendar-event-sidebar')), findsNothing);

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
            find
                .descendant(
                  of: find.byKey(
                    const ValueKey('calendar-event-sidebar-transition'),
                  ),
                  matching: find.byType(ClipRect),
                )
                .first,
          )
          .width,
      inExclusiveRange(0, 360),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('calendar-event-sidebar')), findsNothing);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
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
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            StreamingEventRepository([
              timed('자정 일정', DateTime(2026, 5, 4)),
              timed('정오 일정', DateTime(2026, 5, 5, 12)),
              timed('오후 일정', DateTime(2026, 5, 6, 15, 5)),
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
