import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/features/events/data/recurrence_expander.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import '../../support/calendar_page_harness.dart';

/// #1367: a series is found at its next occurrence, not at its old start.
void main() {
  CalendarEvent series(
    DateTime start,
    RecurrenceRule rule, {
    String id = 's',
  }) => pageEvent(id, start).copyWith(recurrence: rule);

  group('atNextOccurrence', () {
    final now = DateTime(2026, 12, 23, 15);
    CalendarEvent at(CalendarEvent event) =>
        RecurrenceExpander().atNextOccurrence(event, now);
    const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
    // A Monday.
    final start = DateTime(2024, 1, 8, 9);

    test('an open series moves to the next date', () {
      final found = at(series(start, weekly));
      expect(found.startAt, DateTime(2026, 12, 28, 9));
      expect(found.endAt, DateTime(2026, 12, 28, 10));
      // Still the series, so a double tap does not complete one date (#880).
      expect(found.occurrenceId, isNull);
    });

    test('today counts even after its time has passed', () {
      expect(
        at(series(DateTime(2024, 1, 10, 9), weekly)).startAt,
        DateTime(2026, 12, 23, 9),
      );
    });

    test('a series that has not started keeps its first date', () {
      final first = DateTime(2027, 3, 1, 9);
      expect(at(series(first, weekly)).startAt, first);
    });

    test('deleted and moved dates are skipped', () {
      expect(
        at(
          series(
            start,
            weekly.copyWith(
              excludedDates: [DateTime(2026, 12, 28), DateTime(2027, 1, 4)],
            ),
          ),
        ).startAt,
        DateTime(2027, 1, 11, 9),
      );
    });

    test('an ended series uses its last remaining date', () {
      expect(
        at(series(start, weekly.copyWith(until: DateTime(2024, 3, 1)))).startAt,
        DateTime(2024, 2, 26, 9),
      );
      expect(
        at(
          series(
            start,
            weekly.copyWith(
              count: 10,
              excludedDates: [DateTime(2024, 3, 11), DateTime(2024, 3, 4)],
            ),
          ),
        ).startAt,
        DateTime(2024, 2, 26, 9),
      );
      // The end is still ahead, but every date left was deleted.
      expect(
        at(
          series(
            start,
            weekly.copyWith(
              until: DateTime(2026, 12, 31),
              excludedDates: [DateTime(2026, 12, 28)],
            ),
          ),
        ).startAt,
        DateTime(2026, 12, 21, 9),
      );
    });

    test('rare and detailed rules are found', () {
      expect(
        at(
          series(
            DateTime(2024, 2, 29, 9),
            const RecurrenceRule(
              frequency: RecurrenceFrequency.yearly,
              interval: 4,
            ),
          ),
        ).startAt,
        DateTime(2028, 2, 29, 9),
      );
      expect(
        at(
          series(
            start,
            const RecurrenceRule(
              frequency: RecurrenceFrequency.weekly,
              byDay: ['MO', 'TH'],
            ),
          ),
        ).startAt,
        DateTime(2026, 12, 24, 9),
      );
    });

    test('a series without any date left stays as stored', () {
      expect(
        at(
          series(start, weekly.copyWith(count: 1, excludedDates: [start])),
        ).startAt,
        start,
      );
    });

    test('a single event is unchanged', () {
      final event = pageEvent('one', DateTime(2025, 3, 1, 9));
      expect(at(event), same(event));
    });
  });

  testWidgets('results show, sort by and open the next occurrence', (
    tester,
  ) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 9);
    final next = shiftCalendarDateByDays(today, 3);
    final page = await CalendarPageHarness.pump(
      tester,
      size: const Size(1440, 900),
      platform: TargetPlatform.macOS,
      events: [
        // A weekly series that began 104 weeks before its next date.
        series(
          shiftCalendarDateByDays(next, -7 * 104),
          const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
          id: '회의 반복',
        ),
        pageEvent('회의 하나', shiftCalendarDateByDays(today, -90)),
      ],
    );
    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();
    final field = find.widgetWithIcon(TextField, Icons.search_rounded).first;
    await tester.enterText(field, '회의');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    String label(DateTime date) =>
        '${DateFormat.yMMMMd('ko').format(date)}  09:00';
    final recurring = find.text(label(next));
    final single = find.text(label(shiftCalendarDateByDays(today, -90)));
    expect(recurring, findsOneWidget);
    expect(single, findsOneWidget);
    expect(
      tester.getTopLeft(recurring).dy,
      lessThan(tester.getTopLeft(single).dy),
    );

    await tester.tap(recurring);
    // The tile waits for a second tap.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(
      page.container.read(selectedDateProvider),
      DateTime(next.year, next.month, next.day),
    );
    expect(
      page.container.read(visibleMonthProvider),
      DateTime(next.year, next.month),
    );
    await CalendarPageHarness.dispose(tester);
  });
}
