import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_schedule.dart';
import '../../features/events/domain/recurrence_rule.dart';
import '../calendar/calendar_event_movement.dart';
import '../calendar/recurring_event_edit.dart';
import 'sync_version.dart';

/// What two stored versions of one event become.
///
/// The later version wins as a whole. The exception is when a repeating event
/// happens, because changing one occurrence, or the later ones, also rewrites
/// the series:
///
/// - With [base], the schedule both versions come from, each part of the
///   schedule that only one side changed is kept, and the excluded days of
///   both are kept (#1578).
/// - Without it only the excluded days are combined, and only when start and
///   rule are the same (#1507).
///
/// A combined result is a new version, just after the winner, so that it also
/// wins on every other device whatever order they sync in.
///
/// [singleDetachedAt] tells when the single event was made that the occurrence
/// starting at that time now exists as, if it does; see [_end].
///
/// A deletion wins or loses as a whole. The exception is a series that ran out
/// of occurrences: '이후 일정' replaced it, or they were taken out one by one (see
/// [_ranEmpty]). It is merged like a series that still exists, and stays deleted
/// unless it gets later occurrences back.
///
/// Returns [a] or [b] itself when nothing had to be combined.
CalendarEvent mergeEventVersions(
  CalendarEvent a,
  CalendarEvent b, {
  SeriesBase? base,
  DateTime? Function(DateTime occurrenceStart)? singleDetachedAt,
}) {
  final aWins = compareEventVersions(a, b) >= 0;
  final winner = aWins ? a : b;
  final loser = aWins ? b : a;
  final w = EventSchedule.of(winner);
  final l = EventSchedule.of(loser);
  final gone = winner.isDeleted
      ? winner
      : loser.isDeleted
      ? loser
      : null;
  if (gone != null &&
      (winner.isDeleted == loser.isDeleted ||
          base == null ||
          !_comeFrom(base, a, b) ||
          !_ranEmpty(gone))) {
    return winner;
  }
  final merged = base != null && _comeFrom(base, a, b)
      ? _threeWay(base.schedule, w, l, (next, {required endedByWinner}) {
          final madeAt = singleDetachedAt?.call(next);
          final (ended, open) = endedByWinner
              ? (winner, loser)
              : (loser, winner);
          return madeAt != null &&
              _madeByOpenSide(
                madeAt,
                endedAt: eventChangedAt(ended),
                openAt: eventChangedAt(open),
              );
        })
      : _sameSeries(w, l)
      ? _with(w, excluded: _days(w).union(_days(l)))
      : w;
  // The other side may have moved the series, given it another rule or made it
  // longer: what counts is whether the result has an occurrence left.
  final deleted =
      gone != null &&
      merged.recurrence.isRepeating &&
      !seriesHasOccurrence(
        winner.copyWith(
          startAt: merged.startAt,
          endAt: merged.endAt,
          allDay: merged.allDay,
          recurrence: merged.recurrence,
        ),
      );
  if (_same(merged, w) && deleted == winner.isDeleted) return winner;
  final changedAt = eventChangedAt(winner).add(const Duration(microseconds: 1));
  return winner.copyWith(
    startAt: merged.startAt,
    endAt: merged.endAt,
    allDay: merged.allDay,
    recurrence: merged.recurrence,
    deletedAt: deleted ? changedAt : null,
    clearDeletedAt: !deleted,
    updatedAt: changedAt,
    syncStatus: deleted ? 'pending_delete' : 'pending',
  );
}

/// Whether [series] is deleted because no occurrence is left in it, not because
/// someone deleted the series (#1347, #1501).
bool _ranEmpty(CalendarEvent series) =>
    series.recurrence.isRepeating && !seriesHasOccurrence(series);

/// A version older than the base does not come from it: Drive was emptied and
/// filled again by a device that had been away.
bool _comeFrom(SeriesBase base, CalendarEvent a, CalendarEvent b) =>
    base.schedule.recurrence.isRepeating &&
    !eventChangedAt(a).isBefore(base.changedAt) &&
    !eventChangedAt(b).isBefore(base.changedAt);

/// The occurrence that [a] and [b] both detached since [base] while only one of
/// them ended the series there, as [_end] sees it; null when there is none.
({CalendarEvent ended, CalendarEvent open})? contestedEnds(
  CalendarEvent a,
  CalendarEvent b,
  SeriesBase? base,
) {
  if (base == null || !_comeFrom(base, a, b)) return null;
  final (x, y) = (EventSchedule.of(a), EventSchedule.of(b));
  if (_pattern(x) != _pattern(y)) return null;
  final xEnded = _endOf(x) != _endOf(base.schedule);
  if (xEnded == (_endOf(y) != _endOf(base.schedule))) return null;
  final (ended, open) = xEnded ? (x, y) : (y, x);
  if (!_detachedByBoth(base.schedule, ended, open)) return null;
  final (endedEvent, openEvent) = xEnded ? (a, b) : (b, a);
  if (openEvent.isDeleted || endedEvent.isDeleted && !_ranEmpty(endedEvent)) {
    return null;
  }
  return xEnded ? (ended: a, open: b) : (ended: b, open: a);
}

