import 'dart:ui' show Offset;

import '../../features/events/data/recurrence_expander.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/recurrence_rule.dart';
import 'calendar_event_span.dart';

typedef CalendarEventDropCallback =
    Future<void> Function(
      CalendarEventDragPayload drag,
      DateTime targetDate,
      int targetIndex,
    );

typedef CalendarEventTimeDropCallback =
    Future<void> Function(CalendarEvent event, DateTime targetStart);

enum CalendarEventDragOrigin { calendar, sidebar }

class CalendarEventDragPayload {
  CalendarEventDragPayload(
    this.event, {
    this.origin = CalendarEventDragOrigin.calendar,
    this.sourceStartOffset = Duration.zero,
    DateTime? grabbedDate,
  }) : grabbedDate = grabbedDate ?? event.startAt;

  final CalendarEvent event;
  final CalendarEventDragOrigin origin;

  /// Wall-clock time from [event]'s start to the top of the dragged block.
  /// Non-zero only for a block clipped at midnight.
  final Duration sourceStartOffset;

  /// Pointer position inside the dragged block when the drag started.
  Offset? grabOffset;

  /// Day the drag started on. A multi-day event can be grabbed on any of its
  /// days, so the move is measured from here, not from the event's start.
  DateTime grabbedDate;

  /// The date [event] starts on once dropped on [targetDate].
  DateTime startDateFor(DateTime targetDate) => shiftCalendarDateByDays(
    DateTime(event.startAt.year, event.startAt.month, event.startAt.day),
    calendarDayDifference(targetDate, grabbedDate),
  );
}

const calendarEventAppendIndex = 1 << 30;

bool calendarEventCanMove(CalendarEvent event) {
  return !event.readOnly &&
      !event.systemEvent &&
      !event.holiday &&
      event.lms == null;
}

/// Whether [event] may be dropped on [targetDate]. LMS, holiday and
/// lecture-mode rows keep their date and time, but can still be reordered
/// within a day they are listed on.
bool calendarEventCanDropOnDate(CalendarEvent event, DateTime targetDate) {
  if (calendarEventCanMove(event)) return true;
  final dayStart = DateTime(targetDate.year, targetDate.month, targetDate.day);
  return calendarEventListedOnDay(
    event,
    dayStart,
    shiftCalendarDateByDays(dayStart, 1),
  );
}

CalendarEvent shiftCalendarEventToDate(
  CalendarEvent event,
  DateTime targetDate,
) {
  final normalizedTarget = DateTime(
    targetDate.year,
    targetDate.month,
    targetDate.day,
  );
  final start = event.startAt;
  final shiftedStart = event.allDay
      ? normalizedTarget
      : DateTime(
          normalizedTarget.year,
          normalizedTarget.month,
          normalizedTarget.day,
          start.hour,
          start.minute,
          start.second,
          start.millisecond,
          start.microsecond,
        );
  return event.copyWith(
    startAt: shiftedStart,
    endAt: calendarEventEndForStart(event, shiftedStart),
  );
}

/// Where [event] ends once it starts at [start].
///
/// An all-day event keeps its length in calendar days: a day of 23 or 25
/// hours (daylight saving) is still one day. A timed event keeps its elapsed
/// duration.
DateTime calendarEventEndForStart(CalendarEvent event, DateTime start) =>
    event.allDay
    ? shiftCalendarDateByDays(
        event.endAt,
        calendarDayDifference(start, event.startAt),
      )
    : start.add(event.duration);

CalendarEvent shiftCalendarEventToStart(
  CalendarEvent event,
  DateTime targetStart,
) {
  if (event.allDay) {
    return shiftCalendarEventToDate(event, targetStart);
  }
  return event.copyWith(
    startAt: targetStart,
    endAt: targetStart.add(event.duration),
  );
}

int calendarDayDifference(DateTime target, DateTime source) {
  final targetDate = DateTime.utc(target.year, target.month, target.day);
  final sourceDate = DateTime.utc(source.year, source.month, source.day);
  return targetDate.difference(sourceDate).inDays;
}

/// The start of the day [days] after the day of [value], for the edges of days,
/// weeks and months. [shiftCalendarDateByDays] keeps the time of day instead,
/// so from a day whose 00:00 daylight saving skips it returns 01:00.
DateTime calendarDayAfter(DateTime value, int days) =>
    DateTime(value.year, value.month, value.day + days);

