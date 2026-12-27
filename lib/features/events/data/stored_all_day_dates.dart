import '../../../core/calendar_import/imported_recurrence.dart';

const _hour = 3600;
const _day = 24 * _hour;

typedef AllDayDates = ({DateTime start, DateTime end, DateTime? until});

/// The dates of an all-day row in `event_records`, as local midnights (#1350).
///
/// The row holds the midnight of whatever zone the device was in when it was
/// saved. That instant tells the zone's UTC offset, and so the date: 15:00Z is
/// a midnight only at +9. Offsets run from -12 to +14, so the few from +12 to
/// +14 look like -12 to -10. The device's own zone wins, then the more
/// populous side (Hawaii, New Zealand); [otherSide] reads the opposite one.
/// A row that is no pair of midnights keeps the dates it has here: changes made
/// with Siri up to 4.3.1 could store a time of day.
/// Keep in step with `DailySiriCalendar.storedAllDay` (Swift).
AllDayDates storedAllDayDates(
  DateTime start,
  DateTime end,
  DateTime? until, {
  bool otherSide = false,
}) {
  final startsLocally = _isLocalMidnight(start);
  var offset = _startOffset(start);
  if (otherSide) offset = _otherSide(offset) ?? offset;

  // The offset [value] is a midnight at. Daylight saving may have moved it by
  // up to an hour since the start, but only if some zone did that between the
  // two: a stored 23:00 is otherwise a time, not a midnight elsewhere.
  int? midnightOffset(DateTime value) {
    final drift = (-_seconds(value) - offset + _day ~/ 2) % _day - _day ~/ 2;
    return drift == 0 ||
            drift.abs() <= _hour &&
                drift % (_hour ~/ 2) == 0 &&
                _someZoneMoved(start, offset, value, offset + drift)
        ? offset + drift
        : null;
  }

  if (!startsLocally &&
      (_seconds(end) - _seconds(start) < _day - _hour ||
          midnightOffset(end) == null)) {
    return (
      start: _localDate(start),
      end: _localDate(end),
      until: until == null ? null : _localDate(until),
    );
  }

  DateTime dateOf(DateTime value) {
    if (!otherSide && _isLocalMidnight(value)) return _localDate(value);
    final midnight = midnightOffset(value);
    if (midnight != null) return _dateAt(value, midnight);
    return startsLocally && !otherSide
        ? _localDate(value)
        : _dateAt(value, offset);
  }

  return (
    start: _dateAt(start, offset),
    end: dateOf(end),
    until: until == null ? null : dateOf(until),
  );
}

/// Whether the midnight [start] also fits a zone a day apart.
bool hasOtherSide(DateTime start) => _otherSide(_startOffset(start)) != null;

int _startOffset(DateTime start) {
  if (_isLocalMidnight(start)) return start.toLocal().timeZoneOffset.inSeconds;
  final offset = -_seconds(start) % _day;
  return offset < 14 * _hour ? offset : offset - _day;
}

int? _otherSide(int offset) {
  final other = offset > 0 ? offset - _day : offset + _day;
  return other >= -12 * _hour && other <= 14 * _hour ? other : null;
}

bool _someZoneMoved(DateTime from, int offset, DateTime to, int newOffset) {
  final start = _withinZoneData(from);
  final end = _withinZoneData(to);
  return knownTimeZones.any((zone) {
    // A day that skips 00:00 starts at the change itself: look before it too.
    bool uses(int time, int seconds) =>
        zone.timeZone(time).offset.inSeconds == seconds ||
        zone.timeZone(time - 1).offset.inSeconds == seconds;
    return uses(start, offset) && uses(end, newOffset);
  });
}

/// The zone data ends in 2037. Weekdays, and so the rules, repeat in 28 years.
int _withinZoneData(DateTime value) {
  const cycle = 10227 * _day * 1000;
  final last = DateTime.utc(2037).millisecondsSinceEpoch;
  var time = value.millisecondsSinceEpoch;
  if (time >= last) time -= ((time - last) ~/ cycle + 1) * cycle;
  return time;
}

int _seconds(DateTime value) => value.millisecondsSinceEpoch ~/ 1000;

bool _isLocalMidnight(DateTime value) =>
    _localDate(value).isAtSameMomentAs(value);

DateTime _localDate(DateTime value) {
  final local = value.toLocal();
  return DateTime(local.year, local.month, local.day);
}

DateTime _dateAt(DateTime value, int offset) {
  final wall = value.toUtc().add(Duration(seconds: offset));
  return DateTime(wall.year, wall.month, wall.day);
}