/// Whether a single event made at [madeAt] comes from the side that left the
/// series open. The side that ended it can have turned its own new series into
/// a single event later; then nothing was replaced. Detaching writes both
/// events with the same time, and a series only gets later after that. When
/// both series were changed again, the open side is assumed.
bool _madeByOpenSide(
  DateTime madeAt, {
  required DateTime endedAt,
  required DateTime openAt,
}) => !madeAt.isAtSameMomentAs(endedAt) && !madeAt.isAfter(openAt);

/// [series] with the end that fits [split] now that the later of the two
/// detached events is known, as a new version. Null when it has that end
/// already, or was changed in another way since.
CalendarEvent? settleContestedSplit(
  CalendarEvent series,
  ContestedSplit split,
  CalendarEvent detached,
) {
  final current = EventSchedule.of(series);
  final (ended, open) = (split.ended.schedule, split.open.schedule);
  final replaced =
      !detached.recurrence.isRepeating &&
      _madeByOpenSide(
        detached.createdAt,
        endedAt: split.ended.changedAt,
        openAt: split.open.changedAt,
      );
  final (right, wrong) = replaced ? (open, ended) : (ended, open);
  final next = occurrenceAfterEnd(open, ended);
  if (series.isDeleted && (!replaced || seriesHasOccurrence(series)) ||
      !current.recurrence.isRepeating ||
      next == null ||
      _endOf(current) != _endOf(wrong) ||
      !_days(current).contains(_day(next))) {
    return null;
  }
  final changedAt = eventChangedAt(series).add(const Duration(microseconds: 1));
  final settled = series.copyWith(
    recurrence: _endingAs(current.recurrence, right.recurrence),
    updatedAt: changedAt,
  );
  final deleted = !seriesHasOccurrence(settled);
  return settled.copyWith(
    deletedAt: deleted ? changedAt : null,
    clearDeletedAt: !deleted,
    syncStatus: deleted ? 'pending_delete' : 'pending',
  );
}

RecurrenceRule _endingAs(RecurrenceRule rule, RecurrenceRule end) =>
    rule.copyWith(
      until: end.until,
      clearUntil: end.until == null,
      count: end.count,
      clearCount: end.count == null,
    );

/// Whether a single event from the other side replaced the new series that
/// starts at [next], where the winner or else the loser ended the old one.
typedef _Replaced = bool Function(DateTime next, {required bool endedByWinner});

EventSchedule _threeWay(
  EventSchedule base,
  EventSchedule winner,
  EventSchedule loser,
  _Replaced replaced,
) {
  if (_same(loser, base)) return winner;
  if (_same(winner, base)) return loser;
  final winnerMoved = _pattern(winner) != _pattern(base);
  final loserMoved = _pattern(loser) != _pattern(base);
  if (winnerMoved != loserMoved) {
    return _onePatternChanged(
          base,
          changed: winnerMoved ? winner : loser,
          other: winnerMoved ? loser : winner,
        ) ??
        winner;
  }
  if (_pattern(winner) != _pattern(loser)) return winner;
  if (!winner.recurrence.isRepeating) return winner;
  final time = _time(winner) == _time(base) ? loser : winner;
  final end = _end(base, winner, loser, replaced).recurrence;
  return _with(
    EventSchedule(
      startAt: time.startAt,
      endAt: time.endAt,
      allDay: time.allDay,
      recurrence: _endingAs(winner.recurrence, end),
    ),
    excluded: _excluded(base, winner, loser),
  );
}

/// Only [changed] has another first day or rule. Null when [other] cannot be
/// carried over to it.
EventSchedule? _onePatternChanged(
  EventSchedule base, {
  required EventSchedule changed,
  required EventSchedule other,
}) {
  if (_endOf(other) != _endOf(base) || _time(other) != _time(base)) {
    return null;
  }
  final added = _days(other).difference(_days(base));
  if (added.isEmpty || !changed.recurrence.isRepeating) return changed;
  // The occurrences moved with the series, and the excluded ones with them.
  final days = calendarDayDifference(changed.startAt, base.startAt);
  final frequency = base.recurrence.frequency;
  if (days != 0 &&
      (changed.recurrence.frequency != frequency ||
          frequency == RecurrenceFrequency.monthly ||
          frequency == RecurrenceFrequency.yearly)) {
    return null;
  }
  return _with(
    changed,
    excluded: {
      ..._days(changed),
      for (final day in added) shiftCalendarDateByDays(day, days),
    },
  );
}