DateTime shiftCalendarDateByDays(DateTime value, int days) {
  return DateTime(
    value.year,
    value.month,
    value.day + days,
    value.hour,
    value.minute,
    value.second,
    value.millisecond,
    value.microsecond,
  );
}

/// Weekday/position conditions after the series moves by [days].
///
/// Weekly and daily weekday lists rotate with the move. Month positions and
/// month days only make sense relative to the old date, so a moved series goes
/// back to repeating on its new date.
RecurrenceRule _withShiftedDetails(
  RecurrenceRule target,
  RecurrenceRule rule,
  int days,
) {
  if (!rule.hasDetails) return target;
  if (days == 0) {
    return target.copyWith(
      byDay: rule.byDay,
      byMonthDay: rule.byMonthDay,
      byMonth: rule.byMonth,
      bySetPos: rule.bySetPos,
      weekStart: rule.weekStart,
    );
  }
  final weekdayRule =
      rule.frequency == RecurrenceFrequency.weekly ||
      rule.frequency == RecurrenceFrequency.daily;
  if (!weekdayRule) return target;
  const codes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
  final rotated = <String>[];
  for (final token in rule.byDay) {
    final index = codes.indexOf(token.replaceAll(RegExp(r'[^A-Z]'), ''));
    if (index != -1) rotated.add(codes[(index + days) % 7]);
  }
  return target.copyWith(
    byDay: rotated,
    byMonth: rule.frequency == RecurrenceFrequency.daily
        ? rule.byMonth
        : const [],
    weekStart: rule.frequency == RecurrenceFrequency.weekly
        ? _rotatedWeekday(rule.weekStart, days)
        : null,
  );
}

int? _rotatedWeekday(int? weekday, int days) =>
    weekday == null ? null : (weekday - 1 + days) % 7 + 1;

/// Shifts every date of [rule] by [days]. Monthly and yearly series need their
/// start as well: use [recurrenceRuleForMovedSeries].
RecurrenceRule shiftRecurrenceRuleByDays(RecurrenceRule rule, int days) {
  return _withShiftedDetails(
    RecurrenceRule(
      frequency: rule.frequency,
      interval: rule.interval,
      until: rule.until == null
          ? null
          : shiftCalendarDateByDays(rule.until!, days),
      count: rule.count,
      anchorDay: days == 0 ? rule.anchorDay : null,
      excludedDates: rule.excludedDates
          .map((date) => shiftCalendarDateByDays(date, days))
          .toList(growable: false),
    ),
    rule,
    days,
  );
}

/// [day] at the time of day of [time].
DateTime dateAtTimeOf(DateTime day, DateTime time) => DateTime(
  day.year,
  day.month,
  day.day,
  time.hour,
  time.minute,
  time.second,
  time.millisecond,
  time.microsecond,
);

bool sameTimeOfDay(DateTime a, DateTime b) =>
    a.hour == b.hour &&
    a.minute == b.minute &&
    a.second == b.second &&
    a.millisecond == b.millisecond &&
    a.microsecond == b.microsecond;

/// The date whose time of day the changed [series] repeats at. An occurrence
/// that daylight saving shows an hour later (02:30 as 03:30) must not move the
/// series when its time was left alone (#1504).
DateTime _seriesTime(
  CalendarEvent series,
  DateTime occurrenceStart,
  DateTime targetStart,
) => sameTimeOfDay(targetStart, occurrenceStart) ? series.startAt : targetStart;

/// Where [series] starts when its occurrence at [occurrenceStart] goes to
/// [targetStart] on [day].
DateTime seriesStartOn(
  DateTime day,
  CalendarEvent series, {
  required DateTime occurrenceStart,
  required DateTime targetStart,
}) => dateAtTimeOf(day, _seriesTime(series, occurrenceStart, targetStart));

