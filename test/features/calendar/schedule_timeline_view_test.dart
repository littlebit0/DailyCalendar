import 'dart:async';

import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/features/calendar/widgets/schedule_timeline_view.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:daily/features/calendar/widgets/calendar_month_grid.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/widgets/smooth_mouse_wheel_scroll_controller.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('timeline minutes follow wall-clock time on every day', () {
    // Covers 23/25-hour daylight-saving days when run in a DST time zone.
    CalendarEvent timed(String id, DateTime start, DateTime end) =>
        CalendarEvent(
          id: id,
          title: id,
          startAt: start,
          endAt: end,
          allDay: false,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: start,
          updatedAt: start,
        );
    for (final day in [
      DateTime(2026, 3, 8),
      DateTime(2026, 3, 29),
      DateTime(2026, 10, 25),
      DateTime(2026, 11, 1),
      DateTime(2026, 5, 4),
    ]) {
      final morning = timed(
        'morning',
        DateTime(day.year, day.month, day.day, 9),
        DateTime(day.year, day.month, day.day, 10),
      );
      final late = timed(
        'late',
        DateTime(day.year, day.month, day.day, 23, 15),
        DateTime(day.year, day.month, day.day, 23, 45),
      );
      final overnight = timed(
        'overnight',
        DateTime(day.year, day.month, day.day, 22),
        DateTime(day.year, day.month, day.day + 1, 1),
      );
      final byId = {
        for (final s in timelineSegmentMinutesForDate([
          morning,
          late,
          overnight,
        ], day))
          s.event.id: s,
      };
      expect(byId['morning']!.startMinute, 9 * 60, reason: '$day');
      expect(byId['morning']!.endMinute, 10 * 60, reason: '$day');
      expect(byId['late']!.startMinute, 23 * 60 + 15, reason: '$day');
      expect(byId['late']!.endMinute, 23 * 60 + 45, reason: '$day');
      expect(byId['overnight']!.startMinute, 22 * 60, reason: '$day');
      expect(byId['overnight']!.endMinute, 1440, reason: '$day');
      // The next day continues from midnight.
      final next = timelineSegmentMinutesForDate([
        overnight,
      ], DateTime(day.year, day.month, day.day + 1));
      expect(next.single.startMinute, 0, reason: '$day');
      expect(next.single.endMinute, 60, reason: '$day');
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('timed card keeps its title and time readable in $brightness', (
      tester,
    ) async {
      final theme = brightness == Brightness.dark
          ? DailyTheme.dark()
          : DailyTheme.light();
      for (final color in [Colors.black, Colors.white, Colors.yellow]) {
        final date = DateTime(2026, 5, 4, 9);
        final event = CalendarEvent(
          id: 'timed-contrast',
          title: '완료 시간 일정',
          startAt: date,
          endAt: date.add(const Duration(hours: 1)),
          allDay: false,
          category: EventCategory.basic,
          colorValue: color.toARGB32(),
          createdAt: date,
          updatedAt: date,
          completed: true,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
            child: MaterialApp(
              theme: theme,
              home: Material(
                color: brightness == Brightness.dark
                    ? const Color(0xff252528)
                    : const Color(0xfff0f0f5),
                child: Builder(
                  builder: (context) => Center(
                    child: SizedBox(
                      width: 220,
                      height: 60,
                      child: calendarScheduleDragCard(
                        context,
                        event,
                        height: 60,
                        use24HourTime: true,
                        centerEventTitles: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final textFinder = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.textSpan?.toPlainText() == '완료 시간 일정\n09:00',
        );
        final text = tester.widget<Text>(textFinder);
        final titleStyle = (text.textSpan! as TextSpan).children!.first.style!;
        final background = tester
            .widget<Material>(
              find
                  .ancestor(of: textFinder, matching: find.byType(Material))
                  .first,
            )
            .color!;
        expect(background.a, 1);
        expect(
          _contrast(titleStyle.color!, background),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(text.style!.color!, background),
          greaterThanOrEqualTo(4.5),
        );
        expect(text.style!.decoration, isNot(TextDecoration.lineThrough));
        expect(titleStyle.decoration, TextDecoration.lineThrough);
        expect(
          titleStyle.decorationColor,
          brightness == Brightness.dark ? Colors.white : Colors.black,
        );
        expect(event.colorValue, color.toARGB32());
      }
    });
  }

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      '$platform multi-day all-day event is one bar with correct date taps and drops',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(420, 850));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final event = CalendarEvent(
          id: 'trip',
          title: '여행',
          startAt: DateTime(2026, 8, 24),
          endAt: DateTime(2026, 8, 27),
          allDay: true,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: DateTime(2026, 8, 1),
          updatedAt: DateTime(2026, 8, 1),
        );
        DateTime? selected;
        DateTime? dropped;
        for (final brightness in Brightness.values) {
          await _pumpAllDaySchedule(
            tester,
            eventCount: 0,
            weekMode: true,
            eventsOverride: [event],
            platform: platform,
            brightness: brightness,
            onDateSelected: (date) => selected = date,
            onEventDropped: (item, date, index) async => dropped = date,
          );
          final bar = find.byType(LastingEventLine);
          expect(bar, findsOneWidget);
          expect(find.text('여행'), findsOneWidget);
          final rect = tester.getRect(bar);
          final cellWidth = (420 - 42) / 7;
          expect(rect.width, closeTo(3 * cellWidth - 4, 0.01));
          final line = tester.widget<LastingEventLine>(bar);
          expect((line.startsHere, line.endsHere), (true, true));
          await tester.tapAt(
            rect.topLeft + Offset(cellWidth * 2.5, rect.height / 2),
          );
          await tester.pump(kDoubleTapTimeout);
          await tester.pumpAndSettle();
          expect(selected, DateTime(2026, 8, 26));
          final gesture = await tester.startGesture(rect.center);
          await tester.pump(const Duration(milliseconds: 400));
          await gesture.moveTo(Offset(42 + cellWidth * 5.5, rect.center.dy));
          await tester.pump();
          await gesture.up();
          await tester.pumpAndSettle();
          expect(dropped, DateTime(2026, 8, 28));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  }

  testWidgets('all-day bar has ends only where the event starts and ends', (
    tester,
  ) async {
    final event = CalendarEvent(
      id: 'trip',
      title: '여행',
      startAt: DateTime(2026, 8, 27),
      endAt: DateTime(2026, 9, 2),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
    );
    (bool, bool) ends() {
      final line = tester.widget<LastingEventLine>(
        find.byType(LastingEventLine),
      );
      return (line.startsHere, line.endsHere);
    }

    await _pumpAllDaySchedule(
      tester,
      eventCount: 0,
      weekMode: true,
      eventsOverride: [event],
    );
    expect(ends(), (true, false));
    await _pumpAllDaySchedule(
      tester,
      eventCount: 0,
      weekMode: true,
      eventsOverride: [event],
      firstDay: DateTime(2026, 8, 30),
    );
    expect(ends(), (false, true));
    expect(find.text('여행'), findsOneWidget);
  });

  testWidgets(
    'Windows mouse wheel smoothly accumulates time-axis scroll without changing the day',
    (tester) async {
      DateTime? selectedDate;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.windows),
            home: Scaffold(
              body: ScheduleTimelineView(
                days: [DateTime(2026, 8, 27)],
                events: const [],
                selectedDate: DateTime(2026, 8, 27),
                use24HourTime: true,
                showAllDayEvents: true,
                holidayBackgroundEnabled: true,
                holidayColorValue: EventCategory.holiday.colorValue,
                onShowAllDayEventsChanged: (_) {},
                onDateSelected: (date) => selectedDate = date,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final timeScroll = find.byKey(const ValueKey('schedule-time-scroll'));
      final controller = tester
          .widget<SingleChildScrollView>(timeScroll)
          .controller!;
      final initialOffset = controller.offset;
      controller.position.pointerScroll(120);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));

      expect(controller.offset, greaterThan(initialOffset));
      expect(controller.offset, lessThan(initialOffset + 120));

      controller.position.pointerScroll(120);
      await tester.pumpAndSettle();

      expect(controller.offset, closeTo(initialOffset + 240, 0.1));

      controller.position.pointerScroll(120);
      await tester.pump(const Duration(milliseconds: 40));
      controller.position.pointerScroll(-120);
      await tester.pumpAndSettle();

      expect(controller.offset, closeTo(initialOffset + 240, 0.1));

      controller.jumpTo(controller.position.maxScrollExtent - 40);
      controller.position.pointerScroll(120);
      await tester.pumpAndSettle();

      expect(controller.offset, controller.position.maxScrollExtent);
      expect(selectedDate, isNull);
    },
  );

  testWidgets('non-Windows schedule keeps the default scroll controller', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [DateTime(2026, 8, 27)],
              events: const [],
              selectedDate: DateTime(2026, 8, 27),
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: EventCategory.holiday.colorValue,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final controller = tester
        .widget<SingleChildScrollView>(
          find.byKey(const ValueKey('schedule-time-scroll')),
        )
        .controller!;

    expect(controller, isNot(isA<SmoothMouseWheelScrollController>()));
    expect(controller.offset, 7 * 64);
  });

  testWidgets('all-day area is absent when there are no all-day events', (
    tester,
  ) async {
    await _pumpAllDaySchedule(tester, eventCount: 0);

    expect(find.byKey(const ValueKey('schedule-all-day-area')), findsNothing);
  });

  testWidgets('all-day area height follows visible event rows', (tester) async {
    await _pumpAllDaySchedule(tester, eventCount: 1);
    final oneEventHeight = tester
        .getSize(find.byKey(const ValueKey('schedule-all-day-area')))
        .height;

    await _pumpAllDaySchedule(tester, eventCount: 3);
    final threeEventHeight = tester
        .getSize(find.byKey(const ValueKey('schedule-all-day-area')))
        .height;

    await _pumpAllDaySchedule(tester, eventCount: 6);
    final sixEventHeight = tester
        .getSize(find.byKey(const ValueKey('schedule-all-day-area')))
        .height;

    expect(threeEventHeight, greaterThan(oneEventHeight));
    expect(sixEventHeight, greaterThan(threeEventHeight));
    expect(sixEventHeight, lessThan(130));
    expect(find.text('종일 일정 6'), findsOneWidget);
    expect(find.text('+2'), findsNothing);
  });

  testWidgets('all-day area grows with the app text scale', (tester) async {
    await _pumpAllDaySchedule(tester, eventCount: 4, textScale: 1);
    final basicHeight = tester
        .getSize(find.byKey(const ValueKey('schedule-all-day-area')))
        .height;

    await _pumpAllDaySchedule(tester, eventCount: 4, textScale: 1.15);
    final largeHeight = tester
        .getSize(find.byKey(const ValueKey('schedule-all-day-area')))
        .height;

    await _pumpAllDaySchedule(tester, eventCount: 4, textScale: 1.3);
    final extraLargeHeight = tester
        .getSize(find.byKey(const ValueKey('schedule-all-day-area')))
        .height;

    expect(largeHeight, greaterThan(basicHeight));
    expect(extraLargeHeight, greaterThan(basicHeight));
    expect(extraLargeHeight, greaterThan(largeHeight));
  });

  testWidgets('week all-day overflow remains reachable by internal scroll', (
    tester,
  ) async {
    await _pumpAllDaySchedule(tester, eventCount: 6, weekMode: true);

    final allDayScroll = find.byKey(const ValueKey('schedule-all-day-scroll'));
    final scrollable = find.descendant(
      of: allDayScroll,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));

    await tester.drag(allDayScroll, const Offset(0, -120));
    await tester.pumpAndSettle();

    expect(position.pixels, greaterThan(0));
    expect(find.text('종일 일정 6'), findsOneWidget);
  });

  testWidgets('week schedule colors weekends and holidays', (tester) async {
    final days = List.generate(7, (index) => DateTime(2026, 8, 23 + index));
    final holiday = CalendarEvent(
      id: 'holiday',
      title: '공휴일',
      startAt: DateTime(2026, 8, 27),
      endAt: DateTime(2026, 8, 28),
      allDay: true,
      category: EventCategory.holiday,
      colorValue: EventCategory.holiday.colorValue,
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
      holiday: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: ScheduleTimelineView(
              days: days,
              events: [holiday],
              selectedDate: DateTime(2026, 8, 24),
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: 0xffef4444,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      _headerColor(tester, DateTime(2026, 8, 23)),
      const Color(0xffb91c1c),
    );
    expect(
      _headerColor(tester, DateTime(2026, 8, 24)),
      ThemeData.light().colorScheme.onPrimaryContainer,
    );
    expect(
      _headerColor(tester, DateTime(2026, 8, 27)),
      const Color(0xffef4444),
    );
    expect(
      _headerColor(tester, DateTime(2026, 8, 29)),
      const Color(0xff2563eb),
    );
  });

  testWidgets('day schedule keeps weekend color when the day is not selected', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          darkTheme: ThemeData.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [DateTime(2026, 8, 23)],
              events: const [],
              selectedDate: DateTime(2026, 8, 24),
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: 0xffef4444,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      _headerColor(tester, DateTime(2026, 8, 23)),
      const Color(0xfff87171),
    );
  });

  testWidgets('monday-start week retains the selected weekend color', (
    tester,
  ) async {
    final theme = ThemeData.dark();
    final days = List.generate(7, (index) => DateTime(2026, 8, 24 + index));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: ScheduleTimelineView(
              days: days,
              events: const [],
              selectedDate: DateTime(2026, 8, 29),
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: 0xffef4444,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      _headerColor(tester, DateTime(2026, 8, 29)),
      const Color(0xff60a5fa),
    );
    expect(
      _headerColor(tester, DateTime(2026, 8, 30)),
      const Color(0xfff87171),
    );
  });

  testWidgets('schedule holiday keeps weekend text without a red background', (
    tester,
  ) async {
    const holidayColor = Color(0xff10b981);
    final holiday = CalendarEvent(
      id: 'holiday',
      title: '공휴일',
      startAt: DateTime(2026, 8, 27),
      endAt: DateTime(2026, 8, 28),
      allDay: true,
      category: EventCategory.holiday.copyWith(
        colorValue: holidayColor.toARGB32(),
      ),
      colorValue: holidayColor.toARGB32(),
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
      holiday: true,
    );

    Future<void> pump({required bool enabled}) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
          child: MaterialApp(
            theme: ThemeData.light(),
            home: Scaffold(
              body: ScheduleTimelineView(
                days: [DateTime(2026, 8, 27)],
                events: [holiday],
                selectedDate: DateTime(2026, 8, 26),
                use24HourTime: true,
                showAllDayEvents: true,
                holidayBackgroundEnabled: enabled,
                holidayColorValue: holidayColor.toARGB32(),
                onShowAllDayEventsChanged: (_) {},
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(enabled: true);
    expect(
      _headerBackgroundColor(tester, DateTime(2026, 8, 27)),
      Colors.transparent,
    );

    await pump(enabled: false);
    expect(_headerColor(tester, DateTime(2026, 8, 27)), holidayColor);
    expect(
      _headerBackgroundColor(tester, DateTime(2026, 8, 27)),
      Colors.transparent,
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'today keeps its holiday color and selected background in the day '
      'view in $brightness',
      (tester) async {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final theme = ThemeData(
          brightness: brightness,
          platform: TargetPlatform.macOS,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
            child: MaterialApp(
              theme: theme,
              home: Scaffold(
                body: ScheduleTimelineView(
                  days: [today],
                  events: const [],
                  selectedDate: today,
                  holidayDates: {today},
                  holidayColorValue: 0xff10b981,
                  holidayBackgroundEnabled: false,
                  use24HourTime: true,
                  showAllDayEvents: false,
                  onShowAllDayEventsChanged: (_) {},
                  onDateSelected: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(_headerColor(tester, today), const Color(0xff10b981));
        expect(
          _headerBackgroundColor(tester, today),
          theme.colorScheme.primaryContainer,
        );
      },
    );
  }

  testWidgets('schedule all-day titles honor center alignment', (tester) async {
    final event = CalendarEvent(
      id: 'alignment',
      title: '정렬 테스트',
      startAt: DateTime(2026, 8, 27),
      endAt: DateTime(2026, 8, 28),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [DateTime(2026, 8, 27)],
              events: [event],
              selectedDate: DateTime(2026, 8, 27),
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: EventCategory.holiday.colorValue,
              centerEventTitles: true,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.text('정렬 테스트')).textAlign,
      TextAlign.center,
    );
  });

  testWidgets('completed schedule event uses a visible single strike', (
    tester,
  ) async {
    final event = CalendarEvent(
      id: 'completed-schedule',
      title: '완료 일정',
      startAt: DateTime(2026, 8, 27),
      endAt: DateTime(2026, 8, 28),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
      completed: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          darkTheme: ThemeData.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [DateTime(2026, 8, 27)],
              events: [event],
              selectedDate: DateTime(2026, 8, 27),
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: EventCategory.holiday.colorValue,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final style = tester.widget<Text>(find.text('완료 일정')).style!;
    expect(style.decoration, TextDecoration.lineThrough);
    expect(style.decorationStyle, TextDecorationStyle.solid);
    expect(style.decorationColor, Colors.white);
    expect(style.decorationThickness, inExclusiveRange(1.4, 3));
    final eventContainer = tester.widget<Container>(
      find
          .ancestor(of: find.text('완료 일정'), matching: find.byType(Container))
          .first,
    );
    final background = (eventContainer.decoration! as BoxDecoration).color!;
    expect(background.a, 1);
    expect(_contrast(style.color!, background), greaterThanOrEqualTo(4.5));
  });

  testWidgets('schedule event can be long-pressed and dropped on another day', (
    tester,
  ) async {
    final event = CalendarEvent(
      id: 'move-schedule',
      title: '이동 일정',
      startAt: DateTime(2026, 8, 27),
      endAt: DateTime(2026, 8, 28),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
    );
    DateTime? droppedDate;
    final dragStates = <bool>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [DateTime(2026, 8, 27), DateTime(2026, 8, 28)],
              events: [event],
              selectedDate: DateTime(2026, 8, 27),
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: EventCategory.holiday.colorValue,
              onEventDropped: (event, date, index) async {
                droppedDate = date;
              },
              onEventDragStateChanged: dragStates.add,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('이동 일정')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    final target = find.byKey(const ValueKey('schedule-day-header-2026-8-28'));
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(droppedDate, DateTime(2026, 8, 28));
    expect(dragStates, containsAllInOrder([true, false]));
  });

  testWidgets('timed schedule drop keeps its center aligned to 30 minutes', (
    tester,
  ) async {
    final day = DateTime(2026, 8, 27);
    final event = CalendarEvent(
      id: 'move-timed-schedule',
      title: '시간 이동 일정',
      startAt: DateTime(2026, 8, 27, 9),
      endAt: DateTime(2026, 8, 27, 10),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
    );
    DateTime? droppedStart;
    final saveCompleter = Completer<void>();
    final dragStates = <bool>[];
    final interactionStates = <bool>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [day],
              events: [event],
              selectedDate: day,
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: EventCategory.holiday.colorValue,
              onEventTimeDropped: (event, targetStart) async {
                droppedStart = targetStart;
                await saveCompleter.future;
              },
              onEventDragStateChanged: dragStates.add,
              onEventDragInteractionStateChanged: interactionStates.add,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final eventBlock = find.byKey(
      ValueKey('schedule-event-${event.id}-${day.toIso8601String()}'),
    );
    final gesture = await tester.startGesture(tester.getCenter(eventBlock));
    await tester.pump(const Duration(milliseconds: 400));
    // Released at 13:20, which a 15-minute snap would turn into 13:15.
    await gesture.moveBy(const Offset(0, (4 + 20 / 60) * 64));
    await tester.pump(const Duration(milliseconds: 220));
    final movingPreview = find.byKey(
      ValueKey('schedule-event-${event.id}-${day.toIso8601String()}-preview'),
    );
    expect(movingPreview, findsOneWidget);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.descendant(
              of: movingPreview,
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity,
      0.48,
    );
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 220));

    expect(droppedStart, DateTime(2026, 8, 27, 13, 30));
    expect(dragStates, [true]);
    expect(interactionStates, [true, false]);
    final acceptedPreview = find.byKey(
      ValueKey('schedule-event-${event.id}-${day.toIso8601String()}-preview'),
    );
    expect(acceptedPreview, findsOneWidget);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.descendant(
              of: acceptedPreview,
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity,
      1,
    );
    expect(
      find.byKey(const ValueKey('schedule-time-drop-target')),
      findsNothing,
    );

    saveCompleter.complete();
    await tester.pumpAndSettle();
    expect(dragStates, [true, false]);
    expect(acceptedPreview, findsNothing);
  });

  test('timeline opens before now on today, else the first event or 07:00', () {
    CalendarEvent event(
      String id,
      DateTime start,
      DateTime end, {
      bool allDay = false,
    }) => CalendarEvent(
      id: id,
      title: id,
      startAt: start,
      endAt: end,
      allDay: allDay,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
    );
    final today = DateTime(2026, 8, 27);
    final now = DateTime(2026, 8, 27, 21, 40);
    final earlyEvent = event(
      'early',
      DateTime(2026, 8, 25, 5, 30),
      DateTime(2026, 8, 25, 6),
    );

    // Today: the current time wins over events.
    expect(scheduleInitialScrollOffset([today], [earlyEvent], now), 20 * 64);
    expect(
      scheduleInitialScrollOffset(
        [today],
        const [],
        DateTime(2026, 8, 27, 0, 10),
      ),
      0,
    );

    final pastWeek = [DateTime(2026, 8, 24), DateTime(2026, 8, 25)];
    // Not today: an hour before the earliest timed event on the shown days.
    expect(
      scheduleInitialScrollOffset(pastWeek, [
        event('late', DateTime(2026, 8, 24, 19), DateTime(2026, 8, 24, 20)),
        earlyEvent,
        event(
          'all-day',
          DateTime(2026, 8, 24),
          DateTime(2026, 8, 25),
          allDay: true,
        ),
        event('elsewhere', DateTime(2026, 8, 20, 1), DateTime(2026, 8, 20, 2)),
      ], now),
      4 * 64,
    );
    // An event carried over from the day before starts at midnight.
    expect(
      scheduleInitialScrollOffset(pastWeek, [
        event('overnight', DateTime(2026, 8, 23, 22), DateTime(2026, 8, 24, 2)),
      ], now),
      0,
    );
    // No timed events: 07:00 as before.
    expect(
      scheduleInitialScrollOffset(pastWeek, [
        event(
          'all-day',
          DateTime(2026, 8, 24),
          DateTime(2026, 8, 25),
          allDay: true,
        ),
      ], now),
      7 * 64,
    );
  });

  testWidgets('holding a dragged event at an edge scrolls the hours', (
    tester,
  ) async {
    final day = DateTime(2026, 8, 27);
    final event = CalendarEvent(
      id: 'edge-scroll',
      title: '가장자리 이동',
      startAt: DateTime(2026, 8, 27, 9),
      endAt: DateTime(2026, 8, 27, 10),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
    );
    DateTime? droppedStart;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [day],
              events: [event],
              selectedDate: day,
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: EventCategory.holiday.colorValue,
              onEventTimeDropped: (event, targetStart) async {
                droppedStart = targetStart;
              },
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scroll = find.byKey(const ValueKey('schedule-time-scroll'));
    final controller = tester.widget<SingleChildScrollView>(scroll).controller!;
    final viewport = tester.getRect(scroll);
    final block = find.byKey(
      ValueKey('schedule-event-${event.id}-${day.toIso8601String()}'),
    );
    // Opens an hour before the 09:00 event.
    expect(controller.offset, 8 * 64);

    final gesture = await tester.startGesture(tester.getCenter(block));
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(Offset(viewport.center.dx, viewport.bottom - 10));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final scrolledDown = controller.offset;
    expect(scrolledDown, greaterThan(8 * 64 + 200));

    // Away from the edges the view stays where it is.
    await gesture.moveTo(viewport.center);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final resting = controller.offset;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(controller.offset, resting);

    await gesture.moveTo(Offset(viewport.center.dx, viewport.top + 10));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(controller.offset, lessThan(resting));

    await gesture.moveTo(Offset(viewport.center.dx, viewport.bottom - 10));
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(controller.offset, controller.position.maxScrollExtent);
    await gesture.up();
    await tester.pumpAndSettle();

    // The first screen from 08:00 could not reach this late without scrolling.
    expect(droppedStart!.hour, greaterThanOrEqualTo(22));
    final settled = controller.offset;
    await tester.pump(const Duration(seconds: 1));
    expect(controller.offset, settled);
  });

  group('timed schedule drop follows the grabbed point', () {
    CalendarEvent timed(String id, DateTime start, DateTime end) =>
        CalendarEvent(
          id: id,
          title: id,
          startAt: start,
          endAt: end,
          allDay: false,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: DateTime(2026, 8, 1),
          updatedAt: DateTime(2026, 8, 1),
        );

    Future<DateTime?> dragFrom(
      WidgetTester tester, {
      required List<DateTime> days,
      required CalendarEvent event,
      required DateTime blockDay,
      required Offset Function(Rect block) grabPoint,
      required Offset moveBy,
    }) async {
      DateTime? droppedStart;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
          child: MaterialApp(
            home: Scaffold(
              body: ScheduleTimelineView(
                days: days,
                events: [event],
                selectedDate: days.first,
                use24HourTime: true,
                showAllDayEvents: true,
                holidayBackgroundEnabled: true,
                holidayColorValue: EventCategory.holiday.colorValue,
                onEventTimeDropped: (event, targetStart) async {
                  droppedStart = targetStart;
                },
                onShowAllDayEventsChanged: (_) {},
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final block = find.byKey(
        ValueKey('schedule-event-${event.id}-${blockDay.toIso8601String()}'),
      );
      final gesture = await tester.startGesture(
        grabPoint(tester.getRect(block)),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveBy(moveBy);
      await tester.pump(const Duration(milliseconds: 220));
      await gesture.up();
      await tester.pumpAndSettle();
      return droppedStart;
    }

    testWidgets('top, center and bottom grabs land on the same start', (
      tester,
    ) async {
      final day = DateTime(2026, 8, 27);
      final event = timed(
        'grab-point',
        DateTime(2026, 8, 27, 9),
        DateTime(2026, 8, 27, 10),
      );
      for (final fraction in [0.1, 0.5, 0.9]) {
        final droppedStart = await dragFrom(
          tester,
          days: [day],
          event: event,
          blockDay: day,
          grabPoint: (block) =>
              Offset(block.center.dx, block.top + block.height * fraction),
          moveBy: const Offset(0, 64),
        );
        expect(droppedStart, DateTime(2026, 8, 27, 10), reason: '$fraction');
      }
    });

    testWidgets('a block clipped at midnight moves its event by the drag', (
      tester,
    ) async {
      final firstDay = DateTime(2026, 8, 27);
      final secondDay = DateTime(2026, 8, 28);
      final event = timed(
        'overnight',
        DateTime(2026, 8, 27, 23),
        DateTime(2026, 8, 28, 11),
      );
      // The second-day block starts at 00:00, where the view opens; grab it at
      // its 04:00 line.
      final droppedStart = await dragFrom(
        tester,
        days: [firstDay, secondDay],
        event: event,
        blockDay: secondDay,
        grabPoint: (block) => Offset(block.center.dx, block.top + 4 * 64),
        moveBy: const Offset(0, 64),
      );
      expect(droppedStart, DateTime(2026, 8, 28));
    });

    testWidgets('day view keeps the preview of a start moved before the day', (
      tester,
    ) async {
      final day = DateTime(2026, 8, 28);
      final event = timed(
        'overnight-preview',
        DateTime(2026, 8, 27, 23),
        DateTime(2026, 8, 28, 11),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
          child: MaterialApp(
            home: Scaffold(
              body: ScheduleTimelineView(
                days: [day],
                events: [event],
                selectedDate: day,
                use24HourTime: true,
                showAllDayEvents: true,
                holidayBackgroundEnabled: true,
                holidayColorValue: EventCategory.holiday.colorValue,
                onEventTimeDropped: (event, targetStart) async {},
                onShowAllDayEventsChanged: (_) {},
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final block = tester.getRect(
        find.byKey(
          ValueKey('schedule-event-${event.id}-${day.toIso8601String()}'),
        ),
      );
      final gesture = await tester.startGesture(
        Offset(block.center.dx, block.top + 4 * 64),
      );
      await tester.pump(const Duration(milliseconds: 400));
      // 30 minutes down: the event now starts 2026-08-27 23:30.
      await gesture.moveBy(const Offset(0, 32));
      await tester.pump(const Duration(milliseconds: 220));
      expect(
        find.byKey(
          ValueKey(
            'schedule-event-${event.id}-${day.toIso8601String()}-preview',
          ),
        ),
        findsOneWidget,
      );
      await gesture.up();
      await tester.pumpAndSettle();
    });
  });

  testWidgets('sidebar schedule drop changes only the date', (tester) async {
    final event = CalendarEvent(
      id: 'sidebar-schedule',
      title: '사이드바 일정',
      startAt: DateTime(2026, 8, 27, 9, 20),
      endAt: DateTime(2026, 8, 27, 11, 20),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 8, 1),
    );
    DateTime? droppedStart;
    var dragActive = false;
    var interactionActive = false;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Row(
                children: [
                  SizedBox(
                    width: 150,
                    child: CalendarEventDraggable(
                      event: event,
                      origin: CalendarEventDragOrigin.sidebar,
                      onDragStateChanged: (active) =>
                          setState(() => dragActive = active),
                      onDragInteractionStateChanged: (active) =>
                          setState(() => interactionActive = active),
                      child: const SizedBox(
                        key: ValueKey('sidebar-schedule-source'),
                        height: 64,
                        child: Text('사이드바 일정'),
                      ),
                    ),
                  ),
                  Expanded(
                    child: ScheduleTimelineView(
                      days: [DateTime(2026, 8, 28)],
                      events: [event],
                      selectedDate: DateTime(2026, 8, 28),
                      use24HourTime: true,
                      showAllDayEvents: true,
                      holidayBackgroundEnabled: true,
                      holidayColorValue: EventCategory.holiday.colorValue,
                      externalEventDragActive: dragActive,
                      externalEventDragInteractionActive: interactionActive,
                      onEventTimeDropped: (event, targetStart) async {
                        droppedStart = targetStart;
                      },
                      onShowAllDayEventsChanged: (_) {},
                      onDateSelected: (_) {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('sidebar-schedule-source'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    final target = find.byKey(const ValueKey('schedule-time-drop-target'));
    expect(target, findsOneWidget);
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump(const Duration(milliseconds: 180));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(droppedStart, DateTime(2026, 8, 28, 9, 20));
  });

  testWidgets('overlapping occurrences of one series get distinct block keys', (
    tester,
  ) async {
    // A 25-hour daily repeat: the occurrence that started on May 4 and the one
    // that starts on May 5 both appear on May 5 and share the series id.
    CalendarEvent occurrence(DateTime start) => CalendarEvent(
      id: 'series',
      occurrenceId: 'series@${start.toIso8601String()}',
      title: '긴 반복',
      startAt: start,
      endAt: start.add(const Duration(hours: 25)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );
    final day = DateTime(2026, 5, 5);
    final first = occurrence(DateTime(2026, 5, 4, 9));
    final second = occurrence(DateTime(2026, 5, 5, 9));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [day],
              events: [first, second],
              selectedDate: day,
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: EventCategory.holiday.colorValue,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    for (final event in [first, second]) {
      expect(
        find.byKey(
          ValueKey(
            'schedule-event-${event.occurrenceId}-${day.toIso8601String()}',
          ),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('back-to-back short events do not cover each other', (
    tester,
  ) async {
    final day = DateTime(2026, 5, 5);
    CalendarEvent timed(String id, int startMinute, int endMinute) =>
        CalendarEvent(
          id: id,
          title: id,
          startAt: day.add(Duration(minutes: startMinute)),
          endAt: day.add(Duration(minutes: endMinute)),
          allDay: false,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: day,
          updatedAt: day,
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [day],
              events: [
                timed('short-a', 9 * 60, 9 * 60 + 15),
                timed('short-b', 9 * 60 + 15, 9 * 60 + 30),
                timed('half-a', 13 * 60, 13 * 60 + 30),
                timed('half-b', 13 * 60 + 30, 14 * 60),
              ],
              selectedDate: day,
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: EventCategory.holiday.colorValue,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Rect block(String id) => tester.getRect(
      find.byKey(ValueKey('schedule-event-$id-${day.toIso8601String()}')),
    );
    final shortA = block('short-a');
    final shortB = block('short-b');
    expect(shortA.overlaps(shortB), isFalse);
    expect(shortA.height, 24);
    expect(shortB.left, greaterThan(shortA.left));

    // Events of 30 minutes or more that only touch keep the full width.
    final halfA = block('half-a');
    final halfB = block('half-b');
    expect(halfA.overlaps(halfB), isFalse);
    expect(halfA.left, halfB.left);
    expect(halfA.width, halfB.width);
    expect(halfA.width, greaterThan(shortA.width * 1.9));
  });

  testWidgets('minimum block height decides the lane boundary', (tester) async {
    final day = DateTime(2026, 5, 5);
    CalendarEvent timed(String id, int startMinute, int endMinute) =>
        CalendarEvent(
          id: id,
          title: id,
          startAt: day.add(Duration(minutes: startMinute)),
          endAt: day.add(Duration(minutes: endMinute)),
          allDay: false,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: day,
          updatedAt: day,
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleTimelineView(
              days: [day],
              events: [
                // 22 minutes apart: the 24px block still reaches the next one.
                timed('near-a', 9 * 60, 9 * 60 + 10),
                timed('near-b', 9 * 60 + 22, 9 * 60 + 32),
                // 23 minutes apart: the drawn blocks no longer meet.
                timed('far-a', 11 * 60, 11 * 60 + 10),
                timed('far-b', 11 * 60 + 23, 11 * 60 + 33),
              ],
              selectedDate: day,
              use24HourTime: true,
              showAllDayEvents: true,
              holidayBackgroundEnabled: true,
              holidayColorValue: EventCategory.holiday.colorValue,
              onShowAllDayEventsChanged: (_) {},
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Rect block(String id) => tester.getRect(
      find.byKey(ValueKey('schedule-event-$id-${day.toIso8601String()}')),
    );
    final nearA = block('near-a');
    final nearB = block('near-b');
    expect(nearA.overlaps(nearB), isFalse);
    expect(nearB.left, greaterThan(nearA.left));

    final farA = block('far-a');
    final farB = block('far-b');
    expect(farA.overlaps(farB), isFalse);
    expect(farA.left, farB.left);
    expect(farA.width, farB.width);
    expect(farA.width, greaterThan(nearA.width * 1.9));
  });

  testWidgets('overlapping schedule lanes follow category order', (
    tester,
  ) async {
    const work = EventCategory(id: 'work', label: '업무', colorValue: 0xff2563eb);
    const personal = EventCategory(
      id: 'personal',
      label: '개인',
      colorValue: 0xff10b981,
    );
    CalendarEvent event(String id, EventCategory category) {
      return CalendarEvent(
        id: id,
        title: id,
        startAt: DateTime(2026, 8, 27, 9),
        endAt: DateTime(2026, 8, 27, 11),
        allDay: false,
        category: category,
        colorValue: category.colorValue,
        createdAt: DateTime(2026, 8, 1),
        updatedAt: DateTime(2026, 8, 1),
      );
    }

    Future<void> pump(List<String> categoryOrder) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
          child: MaterialApp(
            home: Scaffold(
              body: ScheduleTimelineView(
                days: [DateTime(2026, 8, 27)],
                events: [event('personal', personal), event('work', work)],
                selectedDate: DateTime(2026, 8, 27),
                use24HourTime: true,
                showAllDayEvents: true,
                holidayBackgroundEnabled: true,
                holidayColorValue: EventCategory.holiday.colorValue,
                eventSortPriority: CalendarEventSortPriority.category,
                categoryOrder: categoryOrder,
                onShowAllDayEventsChanged: (_) {},
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final workFinder = find.byKey(
      ValueKey(
        'schedule-event-work-${DateTime(2026, 8, 27).toIso8601String()}',
      ),
    );
    final personalFinder = find.byKey(
      ValueKey(
        'schedule-event-personal-${DateTime(2026, 8, 27).toIso8601String()}',
      ),
    );

    await pump(const ['work', 'personal']);
    expect(
      tester.getTopLeft(workFinder).dx,
      lessThan(tester.getTopLeft(personalFinder).dx),
    );

    await pump(const ['personal', 'work']);
    expect(
      tester.getTopLeft(personalFinder).dx,
      lessThan(tester.getTopLeft(workFinder).dx),
    );
  });
}

Future<void> _pumpAllDaySchedule(
  WidgetTester tester, {
  required int eventCount,
  double textScale = 1,
  bool weekMode = false,
  List<CalendarEvent>? eventsOverride,
  DateTime? firstDay,
  TargetPlatform platform = TargetPlatform.android,
  Brightness brightness = Brightness.light,
  ValueChanged<DateTime>? onDateSelected,
  CalendarEventDropCallback? onEventDropped,
}) async {
  final events =
      eventsOverride ??
      List.generate(
        eventCount,
        (index) => CalendarEvent(
          id: 'all-day-$index',
          title: '종일 일정 ${index + 1}',
          startAt: DateTime(2026, 8, 27),
          endAt: DateTime(2026, 8, 28),
          allDay: true,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: DateTime(2026, 8, 1),
          updatedAt: DateTime(2026, 8, 1),
        ),
      );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [appSettingsProvider.overrideWith((_) => AppSettings())],
      child: MaterialApp(
        theme: ThemeData(platform: platform, brightness: brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: ScheduleTimelineView(
            days: weekMode
                ? List.generate(7, (index) {
                    final start = firstDay ?? DateTime(2026, 8, 23);
                    return DateTime(start.year, start.month, start.day + index);
                  })
                : [DateTime(2026, 8, 27)],
            events: events,
            selectedDate: DateTime(2026, 8, 27),
            use24HourTime: true,
            showAllDayEvents: true,
            holidayBackgroundEnabled: true,
            holidayColorValue: EventCategory.holiday.colorValue,
            onShowAllDayEventsChanged: (_) {},
            onDateSelected: onDateSelected ?? (_) {},
            onEventDropped: onEventDropped,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Color? _headerColor(WidgetTester tester, DateTime day) {
  // The week shows the weekday and the date in two texts, the day view in one.
  final header = find.byKey(
    ValueKey('schedule-day-header-${day.year}-${day.month}-${day.day}'),
  );
  final date = find.descendant(of: header, matching: find.text('${day.day}'));
  return tester
      .widget<Text>(date.evaluate().isEmpty ? header : date)
      .style
      ?.color;
}

Color? _headerBackgroundColor(WidgetTester tester, DateTime day) {
  final container = tester.widget<Container>(
    find.byKey(
      ValueKey('schedule-day-background-${day.year}-${day.month}-${day.day}'),
    ),
  );
  return (container.decoration! as BoxDecoration).color;
}

double _contrast(Color first, Color second) {
  final a = first.computeLuminance() + 0.05;
  final b = second.computeLuminance() + 0.05;
  return a >= b ? a / b : b / a;
}
