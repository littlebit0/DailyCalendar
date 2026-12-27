import 'dart:io';

import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/calendar/widgets/schedule_timeline_view.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// Issue #1492. CI runs this under zones whose daylight saving starts at
/// midnight, where 00:00 does not exist once a year. Elsewhere it guards the
/// same local-midnight contract. The dates are Santiago's.
const _midnightZones = {
  'America/Santiago',
  'Africa/Cairo',
  'America/Havana',
  'Asia/Beirut',
};

CalendarEvent _event(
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
  createdAt: start,
  updatedAt: start,
);

void main() {
  setUpAll(initializeDateFormatting);

  final days = [
    for (
      var day = DateTime.utc(2024);
      day.year < 2028;
      day = day.add(const Duration(days: 1))
    )
      day,
  ];

  test('the zone under test really skips midnight', () {
    final skipped = days
        .where((day) => DateTime(day.year, day.month, day.day).hour != 0)
        .length;
    if (_midnightZones.contains(Platform.environment['TZ'])) {
      expect(skipped, greaterThanOrEqualTo(3));
    }
  });

  test('every day, week and month ends where the next one starts', () {
    for (final day in days) {
      final date = DateTime(day.year, day.month, day.day);
      final range = calendarDayRangeForTesting(date);
      expect(range.start, date);
      expect(range.end, DateTime(day.year, day.month, day.day + 1));

      for (final monday in [true, false]) {
        final leading = monday ? day.weekday - 1 : day.weekday % 7;
        final week = calendarWeekRangeForTesting(date, monday);
        final first = day.day - leading;
        expect(week.start, DateTime(day.year, day.month, first));
        expect(week.end, DateTime(day.year, day.month, first + 7));
      }
    }
  });

  final sunday = DateTime(2026, 9, 6);
  final monday = DateTime(2026, 9, 7);
  final allDay = _event('all-day', monday, DateTime(2026, 9, 8), allDay: true);
  final early = _event(
    'early',
    DateTime(2026, 9, 7, 0, 30),
    DateTime(2026, 9, 7, 2),
  );

  test('the day with no midnight does not show the next day', () {
    final events = [allDay, early];
    expect(calendarEventsForDayForTesting(events, sunday), isEmpty);
    expect(timelineSegmentMinutesForDate(events, sunday), isEmpty);

    expect(calendarEventsForDayForTesting(events, monday), events);
    final segment = timelineSegmentMinutesForDate(events, monday).single;
    expect((segment.startMinute, segment.endMinute), (30, 120));
  });

  test('the week chosen from that day keeps its first early event', () {
    final event = _event(
      'monday-night',
      DateTime(2026, 8, 31, 0, 10),
      DateTime(2026, 8, 31, 0, 50),
    );
    final week = calendarWeekRangeForTesting(sunday, true);
    expect(event.overlaps(week.start, week.end), isTrue);
  });

  test('moving an event still keeps its time of day', () {
    expect(shiftCalendarDateByDays(DateTime(2026, 9, 5, 1), 2).hour, 1);
    final moved = shiftCalendarEventToDate(early, DateTime(2026, 9, 9));
    expect(moved.startAt, DateTime(2026, 9, 9, 0, 30));
    expect(moved.endAt, DateTime(2026, 9, 9, 2));
  });

  test('the Lock Screen widget stops showing an event at midnight (#1421)', () {
    final settings = AppSettings(language: AppLanguage.korean);
    for (final day in days) {
      final date = DateTime(day.year, day.month, day.day);
      final next = DateTime(day.year, day.month, day.day + 1);
      final snapshot = CalendarWidgetSnapshotBuilder.build(
        now: date,
        settings: settings,
        gridStart: date,
        monthEvents: [_event('all-day', date, next, allDay: true)],
        allEvents: const [],
      );
      final event = (snapshot['scheduleEvents'] as List).cast<Map>().single;
      expect(
        event['displayEndAt'],
        next.millisecondsSinceEpoch,
        reason: '$date',
      );
    }
  });
}