/// [base] with every occurrence moved the way [occurrenceStart] moves to
/// [targetStart]: by whole days, and to the new time if that changed.
CalendarEvent moveCalendarSeries(
  CalendarEvent base, {
  required DateTime occurrenceStart,
  required DateTime targetStart,
}) {
  final days = calendarDayDifference(targetStart, occurrenceStart);
  final start = seriesStartOn(
    shiftCalendarDateByDays(base.startAt, days),
    base,
    occurrenceStart: occurrenceStart,
    targetStart: targetStart,
  );
  return base.copyWith(
    startAt: start,
    endAt: calendarEventEndForStart(base, start),
    recurrence: recurrenceRuleForMovedSeries(base, days),
  );
}

/// The rule of [base] after the whole series moves by [days].
RecurrenceRule recurrenceRuleForMovedSeries(CalendarEvent base, int days) =>
    _withMovedLimits(
      shiftRecurrenceRuleByDays(base.recurrence, days),
      base: base,
      from: base.startAt,
      days: days,
    );

/// Exclusions and the end of a monthly or yearly series that moved by [days].
///
/// Short months clamp the date (31st -> 28 February), so occurrences do not all
/// move by the same number of days. An excluded occurrence stays excluded in
/// its own month or year, and the last occurrence stays the last one (#1499).
/// Exclusions that match no occurrence keep the plain day shift. [from] is the
/// first occurrence of the part of [base] that moves.
///
/// Siri does the same in `DailySiriDatabase.movedSeriesLimits`.
RecurrenceRule _withMovedLimits(
  RecurrenceRule moved, {
  required CalendarEvent base,
  required DateTime from,
  required int days,
}) {
  final rule = base.recurrence;
  final monthly = rule.frequency == RecurrenceFrequency.monthly;
  if (days == 0 ||
      !monthly && rule.frequency != RecurrenceFrequency.yearly ||
      rule.until == null && rule.excludedDates.isEmpty) {
    return moved;
  }
  final interval = rule.interval < 1 ? 1 : rule.interval;
  final firstDay = _calendarDate(from);
  final newStart = shiftCalendarDateByDays(firstDay, days);
  int periodOf(DateTime day) => monthly
      ? ((day.year - from.year) * 12 + day.month - from.month) ~/ interval
      : (day.year - from.year) ~/ interval;
  DateTime newDay(int period) =>
      RecurrenceExpander().occurrenceStart(newStart, moved, period);

  final limits = [
    for (final date in rule.excludedDates) _calendarDate(date),
    if (rule.until != null) _calendarDate(rule.until!),
  ];
  final latest = limits.reduce((a, b) => a.isAfter(b) ? a : b);
  // The occurrences before the move, whole periods at a time.
  final oldDays = RecurrenceExpander()
      .expand(
        base.copyWith(
          recurrence: rule.copyWith(
            clearUntil: true,
            clearCount: true,
            excludedDates: const [],
          ),
        ),
        firstDay,
        monthly
            ? DateTime(latest.year, latest.month + 1)
            : DateTime(latest.year + 1),
      )
      .map((event) => _calendarDate(event.startAt))
      .where((day) => !day.isBefore(firstDay));
  final byPeriod = <int, List<DateTime>>{};
  for (final day in oldDays) {
    (byPeriod[periodOf(day)] ??= []).add(day);
  }

  /// The moved series has one date per period. It stands for the old date it
  /// is closest to once the move is undone.
  bool standsFor(DateTime day, List<DateTime> period) {
    final origin = shiftCalendarDateByDays(newDay(periodOf(day)), -days);
    int distance(DateTime other) => calendarDayDifference(other, origin).abs();
    return period.every((other) => distance(day) <= distance(other));
  }

  final excluded = <DateTime>[];
  for (final value in rule.excludedDates) {
    final day = _calendarDate(value);
    if (day.isBefore(firstDay) && firstDay != _calendarDate(base.startAt)) {
      continue; // Belongs to the part that did not move.
    }
    final period = byPeriod[periodOf(day)] ?? const <DateTime>[];
    if (!period.contains(day)) {
      excluded.add(shiftCalendarDateByDays(value, days));
    } else if (standsFor(day, period)) {
      excluded.add(newDay(periodOf(day)));
    }
  }

  var until = moved.until;
  if (until != null) {
    final limit = _calendarDate(rule.until!);
    final kept = [
      for (final period in byPeriod.values)
        for (final day in period)
          if (!day.isAfter(limit)) day,
    ];
    if (kept.isNotEmpty) {
      final last = periodOf(kept.last);
      final day = _calendarDate(until);
      if (day.isBefore(newDay(last)) || !day.isBefore(newDay(last + 1))) {
        until = newDay(last);
      }
    }
  }
  return moved.copyWith(until: until, excludedDates: excluded);
}