/// The side whose end the merged series gets.
///
/// '이후 일정' ends the series the day before an occurrence, excludes that
/// occurrence and lets a new series with a fixed ID go on from it. '이 일정만'
/// on that same occurrence, and completing it, use the same ID for a single
/// event. When the single event replaced the new series, nothing goes on after
/// the early end, so that end must not be kept. Deleting '이후 일정', or making it a single event, ends
/// the series without excluding the occurrence: nothing was to go on there, and
/// the end stays.
EventSchedule _end(
  EventSchedule base,
  EventSchedule winner,
  EventSchedule loser,
  _Replaced replaced,
) {
  final winnerChanged = _endOf(winner) != _endOf(base);
  if (winnerChanged && _endOf(loser) != _endOf(base)) return winner;
  final changed = winnerChanged ? winner : loser;
  final other = winnerChanged ? loser : winner;
  return _detachedByBoth(base, changed, other) &&
          replaced(
            occurrenceAfterEnd(base, changed)!,
            endedByWinner: winnerChanged,
          )
      ? other
      : changed;
}

/// Whether [ended] and [open] both excluded the first occurrence after the new
/// end of [ended] since [base].
bool _detachedByBoth(
  EventSchedule base,
  EventSchedule ended,
  EventSchedule open,
) {
  final next = occurrenceAfterEnd(base, ended);
  return next != null &&
      _days(ended).difference(_days(base)).contains(_day(next)) &&
      _days(open).difference(_days(base)).contains(_day(next));
}

/// Where the first occurrence after the new end of [ended] would start; null
/// when [ended] did not get another end date than [base].
DateTime? occurrenceAfterEnd(EventSchedule base, EventSchedule ended) {
  final until = ended.recurrence.until;
  if (until == null || _endOf(ended) == _endOf(base)) return null;
  final start = ended.startAt;
  return DateTime(
    until.year,
    until.month,
    until.day + 1,
    start.hour,
    start.minute,
    start.second,
    start.millisecond,
    start.microsecond,
  );
}

Set<DateTime> _excluded(
  EventSchedule base,
  EventSchedule winner,
  EventSchedule loser,
) {
  final w = _days(winner);
  final l = _days(loser);
  final b = _days(base);
  if (_sameDays(w, b)) return l;
  if (_sameDays(l, b)) return w;
  return w.union(l)
    ..removeAll(_reopened(base, winner))
    ..removeAll(_reopened(base, loser));
}

/// The day after the end of [base] that [side] took back out of the excluded
/// ones when it gave the series another end, as `applyRecurringEventDraft` does.
/// A day excluded in [base] is no news from the other side (#1355).
Set<DateTime> _reopened(EventSchedule base, EventSchedule side) {
  final until = base.recurrence.until;
  if (until == null || _endOf(side) == _endOf(base)) return const {};
  final next = DateTime(until.year, until.month, until.day + 1);
  return _days(base).contains(next) && !_days(side).contains(next)
      ? {next}
      : const {};
}

EventSchedule _with(EventSchedule schedule, {required Set<DateTime> excluded}) {
  if (_sameDays(excluded, _days(schedule))) return schedule;
  return EventSchedule(
    startAt: schedule.startAt,
    endAt: schedule.endAt,
    allDay: schedule.allDay,
    recurrence: schedule.recurrence.copyWith(
      excludedDates: excluded.toList()..sort((a, b) => a.compareTo(b)),
    ),
  );
}

bool _same(EventSchedule a, EventSchedule b) =>
    _pattern(a) == _pattern(b) &&
    _time(a) == _time(b) &&
    _endOf(a) == _endOf(b) &&
    _sameDays(_days(a), _days(b));

bool _sameSeries(EventSchedule a, EventSchedule b) =>
    a.recurrence.isRepeating &&
    a.allDay == b.allDay &&
    a.startAt.isAtSameMomentAs(b.startAt) &&
    _pattern(a) == _pattern(b) &&
    _endOf(a) == _endOf(b);

/// The first day and which days follow it.
(DateTime, RecurrenceFrequency, int, int?, String?) _pattern(
  EventSchedule schedule,
) => (
  _day(schedule.startAt),
  schedule.recurrence.frequency,
  schedule.recurrence.interval,
  schedule.recurrence.anchorDay,
  schedule.recurrence.detailsJson,
);

/// The time of day and the length of an occurrence.
(bool, int, int) _time(EventSchedule schedule) => schedule.allDay
    ? (true, 0, calendarDayDifference(schedule.endAt, schedule.startAt))
    : (
        false,
        DateTime.utc(
          1970,
          1,
          1,
          schedule.startAt.hour,
          schedule.startAt.minute,
          schedule.startAt.second,
          schedule.startAt.millisecond,
          schedule.startAt.microsecond,
        ).microsecondsSinceEpoch,
        schedule.endAt.difference(schedule.startAt).inMicroseconds,
      );

(DateTime?, int?) _endOf(EventSchedule schedule) => (
  schedule.recurrence.until == null ? null : _day(schedule.recurrence.until!),
  schedule.recurrence.count,
);

Set<DateTime> _days(EventSchedule schedule) =>
    schedule.recurrence.excludedDates.map(_day).toSet();

bool _sameDays(Set<DateTime> a, Set<DateTime> b) =>
    a.length == b.length && a.containsAll(b);

DateTime _day(DateTime date) => DateTime(date.year, date.month, date.day);
