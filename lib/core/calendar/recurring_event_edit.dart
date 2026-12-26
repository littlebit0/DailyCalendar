import '../../features/events/data/recurrence_expander.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_draft.dart';
import '../../features/events/domain/recurrence_rule.dart';
import 'calendar_event_movement.dart';

enum RecurringEditScope { onlyThis, future, all }

/// [series] ending the day before [occurrenceStart], or null when that leaves no
/// occurrence: it was the first one, or every earlier one is excluded. Such a
/// row must be deleted, not kept (#882, #1347).
CalendarEvent? recurringSeriesBefore(
  CalendarEvent series,
  DateTime occurrenceStart,
) {
  final ended = endingRecurringSeriesBefore(series, occurrenceStart);
  return seriesHasOccurrence(ended) ? ended : null;
}

/// [series] ending the day before [occurrenceStart], even if none is left.
CalendarEvent endingRecurringSeriesBefore(
  CalendarEvent series,
  DateTime occurrenceStart,
) => series.copyWith(
  recurrence: series.recurrence.copyWith(
    // A calendar day earlier, not 24 hours: the day before may have 23 hours.
    until: DateTime(
      occurrenceStart.year,
      occurrenceStart.month,
      occurrenceStart.day - 1,
    ),
    clearCount: true,
  ),
);

/// [series] without its occurrence on the day of [occurrenceStart], or null
/// when that was the last one left: the row must be deleted then (#1501).
CalendarEvent? recurringSeriesWithout(
  CalendarEvent series,
  DateTime occurrenceStart,
) {
  final kept = excludingOccurrence(series, occurrenceStart);
  return seriesHasOccurrence(kept) ? kept : null;
}

/// [series] with the day of [occurrenceStart] excluded, even if none is left.
CalendarEvent excludingOccurrence(
  CalendarEvent series,
  DateTime occurrenceStart,
) {
  final excluded = {
    for (final date in [...series.recurrence.excludedDates, occurrenceStart])
      DateTime(date.year, date.month, date.day),
  }.toList()..sort();
  return series.copyWith(
    recurrence: series.recurrence.copyWith(excludedDates: excluded),
  );
}

/// Whether [series] still has a date that is not excluded.
bool seriesHasOccurrence(CalendarEvent series) {
  final rule = series.recurrence;
  if (rule.count == null && rule.until == null) return true;
  return _firstOccurrences(series, 1).isNotEmpty;
}

/// At least the first [wanted] occurrences of [series], fewer when it has
/// fewer.
List<CalendarEvent> _firstOccurrences(CalendarEvent series, int wanted) {
  final rule = series.recurrence;
  // Every exclusion hides at most one date, so this many settle it however
  // long the series is.
  final enough = rule.excludedDates.length + wanted;
  final first = rule.count != null && rule.count! <= enough
      ? series
      : series.copyWith(recurrence: rule.copyWith(count: enough));
  final expander = RecurrenceExpander();
  const instant = Duration(microseconds: 1);
  return expander.expand(
    first,
    first.startAt.subtract(instant),
    expander.lastPlannedEnd(first).add(instant),
  );
}

/// Splits [moved], the later part of [source], when it would start on a day
/// without the time [source] repeats at: that day becomes a single event at the
/// time shown, and the series goes on from its next occurrence at the usual
/// time (#1504). Null when it needs no split, or when no occurrence follows.
({CalendarEvent single, CalendarEvent series})? splitShiftedStart(
  CalendarEvent moved, {
  required CalendarEvent source,
  required DateTime occurrenceStart,
  required DateTime targetStart,
}) {
  if (moved.allDay ||
      !moved.recurrence.isRepeating ||
      !sameTimeOfDay(targetStart, occurrenceStart) ||
      sameTimeOfDay(moved.startAt, source.startAt)) {
    return null;
  }
  final next = _firstOccurrences(moved, 2)
      .where((occurrence) => occurrence.startAt.isAfter(moved.startAt))
      .firstOrNull;
  if (next == null) return null;
  final start = dateAtTimeOf(next.startAt, source.startAt);
  return (
    single: moved.copyWith(recurrence: const RecurrenceRule()),
    series: moved.copyWith(
      startAt: start,
      endAt: calendarEventEndForStart(moved, start),
      recurrence: recurrenceRuleForMovedFuture(
        base: moved,
        occurrence: next,
        targetDate: next.startAt,
      ),
    ),
  );
}