RecurrenceRule recurrenceRuleForMovedFuture({
  required CalendarEvent base,
  required CalendarEvent occurrence,
  required DateTime targetDate,
}) {
  final rule = base.recurrence;
  final dayOffset = calendarDayDifference(targetDate, occurrence.startAt);
  final occurrenceDate = DateTime(
    occurrence.startAt.year,
    occurrence.startAt.month,
    occurrence.startAt.day,
  );
  final shifted = _withShiftedDetails(
    RecurrenceRule(
      frequency: rule.frequency,
      interval: rule.interval,
      until: rule.until == null
          ? null
          : shiftCalendarDateByDays(rule.until!, dayOffset),
      count: _remainingRecurrenceCount(base, occurrence),
      anchorDay: dayOffset == 0 ? rule.anchorDay ?? base.startAt.day : null,
      excludedDates: rule.excludedDates
          .where((date) => !_calendarDate(date).isBefore(occurrenceDate))
          .map((date) => shiftCalendarDateByDays(date, dayOffset))
          .toList(growable: false),
    ),
    rule,
    dayOffset,
  );
  if (shifted.frequency != RecurrenceFrequency.weekly || !shifted.hasDetails) {
    return _withMovedLimits(
      shifted,
      base: base,
      from: occurrence.startAt,
      days: dayOffset,
    );
  }
  // The new series starts mid-period; keep the original week boundary so
  // later dates stay where they were.
  final weekStart = _rotatedWeekday(
    rule.weekStartFor(base.startAt),
    dayOffset,
  )!;
  final newStart = _calendarDate(
    shiftCalendarDateByDays(occurrence.startAt, dayOffset),
  );
  if (weekStart == newStart.weekday) {
    return shifted.copyWith(clearWeekStart: true);
  }
  // Apps up to 4.1.0 drop weekStart but keep exclusions; the period's first
  // day before the start restores the boundary (RecurrenceRule.weekStartFor).
  final periodStart = shiftCalendarDateByDays(
    newStart,
    -((newStart.weekday - weekStart) % 7),
  );
  return shifted.copyWith(
    weekStart: weekStart,
    excludedDates: [periodStart, ...shifted.excludedDates],
  );
}

int? _remainingRecurrenceCount(CalendarEvent base, CalendarEvent occurrence) {
  final totalCount = base.recurrence.count;
  if (totalCount == null) {
    return null;
  }
  if (base.recurrence.hasDetails) {
    // Several dates can share one period, so count the real occurrences
    // before this one (excluded dates still use up the series count).
    final before = RecurrenceExpander().expand(
      base.copyWith(
        // Clearing exclusions also drops a week-start marker; keep its week.
        recurrence: base.recurrence.copyWith(
          clearCount: true,
          clearUntil: true,
          excludedDates: const [],
          weekStart: base.recurrence.weekStartFor(base.startAt),
        ),
      ),
      base.startAt,
      occurrence.startAt,
    );
    return (totalCount - before.length).clamp(1, totalCount).toInt();
  }
  final interval = base.recurrence.interval < 1 ? 1 : base.recurrence.interval;
  final elapsedOccurrences = switch (base.recurrence.frequency) {
    RecurrenceFrequency.none => 0,
    RecurrenceFrequency.daily =>
      calendarDayDifference(occurrence.startAt, base.startAt) ~/ interval,
    RecurrenceFrequency.weekly =>
      calendarDayDifference(occurrence.startAt, base.startAt) ~/ (7 * interval),
    RecurrenceFrequency.monthly =>
      ((occurrence.startAt.year - base.startAt.year) * 12 +
              occurrence.startAt.month -
              base.startAt.month) ~/
          interval,
    RecurrenceFrequency.yearly =>
      (occurrence.startAt.year - base.startAt.year) ~/ interval,
  };
  return (totalCount - elapsedOccurrences).clamp(1, totalCount).toInt();
}

DateTime _calendarDate(DateTime value) =>
    DateTime(value.year, value.month, value.day);
