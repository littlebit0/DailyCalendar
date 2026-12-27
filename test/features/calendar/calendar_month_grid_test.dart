import 'dart:async';

import 'package:daily/app/daily_theme.dart';
import 'package:daily/features/calendar/widgets/calendar_month_grid.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'spanning event contrast survives selected and holiday layers in $brightness',
      (tester) async {
        final date = DateTime(2026, 5, 4);
        final theme = brightness == Brightness.dark
            ? DailyTheme.dark()
            : DailyTheme.light();
        for (final color in [
          Colors.black,
          Colors.white,
          Colors.yellow,
          const Color(0xff000aff),
          const Color(0xff28b496),
        ]) {
          for (final (completed, lasting) in [
            (false, false),
            (true, false),
            (false, true),
            (true, true),
          ]) {
            final event = CalendarEvent(
              id: 'contrast-span',
              title: '대비 일정',
              startAt: date,
              endAt: DateTime(2026, 5, lasting ? 9 : 5),
              allDay: true,
              category: EventCategory.basic,
              colorValue: color.toARGB32(),
              createdAt: date,
              updatedAt: date,
              completed: completed,
            );
            final holiday = event.copyWith(
              id: 'contrast-holiday',
              title: '공휴일',
              startAt: DateTime(2026, 5, 7),
              endAt: DateTime(2026, 5, 8),
              holiday: true,
              completed: false,
            );
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: Scaffold(
                  body: SizedBox(
                    width: 700,
                    height: 420,
                    child: CalendarMonthGrid(
                      month: DateTime(2026, 5),
                      selectedDate: date,
                      externalRangeStart: date,
                      externalRangeEnd: DateTime(2026, 5, 5),
                      events: [event, holiday],
                      weekStartsOnMonday: true,
                      showLunarDates: false,
                      holidayColorValue: color.toARGB32(),
                      onDateSelected: (_) {},
                    ),
                  ),
                ),
              ),
            );
            final title = find.text('대비 일정');
            final style = tester.widget<Text>(title).style!;
            Color fill(Finder box) =>
                (tester.widget<DecoratedBox>(box).decoration as BoxDecoration)
                    .color!;
            if (lasting) {
              // A line of several days is drawn right on the highlights, which
              // a range has only while it is being selected.
              for (final (layer, contrast) in [
                (theme.colorScheme.surface, 4.5),
                (
                  Color.alphaBlend(
                    fill(find.byKey(const ValueKey('selected-range-2026-5-4'))),
                    theme.colorScheme.surface,
                  ),
                  3.0,
                ),
              ]) {
                expect(
                  _contrast(style.color!, layer),
                  greaterThanOrEqualTo(contrast),
                  reason: '$color, completed: $completed, on $layer',
                );
              }
            } else {
              final background = fill(
                find
                    .ancestor(of: title, matching: find.byType(DecoratedBox))
                    .first,
              );
              expect(
                background.a,
                1,
                reason: 'Sibling highlights must not alter the event surface',
              );
              expect(
                _contrast(style.color!, background),
                greaterThanOrEqualTo(4.5),
              );
            }
            if (completed) {
              expect(style.decoration, TextDecoration.lineThrough);
              expect(
                style.decorationColor,
                brightness == Brightness.dark ? Colors.white : Colors.black,
              );
            } else {
              expect(style.decoration, isNot(TextDecoration.lineThrough));
            }
            expect(event.colorValue, color.toARGB32());
            expect(tester.takeException(), isNull);
          }
        }
      },
    );
  }

  for (final (use24HourTime, expected) in [
    (true, ['00:00', '12:00', '15:05']),
    (false, ['12:00\u202fAM', '12:00\u202fPM', '3:05\u202fPM']),
  ]) {
    testWidgets(
      'event bar times follow the ${use24HourTime ? 24 : 12}-hour setting',
      (tester) async {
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
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1000,
                height: 600,
                child: CalendarMonthGrid(
                  month: DateTime(2026, 5),
                  selectedDate: DateTime(2026, 5, 4),
                  events: [
                    timed('M', DateTime(2026, 5, 4)),
                    timed('N', DateTime(2026, 5, 5, 12)),
                    timed('A', DateTime(2026, 5, 6, 15, 5)),
                  ],
                  weekStartsOnMonday: true,
                  showLunarDates: false,
                  use24HourTime: use24HourTime,
                  onDateSelected: (_) {},
                ),
              ),
            ),
          ),
        );

        expect(find.text('M  ${expected[0]}'), findsOneWidget);
        expect(find.text('N  ${expected[1]}'), findsOneWidget);
        expect(find.text('A  ${expected[2]}'), findsOneWidget);
      },
    );
  }

  testWidgets('keeps today and lunar day labels on the same row', (
    tester,
  ) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final neighbor = today.weekday == DateTime.sunday
        ? today.subtract(const Duration(days: 1))
        : today.add(const Duration(days: 1));
    final event = CalendarEvent(
      id: 'single',
      title: '일정',
      startAt: today,
      endAt: today.add(const Duration(days: 1)),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: today,
      updatedAt: today,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(today.year, today.month),
              selectedDate: today,
              events: [event],
              weekStartsOnMonday: true,
              showLunarDates: true,
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );

    final todayNumber = find.byKey(
      ValueKey('day-number-${today.year}-${today.month}-${today.day}'),
    );
    final neighborNumber = find.byKey(
      ValueKey('day-number-${neighbor.year}-${neighbor.month}-${neighbor.day}'),
    );
    final flag = find.byKey(
      ValueKey(
        'event-span-single-${_weekStart(today).year}-${_weekStart(today).month}-${_weekStart(today).day}',
      ),
    );

    expect(todayNumber, findsOneWidget);
    expect(neighborNumber, findsOneWidget);
    expect(flag, findsOneWidget);
    expect(
      tester.getTopLeft(todayNumber).dy,
      closeTo(tester.getTopLeft(neighborNumber).dy, 0.1),
    );
    expect(
      tester.getTopLeft(flag).dy - tester.getBottomLeft(todayNumber).dy,
      inInclusiveRange(1, 8),
    );
  });

  testWidgets('renders a multi-day event as one spanning flag in a week row', (
    tester,
  ) async {
    final now = DateTime(2026, 5, 1);
    final event = CalendarEvent(
      id: 'trip',
      title: '부산 여행',
      startAt: DateTime(2026, 5, 4),
      endAt: DateTime(2026, 5, 8),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 4),
              events: [event],
              weekStartsOnMonday: true,
              showLunarDates: true,
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );

    final flag = find.byKey(const ValueKey('event-span-trip-2026-5-4'));
    expect(flag, findsOneWidget);
    expect(find.text('부산 여행'), findsOneWidget);
    expect(tester.getSize(flag).width, greaterThan(300));
  });

  testWidgets('hides adjacent-month dates and clips their event spans', (
    tester,
  ) async {
    DateTime? selectedDate;
    (DateTime, DateTime)? selectedRange;
    final event = CalendarEvent(
      id: 'month-boundary',
      title: '월 경계 일정',
      startAt: DateTime(2026, 4, 29),
      endAt: DateTime(2026, 5, 3),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 4, 1),
      updatedAt: DateTime(2026, 4, 1),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 1),
              events: [event],
              weekStartsOnMonday: true,
              showLunarDates: true,
              showAdjacentMonthDates: false,
              onDateSelected: (date) => selectedDate = date,
              onDateRangeSelected: (start, end) async {
                selectedRange = (start, end);
              },
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('day-cell-2026-4-27')), findsOneWidget);
    expect(find.byKey(const ValueKey('day-number-2026-4-27')), findsNothing);
    expect(find.byKey(const ValueKey('day-number-2026-5-1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('day-cell-2026-4-27')));
    await tester.pump();
    expect(selectedDate, isNull);

    final blankCell = find.byKey(const ValueKey('day-cell-2026-4-30'));
    final blankCenter = tester.getCenter(blankCell);
    final blankClick = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await blankClick.down(blankCenter);
    await blankClick.moveBy(const Offset(8, 3));
    await blankClick.up();
    await tester.pump();
    expect(selectedRange, isNull);

    final rangeDrag = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await rangeDrag.down(
      tester.getCenter(find.byKey(const ValueKey('day-cell-2026-5-1'))),
    );
    await rangeDrag.moveTo(
      tester.getCenter(find.byKey(const ValueKey('day-cell-2026-5-2'))),
    );
    await rangeDrag.moveTo(blankCenter);
    await rangeDrag.up();
    await tester.pump();
    // #1449: the range stops at the last date that is shown.
    expect(selectedRange?.$1, DateTime(2026, 5, 1));
    expect(selectedRange?.$2, DateTime(2026, 5, 2));

    final flag = find.byKey(
      const ValueKey('event-span-month-boundary-2026-4-27'),
    );
    expect(flag, findsOneWidget);
    expect(tester.getSize(flag).width, closeTo(200 - 2 * 3, 1));
    await tester.pump(kDoubleTapTimeout);
  });

  testWidgets('shows adjacent-month dates when enabled', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 4),
              selectedDate: DateTime(2026, 4, 1),
              events: const [],
              weekStartsOnMonday: true,
              showLunarDates: false,
              showAdjacentMonthDates: true,
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('day-number-2026-3-30')), findsOneWidget);
    expect(find.byKey(const ValueKey('day-number-2026-5-3')), findsOneWidget);
  });

  testWidgets('uses the configured holiday color only when enabled', (
    tester,
  ) async {
    const holidayColor = Color(0xff10b981);
    final holidayCategory = EventCategory.holiday.copyWith(
      colorValue: holidayColor.toARGB32(),
    );
    final holiday = CalendarEvent(
      id: 'holiday',
      title: '공휴일',
      startAt: DateTime(2026, 5, 5),
      endAt: DateTime(2026, 5, 6),
      allDay: true,
      category: holidayCategory,
      colorValue: holidayCategory.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
      holiday: true,
    );

    Future<void> pump({
      required bool enabled,
      Brightness brightness = Brightness.light,
      DateTime? selectedDate,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          themeMode: brightness == Brightness.dark
              ? ThemeMode.dark
              : ThemeMode.light,
          home: Scaffold(
            body: SizedBox(
              width: 700,
              height: 420,
              child: CalendarMonthGrid(
                month: DateTime(2026, 5),
                selectedDate: selectedDate ?? DateTime(2026, 5, 4),
                events: [holiday],
                weekStartsOnMonday: true,
                showLunarDates: false,
                holidayBackgroundEnabled: enabled,
                holidayColorValue: holidayCategory.colorValue,
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(enabled: true);
    var cell = tester.widget<Container>(
      find.byKey(const ValueKey('day-cell-2026-5-5')),
    );
    expect(
      (cell.decoration! as BoxDecoration).color,
      holidayColor.withValues(alpha: 0.14),
    );

    await pump(enabled: false);
    cell = tester.widget<Container>(
      find.byKey(const ValueKey('day-cell-2026-5-5')),
    );
    expect((cell.decoration! as BoxDecoration).color, Colors.transparent);

    await pump(enabled: true, brightness: Brightness.dark);
    cell = tester.widget<Container>(
      find.byKey(const ValueKey('day-cell-2026-5-5')),
    );
    expect(
      (cell.decoration! as BoxDecoration).color,
      holidayColor.withValues(alpha: 0.22),
    );

    await pump(
      enabled: true,
      brightness: Brightness.dark,
      selectedDate: DateTime(2026, 5, 5),
    );
    cell = tester.widget<Container>(
      find.byKey(const ValueKey('day-cell-2026-5-5')),
    );
    expect(
      (cell.decoration! as BoxDecoration).color,
      Colors.transparent,
      reason: 'the selected day is outlined instead',
    );
    expect(
      ((cell.decoration! as BoxDecoration).border! as Border).top.color,
      ThemeData.dark().colorScheme.primary,
    );
  });

  testWidgets('keeps month event height while changing title alignment', (
    tester,
  ) async {
    final event = CalendarEvent(
      id: 'alignment',
      title: '정렬 테스트',
      startAt: DateTime(2026, 5, 5),
      endAt: DateTime(2026, 5, 6),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );

    Future<Size> pump({required bool centered}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 700,
              height: 420,
              child: CalendarMonthGrid(
                month: DateTime(2026, 5),
                selectedDate: DateTime(2026, 5, 4),
                events: [event],
                weekStartsOnMonday: true,
                showLunarDates: false,
                centerEventTitles: centered,
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tester.getSize(
        find.byKey(const ValueKey('event-span-alignment-2026-5-4')),
      );
    }

    final leadingSize = await pump(centered: false);
    expect(tester.widget<Text>(find.text('정렬 테스트')).textAlign, TextAlign.start);

    final centeredSize = await pump(centered: true);
    expect(
      tester.widget<Text>(find.text('정렬 테스트')).textAlign,
      TextAlign.center,
    );
    expect(centeredSize.height, leadingSize.height);
  });

  testWidgets('month event lanes follow the selected sort priority', (
    tester,
  ) async {
    const work = EventCategory(id: 'work', label: '업무', colorValue: 0xff2563eb);
    const personal = EventCategory(
      id: 'personal',
      label: '개인',
      colorValue: 0xff10b981,
    );
    final workEvent = CalendarEvent(
      id: 'work-late',
      title: '업무',
      startAt: DateTime(2026, 5, 5, 18),
      endAt: DateTime(2026, 5, 5, 19),
      allDay: false,
      category: work,
      colorValue: work.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );
    final personalEvent = CalendarEvent(
      id: 'personal-early',
      title: '개인',
      startAt: DateTime(2026, 5, 5, 9),
      endAt: DateTime(2026, 5, 5, 10),
      allDay: false,
      category: personal,
      colorValue: personal.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );

    Future<void> pump(CalendarEventSortPriority priority) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 700,
              height: 420,
              child: CalendarMonthGrid(
                month: DateTime(2026, 5),
                selectedDate: DateTime(2026, 5, 4),
                events: [personalEvent, workEvent],
                weekStartsOnMonday: true,
                showLunarDates: false,
                eventSortPriority: priority,
                categoryOrder: const ['work', 'personal'],
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    const workFlag = ValueKey('event-span-work-late-2026-5-4');
    const personalFlag = ValueKey('event-span-personal-early-2026-5-4');

    await pump(CalendarEventSortPriority.category);
    expect(
      tester.getTopLeft(find.byKey(workFlag)).dy,
      lessThan(tester.getTopLeft(find.byKey(personalFlag)).dy),
    );

    await pump(CalendarEventSortPriority.time);
    expect(
      tester.getTopLeft(find.byKey(personalFlag)).dy,
      lessThan(tester.getTopLeft(find.byKey(workFlag)).dy),
    );
  });

  testWidgets('a completed bar slides below open bars that start later', (
    tester,
  ) async {
    CalendarEvent event(String id, int startDay, int endDay) => CalendarEvent(
      id: id,
      title: id,
      startAt: DateTime(2026, 5, startDay),
      endAt: DateTime(2026, 5, endDay),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );
    // Monday to Wednesday, and an open bar starting on Tuesday (#1270).
    final trip = event('trip', 4, 7);
    final exam = event('exam', 5, 6);

    Future<void> pump(CalendarEvent tripState) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 4),
              events: [tripState, exam],
              weekStartsOnMonday: true,
              showLunarDates: false,
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    double top(String id) =>
        tester.getTopLeft(find.byKey(ValueKey('event-span-$id-2026-5-4'))).dy;

    await pump(trip);
    expect(top('trip'), lessThan(top('exam')));

    await pump(trip.copyWith(completed: true));
    await tester.pumpAndSettle();
    expect(top('trip'), greaterThan(top('exam')));

    await pump(trip);
    await tester.pumpAndSettle();
    expect(top('trip'), lessThan(top('exam')));
  });

  testWidgets('month event lanes update to the date-specific manual order', (
    tester,
  ) async {
    final first = CalendarEvent(
      id: 'first',
      title: '첫 번째',
      startAt: DateTime(2026, 5, 5, 9),
      endAt: DateTime(2026, 5, 5, 10),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );
    final second = CalendarEvent(
      id: 'second',
      title: '두 번째',
      startAt: DateTime(2026, 5, 5, 18),
      endAt: DateTime(2026, 5, 5, 19),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );

    Future<void> pump(List<String> manualOrder) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 700,
              height: 420,
              child: CalendarMonthGrid(
                month: DateTime(2026, 5),
                selectedDate: DateTime(2026, 5, 5),
                events: [first, second],
                weekStartsOnMonday: true,
                showLunarDates: false,
                manualEventOrders: {
                  '2026-05-05': CalendarManualEventOrder(
                    eventKeys: manualOrder,
                    updatedAt: DateTime(
                      2026,
                      5,
                      1,
                      manualOrder.first == 'first' ? 1 : 2,
                    ),
                    deviceId: 'test-device',
                  ),
                },
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    const firstFlag = ValueKey('event-span-first-2026-5-4');
    const secondFlag = ValueKey('event-span-second-2026-5-4');

    await pump(const ['first', 'second']);
    expect(
      tester.getTopLeft(find.byKey(firstFlag)).dy,
      lessThan(tester.getTopLeft(find.byKey(secondFlag)).dy),
    );

    await pump(const ['second', 'first']);
    expect(
      tester.getTopLeft(find.byKey(secondFlag)).dy,
      lessThan(tester.getTopLeft(find.byKey(firstFlag)).dy),
    );
  });

  testWidgets('month lanes mix manual order and category order per column', (
    tester,
  ) async {
    const work = EventCategory(id: 'work', label: '업무', colorValue: 0xff2563eb);
    const personal = EventCategory(
      id: 'personal',
      label: '개인',
      colorValue: 0xff10b981,
    );
    CalendarEvent event(
      String id,
      EventCategory category,
      DateTime start,
      DateTime end, {
      bool allDay = false,
    }) => CalendarEvent(
      id: id,
      title: id,
      startAt: start,
      endAt: end,
      allDay: allDay,
      category: category,
      colorValue: category.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );
    final earlyBar = event(
      'early-bar',
      personal,
      DateTime(2026, 5, 4),
      DateTime(2026, 5, 5, 23),
      allDay: true,
    );
    final manual = event(
      'manual',
      personal,
      DateTime(2026, 5, 5, 18),
      DateTime(2026, 5, 5, 19),
    );
    final plainWork = event(
      'plain-work',
      work,
      DateTime(2026, 5, 5, 12),
      DateTime(2026, 5, 5, 13),
    );
    final plainPersonal = event(
      'plain-personal',
      personal,
      DateTime(2026, 5, 5, 8),
      DateTime(2026, 5, 5, 9),
    );
    final orders = {
      '2026-05-05': CalendarManualEventOrder(
        eventKeys: const ['manual'],
        updatedAt: DateTime(2026, 5, 1),
        deviceId: 'test-device',
      ),
    };

    Future<List<String>> laneOrder(
      List<CalendarEvent> input,
      CalendarEventSortPriority priority,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 700,
              height: 600,
              child: CalendarMonthGrid(
                month: DateTime(2026, 5),
                selectedDate: DateTime(2026, 5, 5),
                events: input,
                weekStartsOnMonday: true,
                showLunarDates: false,
                eventSortPriority: priority,
                categoryOrder: const ['work', 'personal'],
                manualEventOrders: orders,
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      double top(String id) =>
          tester.getTopLeft(find.byKey(ValueKey('event-span-$id-2026-5-4'))).dy;
      return [for (final item in input) item.id]
        ..sort((a, b) => top(a).compareTo(top(b)));
    }

    final inputs = [
      [earlyBar, manual, plainWork, plainPersonal],
      [plainPersonal, plainWork, manual, earlyBar],
      [plainWork, earlyBar, plainPersonal, manual],
    ];
    for (final input in inputs) {
      // The earlier-starting bar keeps the top lane, the manual entry comes
      // next, and the rest follow the selected priority.
      expect(await laneOrder(input, CalendarEventSortPriority.category), [
        'early-bar',
        'manual',
        'plain-work',
        'plain-personal',
      ]);
      expect(await laneOrder(input, CalendarEventSortPriority.time), [
        'early-bar',
        'manual',
        'plain-personal',
        'plain-work',
      ]);
    }
  });

  testWidgets('conflicting per-date manual orders give one stable layout', (
    tester,
  ) async {
    CalendarEvent bar(String id, int startDay) => CalendarEvent(
      id: id,
      title: id,
      startAt: DateTime(2026, 5, startDay),
      endAt: DateTime(2026, 5, 6, 23),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );
    final a = bar('bar-a', 4), b = bar('bar-b', 4), c = bar('bar-c', 5);
    // 05-04 says A before B; 05-05 says B, C, A: pairwise reference dates would
    // make A<B, B<C and C<A at once.
    final orders = {
      '2026-05-04': CalendarManualEventOrder(
        eventKeys: const ['bar-a', 'bar-b'],
        updatedAt: DateTime(2026, 5, 1, 1),
        deviceId: 'test-device',
      ),
      '2026-05-05': CalendarManualEventOrder(
        eventKeys: const ['bar-b', 'bar-c', 'bar-a'],
        updatedAt: DateTime(2026, 5, 1, 2),
        deviceId: 'test-device',
      ),
    };

    Future<Map<String, double>> lanes(List<CalendarEvent> input) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 700,
              height: 420,
              child: CalendarMonthGrid(
                month: DateTime(2026, 5),
                selectedDate: DateTime(2026, 5, 5),
                events: input,
                weekStartsOnMonday: true,
                showLunarDates: false,
                manualEventOrders: orders,
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      double top(String id, int day) => tester
          .getTopLeft(find.byKey(ValueKey('event-span-$id-2026-5-$day')))
          .dy;
      return {
        'bar-a': top('bar-a', 4),
        'bar-b': top('bar-b', 4),
        'bar-c': top('bar-c', 4),
      };
    }

    final forward = await lanes([a, b, c]);
    final reversed = await lanes([c, b, a]);
    final shuffled = await lanes([b, c, a]);
    expect(reversed, forward);
    expect(shuffled, forward);
    // Bars starting on the same date follow that date's manual order, and the
    // later-starting bar sits below them.
    expect(forward['bar-a']!, lessThan(forward['bar-b']!));
    expect(forward['bar-b']!, lessThan(forward['bar-c']!));
  });

  testWidgets('uses fixed iPhone-width event capacity in month cells', (
    tester,
  ) async {
    await _expectVisibleEventFlags(
      tester,
      width: 375,
      height: 812,
      expectedVisible: 4,
    );
    await _expectVisibleEventFlags(
      tester,
      width: 430,
      height: 932,
      expectedVisible: 5,
    );
    await _expectVisibleEventFlags(
      tester,
      width: 440,
      height: 956,
      expectedVisible: 6,
    );
  });

  // At 1280x950 a month cell fits five event lanes above a footer line
  // (+N and weather) and six when that line stays empty.
  Future<void> pumpWideMonth(
    WidgetTester tester,
    List<CalendarEvent> events,
  ) async {
    tester.view.physicalSize = const Size(1280, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1280,
            height: 950,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 4),
              events: events,
              weekStartsOnMonday: true,
              showLunarDates: true,
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
  }

  CalendarEvent footerEvent(String id, DateTime start, DateTime end) =>
      CalendarEvent(
        id: id,
        title: id,
        startAt: start,
        endAt: end,
        allDay: end.difference(start).inHours >= 24,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: DateTime(2026, 5, 1),
        updatedAt: DateTime(2026, 5, 1),
      );
  CalendarEvent footerTimed(String id, int day, int hour) => footerEvent(
    id,
    DateTime(2026, 5, day, hour),
    DateTime(2026, 5, day, hour + 1),
  );

  testWidgets('uses the footer line for events only in cells without +N', (
    tester,
  ) async {
    await pumpWideMonth(tester, [
      for (var i = 0; i < 8; i++) footerTimed('busy-$i', 4, 8 + i),
      for (var i = 0; i < 6; i++) footerTimed('free-$i', 5, 8 + i),
    ]);

    // 5/4 overflows and keeps its footer line for +N; 5/5 uses it.
    expect(
      find.byKey(const ValueKey('event-span-busy-4-2026-5-4')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('event-span-busy-5-2026-5-4')),
      findsNothing,
    );
    expect(find.text('+3'), findsOneWidget);
    final footerFlag = find.byKey(const ValueKey('event-span-free-5-2026-5-4'));
    expect(footerFlag, findsOneWidget);
    expect(
      tester.getTopLeft(footerFlag).dy,
      greaterThanOrEqualTo(
        tester
            .getBottomLeft(
              find.byKey(const ValueKey('event-span-busy-4-2026-5-4')),
            )
            .dy,
      ),
    );
  });

  testWidgets('moves a footer-line bar that meets +N into +N on each day', (
    tester,
  ) async {
    // Five bars fill lanes 0-4 from 5/4 to 5/7, so the 5/7-5/8 bar lands on
    // the footer line. 5/8 overflows, so that bar joins +N on both days.
    await pumpWideMonth(tester, [
      for (var i = 0; i < 5; i++)
        footerEvent('top-$i', DateTime(2026, 5, 4), DateTime(2026, 5, 8)),
      footerEvent('footer-bar', DateTime(2026, 5, 7), DateTime(2026, 5, 9)),
      for (var i = 0; i < 7; i++) footerTimed('busy-$i', 8, 8 + i),
    ]);

    expect(
      find.byKey(const ValueKey('event-span-footer-bar-2026-5-4')),
      findsNothing,
    );
    // 5/7: the bar. 5/8: the bar, busy-5 and busy-6.
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('+3'), findsOneWidget);
    expect(
      tester.getCenter(find.text('+1')).dx,
      lessThan(tester.getCenter(find.text('+3')).dx),
    );
  });

  testWidgets('shows three event rows in a compact macOS month area', (
    tester,
  ) async {
    await _expectVisibleEventFlags(
      tester,
      width: 800,
      height: 570,
      expectedVisible: 3,
    );
  });

  testWidgets('does not reserve an empty sixth row for a five-week month', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 570,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 1),
              events: const [],
              weekStartsOnMonday: true,
              showLunarDates: false,
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );

    expect(_dayNumberKey(DateTime(2026, 5, 31)), findsOneWidget);
    expect(_dayNumberKey(DateTime(2026, 6, 1)), findsNothing);
  });

  testWidgets('rounds each visible cross-month range segment', (tester) async {
    Future<BoxDecoration> pumpRangeMonth(DateTime month) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 700,
              height: 420,
              child: CalendarMonthGrid(
                month: month,
                selectedDate: month,
                events: const [],
                weekStartsOnMonday: true,
                showLunarDates: false,
                showAdjacentMonthDates: false,
                continuous: true,
                externalRangeStart: DateTime(2026, 8, 31),
                externalRangeEnd: DateTime(2026, 9, 2),
                enableRangeGestures: false,
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );

      final highlight = find.byKey(const ValueKey('selected-range-2026-8-31'));
      expect(highlight, findsOneWidget);
      return tester.widget<DecoratedBox>(highlight).decoration as BoxDecoration;
    }

    final augustDecoration = await pumpRangeMonth(DateTime(2026, 8));
    expect(augustDecoration.borderRadius, BorderRadius.circular(8));

    final septemberDecoration = await pumpRangeMonth(DateTime(2026, 9));
    expect(septemberDecoration.borderRadius, BorderRadius.circular(8));
  });

  testWidgets('selects a date range with a primary mouse drag', (tester) async {
    final now = DateTime(2026, 5, 1);
    final holiday = CalendarEvent(
      id: 'holiday',
      title: '공휴일',
      startAt: DateTime(2026, 5, 6),
      endAt: DateTime(2026, 5, 7),
      allDay: true,
      category: EventCategory.holiday,
      colorValue: EventCategory.holiday.colorValue,
      createdAt: now,
      updatedAt: now,
      readOnly: true,
      systemEvent: true,
      holiday: true,
    );
    DateTime? selectedStart;
    DateTime? selectedEnd;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 1),
              events: [holiday],
              weekStartsOnMonday: true,
              showLunarDates: false,
              onDateSelected: (_) {},
              onDateRangeSelected: (start, end) async {
                selectedStart = start;
                selectedEnd = end;
              },
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(_dayNumberKey(DateTime(2026, 5, 4))),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await gesture.moveTo(tester.getCenter(_dayNumberKey(DateTime(2026, 5, 8))));
    await tester.pump();

    final rangeHighlight = find.byKey(
      const ValueKey('selected-range-2026-5-4'),
    );
    expect(rangeHighlight, findsOneWidget);
    expect(tester.getSize(rangeHighlight).width, greaterThan(400));
    final holidayCell = tester.widget<Container>(
      find.byKey(const ValueKey('day-cell-2026-5-6')),
    );
    final holidayCellDecoration = holidayCell.decoration! as BoxDecoration;
    expect(holidayCellDecoration.color, Colors.transparent);

    await gesture.up();
    await tester.pump();

    expect(selectedStart, DateTime(2026, 5, 4));
    expect(selectedEnd, DateTime(2026, 5, 8));
  });

  testWidgets('selects a date with a stationary mouse click', (tester) async {
    DateTime? selectedDate;
    final targetDate = DateTime(2026, 5, 12);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 1),
              events: const [],
              weekStartsOnMonday: true,
              showLunarDates: false,
              onDateSelected: (date) => selectedDate = date,
              onDateRangeSelected: (_, _) async {},
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(_dayNumberKey(targetDate)),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await gesture.up();
    await tester.pump();

    expect(selectedDate, targetDate);
  });

  testWidgets('selects a date with a touch tap', (tester) async {
    DateTime? selectedDate;
    final targetDate = DateTime(2026, 5, 12);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 1),
              events: const [],
              weekStartsOnMonday: true,
              showLunarDates: false,
              onDateSelected: (date) => selectedDate = date,
              onDateRangeSelected: (_, _) async {},
            ),
          ),
        ),
      ),
    );

    await tester.tap(_dayNumberKey(targetDate));
    await tester.pump();

    expect(selectedDate, targetDate);
  });

  testWidgets('tapping a multi-day event selects the date under the pointer', (
    tester,
  ) async {
    final event = CalendarEvent(
      id: 'tap-event',
      title: '연속 일정',
      startAt: DateTime(2026, 5, 4),
      endAt: DateTime(2026, 5, 7),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );
    DateTime? selectedDate;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 1),
              events: [event],
              weekStartsOnMonday: true,
              showLunarDates: false,
              onDateSelected: (date) => selectedDate = date,
              onEventDropped: (_, _, _) async {},
            ),
          ),
        ),
      ),
    );

    final flag = find.byKey(const ValueKey('event-span-tap-event-2026-5-4'));
    final rect = tester.getRect(flag);
    await tester.tapAt(Offset(rect.left + rect.width * 5 / 6, rect.center.dy));
    await tester.pump(kDoubleTapTimeout);

    expect(selectedDate, DateTime(2026, 5, 6));
  });

  testWidgets('long-press dragging an event drops it on another date', (
    tester,
  ) async {
    final event = CalendarEvent(
      id: 'drag-event',
      title: '이동할 일정',
      startAt: DateTime(2026, 5, 4, 9),
      endAt: DateTime(2026, 5, 4, 10),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );
    CalendarEvent? droppedEvent;
    DateTime? droppedDate;
    int? droppedIndex;
    final dragStates = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 4),
              events: [event],
              weekStartsOnMonday: true,
              showLunarDates: false,
              onDateSelected: (_) {},
              onEventDropped: (drag, date, index) async {
                droppedEvent = drag.event;
                droppedDate = date;
                droppedIndex = index;
              },
              onEventDragStateChanged: dragStates.add,
            ),
          ),
        ),
      ),
    );

    final flag = find.byKey(const ValueKey('event-span-drag-event-2026-5-4'));
    final target = _dayNumberKey(DateTime(2026, 5, 6));
    final sourceTitleColor = tester
        .widget<Text>(find.textContaining('이동할 일정'))
        .style
        ?.color;
    final gesture = await tester.startGesture(
      tester.getCenter(flag),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 360));

    final feedback = find.byKey(
      const ValueKey('calendar-event-drag-feedback-drag-event'),
    );
    expect(feedback, findsOneWidget);
    final feedbackTitle = find.descendant(
      of: feedback,
      matching: find.textContaining('이동할 일정'),
    );
    expect(feedbackTitle, findsOneWidget);
    expect(
      tester.widget<Material>(feedback).color,
      isNot(Color(event.colorValue)),
    );
    expect(tester.widget<Text>(feedbackTitle).style?.color, sourceTitleColor);

    await gesture.moveTo(tester.getCenter(target) + const Offset(0, 35));
    await tester.pump(const Duration(milliseconds: 150));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(droppedEvent?.id, 'drag-event');
    expect(droppedDate, DateTime(2026, 5, 6));
    expect(droppedIndex, isNotNull);
    expect(dragStates, containsAllInOrder([true, false]));
  });

  testWidgets('month drag opens an insertion lane before the drop', (
    tester,
  ) async {
    CalendarEvent event(String id, int hour) => CalendarEvent(
      id: id,
      title: id,
      startAt: DateTime(2026, 5, 4, hour),
      endAt: DateTime(2026, 5, 4, hour + 1),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );
    final first = event('first-lane', 9);
    final second = event('second-lane', 10);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 4),
              events: [first, second],
              weekStartsOnMonday: true,
              showLunarDates: false,
              onDateSelected: (_) {},
              onEventDropped: (_, _, _) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const firstFlag = ValueKey('event-span-first-lane-2026-5-4');
    const secondFlag = ValueKey('event-span-second-lane-2026-5-4');
    final firstTop = tester.getTopLeft(find.byKey(firstFlag)).dy;
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(secondFlag)),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 360));
    await gesture.moveTo(tester.getCenter(find.byKey(firstFlag)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(
      find.byKey(const ValueKey('event-span-second-lane-2026-5-4-preview')),
      findsOneWidget,
    );
    final previewOpacity = tester.widget<AnimatedOpacity>(
      find.descendant(
        of: find.byKey(
          const ValueKey('event-span-second-lane-2026-5-4-preview'),
        ),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(previewOpacity.opacity, 0);
    final previewTop = tester
        .getTopLeft(
          find.byKey(const ValueKey('event-span-second-lane-2026-5-4-preview')),
        )
        .dy;
    expect(
      tester.getTopLeft(find.byKey(firstFlag)).dy,
      allOf(greaterThan(firstTop + 10), greaterThan(previewTop)),
    );

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('external event drag enables the month date drop targets', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 420,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 4),
              events: const [],
              weekStartsOnMonday: true,
              showLunarDates: false,
              externalEventDragActive: true,
              externalEventDragInteractionActive: true,
              onDateSelected: (_) {},
              onEventDropped: (_, _, _) async {},
            ),
          ),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey('event-drop-target-2026-5-6')),
      findsOneWidget,
    );
  });

  testWidgets(
    'accepted iOS month drag releases input while its save is pending',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final event = CalendarEvent(
        id: 'pending-month-drag',
        title: '저장 중 일정',
        startAt: DateTime(2026, 5, 4, 9),
        endAt: DateTime(2026, 5, 4, 10),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: DateTime(2026, 5, 1),
        updatedAt: DateTime(2026, 5, 1),
      );
      final saveCompleter = Completer<void>();
      final visualStates = <bool>[];
      final interactionStates = <bool>[];
      DateTime? selectedDate;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 720,
              child: CalendarMonthGrid(
                month: DateTime(2026, 5),
                selectedDate: DateTime(2026, 5, 4),
                events: [event],
                weekStartsOnMonday: true,
                showLunarDates: false,
                onDateSelected: (date) => selectedDate = date,
                onEventDropped: (_, _, _) => saveCompleter.future,
                onEventDragStateChanged: visualStates.add,
                onEventDragInteractionStateChanged: interactionStates.add,
              ),
            ),
          ),
        ),
      );

      final source = find.byKey(
        const ValueKey('event-span-pending-month-drag-2026-5-4'),
      );
      final target = _dayNumberKey(DateTime(2026, 5, 6));
      final gesture = await tester.startGesture(tester.getCenter(source));
      await tester.pump(const Duration(milliseconds: 360));
      await gesture.moveTo(tester.getCenter(target) + const Offset(0, 35));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 220));

      expect(interactionStates, [true, false]);
      expect(visualStates, [true]);
      expect(
        find.byKey(const ValueKey('event-drop-target-2026-5-6')),
        findsNothing,
      );
      final acceptedPreview = find.byKey(
        const ValueKey('event-span-pending-month-drag-2026-5-4-preview'),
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

      await tester.tap(target);
      await tester.pump();
      expect(selectedDate, DateTime(2026, 5, 6));

      saveCompleter.complete();
      await tester.pumpAndSettle();
      expect(visualStates, [true, false]);
      expect(acceptedPreview, findsNothing);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  for (final saveFails in [false, true]) {
    testWidgets('removing the month grid while an accepted drop saves is safe '
        '(save ${saveFails ? "fails" : "succeeds"})', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final event = CalendarEvent(
        id: 'removed-month-drag',
        title: '저장 중 제거',
        startAt: DateTime(2026, 5, 4, 9),
        endAt: DateTime(2026, 5, 4, 10),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: DateTime(2026, 5, 1),
        updatedAt: DateTime(2026, 5, 1),
      );
      final saveCompleter = Completer<void>();
      var saves = 0;
      final visualStates = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 720,
              child: CalendarMonthGrid(
                month: DateTime(2026, 5),
                selectedDate: DateTime(2026, 5, 4),
                events: [event],
                weekStartsOnMonday: true,
                showLunarDates: false,
                onDateSelected: (_) {},
                onEventDropped: (_, _, _) {
                  saves += 1;
                  return saveCompleter.future;
                },
                onEventDragStateChanged: visualStates.add,
              ),
            ),
          ),
        ),
      );
      final source = find.byKey(
        const ValueKey('event-span-removed-month-drag-2026-5-4'),
      );
      final target = _dayNumberKey(DateTime(2026, 5, 6));
      final gesture = await tester.startGesture(tester.getCenter(source));
      await tester.pump(const Duration(milliseconds: 360));
      await gesture.moveTo(tester.getCenter(target) + const Offset(0, 35));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 220));
      expect(saves, 1);

      // The grid goes away before the pending save finishes.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      if (saveFails) {
        saveCompleter.completeError(StateError('save failed'));
      } else {
        saveCompleter.complete();
      }
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(tester.takeException(), isNull);
      expect(visualStates.last, isFalse);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  test('defines the requested full-app text scale choices', () {
    expect(AppTextSize.basic.scale, 0.8);
    expect(AppTextSize.large.scale, 1.0);
  });

  testWidgets('overnight timed event follows the next-day display setting', (
    tester,
  ) async {
    final now = DateTime(2026, 10, 1);
    final event = CalendarEvent(
      id: 'night',
      title: '야간 작업',
      startAt: DateTime(2026, 10, 29, 22),
      endAt: DateTime(2026, 10, 30, 2),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: now,
      updatedAt: now,
    );
    Future<double> flagWidth(bool showOvernight) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 700,
              height: 420,
              child: CalendarMonthGrid(
                month: DateTime(2026, 10),
                selectedDate: DateTime(2026, 10, 29),
                events: [
                  event.copyWith(showOvernightOnFollowingDays: showOvernight),
                ],
                weekStartsOnMonday: true,
                showLunarDates: false,
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      final flag = find.byKey(const ValueKey('event-span-night-2026-10-26'));
      expect(flag, findsOneWidget);
      return tester.getSize(flag).width;
    }

    final onWidth = await flagWidth(true);
    // Toggling on the same grid must rebuild the cached week segments.
    final offWidth = await flagWidth(false);
    expect(offWidth, lessThan(onWidth * 0.7));
    expect(await flagWidth(true), onWidth);
  });
}

