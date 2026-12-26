import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/recurrence_rule.dart';
import 'sync_version.dart';

/// What two stored versions of one event become.
///
/// The later version wins as a whole. The one exception is a repeating event
/// with the same start and rule on both sides: completing or deleting one
/// occurrence only adds an excluded day, so the days of both are kept (#1507).
/// Then the result is a new version, just after the winner, so that it also
/// wins on every other device whatever order they sync in.
///
/// Returns [a] or [b] itself when nothing had to be combined.
CalendarEvent mergeEventVersions(CalendarEvent a, CalendarEvent b) {
  final aWins = compareEventVersions(a, b) >= 0;
  final winner = aWins ? a : b;
  final loser = aWins ? b : a;
  if (winner.isDeleted || loser.isDeleted || !_sameSeries(winner, loser)) {
    return winner;
  }
  final kept = _days(winner.recurrence.excludedDates);
  final all = {...kept, ..._days(loser.recurrence.excludedDates)};
  if (all.length == kept.length) return winner;
  return winner.copyWith(
    recurrence: winner.recurrence.copyWith(
      excludedDates: all.toList()..sort((x, y) => x.compareTo(y)),
    ),
    updatedAt: eventChangedAt(winner).add(const Duration(microseconds: 1)),
    syncStatus: 'pending',
  );
}

bool _sameSeries(CalendarEvent a, CalendarEvent b) =>
    a.recurrence.isRepeating &&
    a.allDay == b.allDay &&
    a.startAt.isAtSameMomentAs(b.startAt) &&
    _rule(a.recurrence) == _rule(b.recurrence);

/// Every part of the rule except its excluded days.
(RecurrenceFrequency, int, DateTime?, int?, int?, String?) _rule(
  RecurrenceRule rule,
) => (
  rule.frequency,
  rule.interval,
  rule.until == null ? null : _day(rule.until!),
  rule.count,
  rule.anchorDay,
  rule.detailsJson,
);

Set<DateTime> _days(List<DateTime> dates) => dates.map(_day).toSet();

DateTime _day(DateTime date) => DateTime(date.year, date.month, date.day);