/// Splits [edited] when it makes the completed single event [latest] repeat:
/// only the day that was done stays completed, and the series starts open
/// (#1440). Otherwise, or when the series would have no other occurrence, null.
///
/// The done day keeps the edited content, unless the edit moved the event to
/// another day: then what was done stays on its own day, unchanged.
({CalendarEvent series, CalendarEvent completed})? splitCompletedDay(
  CalendarEvent latest,
  CalendarEvent edited,
) {
  if (!latest.completed ||
      latest.recurrence.isRepeating ||
      !edited.recurrence.isRepeating) {
    return null;
  }
  final day = DateTime(
    latest.startAt.year,
    latest.startAt.month,
    latest.startAt.day,
  );
  var series = edited.normalizeAllDayBounds().copyWith(completed: false);
  final repeatsThatDay = RecurrenceExpander()
      .expand(series, day, shiftCalendarDateByDays(day, 1))
      .any((occurrence) => !occurrence.startAt.isBefore(day));
  if (repeatsThatDay) {
    series = series.copyWith(
      recurrence: series.recurrence.copyWith(
        excludedDates: {...series.recurrence.excludedDates, day}.toList()
          ..sort(),
      ),
    );
  }
  if (!seriesHasOccurrence(series)) return null;
  final sameDay = calendarDayDifference(edited.startAt, latest.startAt) == 0;
  return (
    series: series,
    completed: (sameDay ? edited : latest).copyWith(
      recurrence: const RecurrenceRule(),
    ),
  );
}

/// Translate an occurrence-based editor into a series-based storage operation.
/// The latest stored series owns exclusions; the editor cannot erase them. The
/// day after an end that '이후 일정' set is the exception: it only tells that a new
/// series went on from there, so a later end brings that occurrence back (#1355).
CalendarEvent applyRecurringEventDraft({
  required CalendarEvent latest,
  required CalendarEvent occurrence,
  required EventDraft draft,
  required RecurringEditScope scope,
}) {
  final edited = draft.recurrence;
  final original = occurrence.recurrence;
  final frequency = edited.frequency == original.frequency
      ? latest.recurrence.frequency
      : edited.frequency;
  final delta = calendarDayDifference(draft.startAt, occurrence.startAt);
  var start = draft.startAt;
  // A series that stops repeating becomes one event on the edited date: its
  // first date may already be completed or deleted, and the exclusions that
  // hide it end with the rule (#1582).
  if (scope != RecurringEditScope.onlyThis &&
      frequency != RecurrenceFrequency.none) {
    start = seriesStartOn(
      scope == RecurringEditScope.all
          ? shiftCalendarDateByDays(latest.startAt, delta)
          : draft.startAt,
      latest,
      occurrenceStart: occurrence.startAt,
      targetStart: draft.startAt,
    );
  }
  final inherited = scope == RecurringEditScope.future
      ? recurrenceRuleForMovedFuture(
          base: latest,
          occurrence: occurrence,
          targetDate: draft.startAt,
        )
      : recurrenceRuleForMovedSeries(latest, delta);
  final oldEnd = inherited.until;
  final extended =
      scope == RecurringEditScope.all &&
      oldEnd != null &&
      edited.until != original.until &&
      (edited.until?.isAfter(oldEnd) ?? true);
  final rule =
      scope == RecurringEditScope.onlyThis ||
          frequency == RecurrenceFrequency.none
      ? const RecurrenceRule()
      : RecurrenceRule(
          frequency: frequency,
          interval: edited.interval == original.interval
              ? latest.recurrence.interval
              : edited.interval,
          count: draft.recurrenceCountChanged || edited.count != original.count
              ? edited.count
              : inherited.count,
          until: edited.until != original.until
              ? edited.until
              : inherited.until,
          excludedDates: [
            for (final day in inherited.excludedDates)
              if (!extended || calendarDayDifference(day, oldEnd) != 1) day,
          ],
          anchorDay: frequency == latest.recurrence.frequency
              ? inherited.anchorDay
              : null,
          byDay: frequency == latest.recurrence.frequency
              ? inherited.byDay
              : const [],
          byMonthDay: frequency == latest.recurrence.frequency
              ? inherited.byMonthDay
              : const [],
          byMonth: frequency == latest.recurrence.frequency
              ? inherited.byMonth
              : const [],
          bySetPos: frequency == latest.recurrence.frequency
              ? inherited.bySetPos
              : const [],
          weekStart: frequency == latest.recurrence.frequency
              ? inherited.weekStart
              : null,
        );
  final applied = draft.applyTo(latest);
  return applied
      .copyWith(
        startAt: start,
        endAt: calendarEventEndForStart(applied, start),
        recurrence: rule,
        category: draft.categoryChanged ? draft.category : latest.category,
        colorValue: draft.categoryChanged
            ? draft.colorValue ?? draft.category.colorValue
            : latest.colorValue,
      )
      .normalizeAllDayBounds();
}