DateTime _weekStart(DateTime day) {
  return DateTime(
    day.year,
    day.month,
    day.day,
  ).subtract(Duration(days: day.weekday - DateTime.monday));
}

Finder _dayNumberKey(DateTime day) {
  return find.byKey(ValueKey('day-number-${day.year}-${day.month}-${day.day}'));
}

Future<void> _expectVisibleEventFlags(
  WidgetTester tester, {
  required double width,
  required double height,
  required int expectedVisible,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final now = DateTime(2026, 5, 1);
  final events = List.generate(
    7,
    (index) => CalendarEvent(
      id: 'density-$index',
      title: '일정 ${index + 1}',
      startAt: DateTime(2026, 5, 4, 9 + index),
      endAt: DateTime(2026, 5, 4, 10 + index),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: now,
      updatedAt: now,
    ),
  );

  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, height)),
        child: Scaffold(
          body: SizedBox(
            width: width,
            height: height,
            child: CalendarMonthGrid(
              month: DateTime(2026, 5),
              selectedDate: DateTime(2026, 5, 4),
              events: events,
              weekStartsOnMonday: true,
              showLunarDates: true,
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    ),
  );

  for (var index = 0; index < expectedVisible; index++) {
    expect(
      find.byKey(ValueKey('event-span-density-$index-2026-5-4')),
      findsOneWidget,
      reason: '$width px should show event lane ${index + 1}.',
    );
  }
  expect(
    find.byKey(ValueKey('event-span-density-$expectedVisible-2026-5-4')),
    findsNothing,
    reason: '$width px should overflow after $expectedVisible visible events.',
  );
  final lastVisibleFlag = find.byKey(
    ValueKey('event-span-density-${expectedVisible - 1}-2026-5-4'),
  );
  final overflowLabel = find.text('+${events.length - expectedVisible}');
  expect(overflowLabel, findsOneWidget);
  expect(
    tester.getTopLeft(overflowLabel).dy,
    greaterThanOrEqualTo(tester.getBottomLeft(lastVisibleFlag).dy),
    reason: '$width px overflow label should not overlap visible events.',
  );
}

double _contrast(Color first, Color second) {
  final a = first.computeLuminance() + 0.05;
  final b = second.computeLuminance() + 0.05;
  return a >= b ? a / b : b / a;
}
