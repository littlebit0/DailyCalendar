import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/calendar/calendar_event_span.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../events/domain/calendar_event.dart';

// Local calendar-day bounds stay at midnight on DST days (23h/25h days).
CalendarRange calendarMonthRange(DateTime month, bool weekStartsOnMonday) {
  final first = DateTime(month.year, month.month);
  final leadingDays = weekStartsOnMonday
      ? first.weekday - 1
      : first.weekday % 7;
  final gridStart = calendarDayAfter(first, -leadingDays);
  return CalendarRange(gridStart, calendarDayAfter(gridStart, 42));
}

CalendarRange calendarWeekRange(DateTime date, bool weekStartsOnMonday) {
  final day = DateTime(date.year, date.month, date.day);
  final leadingDays = weekStartsOnMonday ? day.weekday - 1 : day.weekday % 7;
  final start = calendarDayAfter(day, -leadingDays);
  return CalendarRange(start, calendarDayAfter(start, 7));
}

CalendarRange calendarDayRange(DateTime date) {
  final start = DateTime(date.year, date.month, date.day);
  return CalendarRange(start, calendarDayAfter(start, 1));
}

List<DateTime> calendarDaysIn(CalendarRange range) => [
  for (
    var day = range.start;
    day.isBefore(range.end);
    day = calendarDayAfter(day, 1)
  )
    day,
];

/// [allOverlapping] ignores each event's following-day choice, for schedule
/// timelines that always place the real interval.
List<CalendarEvent> calendarEventsForDay(
  List<CalendarEvent> events,
  DateTime date, {
  bool allOverlapping = false,
}) {
  final start = DateTime(date.year, date.month, date.day);
  final end = calendarDayAfter(start, 1);
  return events
      .where(
        (event) => allOverlapping
            ? event.overlaps(start, end)
            : calendarEventListedOnDay(event, start, end),
      )
      .toList();
}

List<CalendarEvent> orderedCalendarEventsForDay(
  List<CalendarEvent> events,
  DateTime date, {
  required CalendarEventSortPriority priority,
  required List<String> categoryOrder,
  required Map<String, CalendarManualEventOrder> manualEventOrders,
}) {
  return sortedCalendarEvents(
    calendarEventsForDay(events, date),
    priority: priority,
    categoryOrder: categoryOrder,
    manualOrder:
        manualEventOrders[calendarDateKey(date)]?.eventKeys ?? const <String>[],
  );
}

bool isSameCalendarDay(DateTime a, DateTime b) {
  return a.year == b.year && a.month == b.month && a.day == b.day;
}

bool isSameCalendarEvent(CalendarEvent first, CalendarEvent second) {
  return calendarEventOrderKey(first) == calendarEventOrderKey(second);
}

DateTime calendarDateOnly(DateTime date) {
  return DateTime(date.year, date.month, date.day);
}
