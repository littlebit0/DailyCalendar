import 'dart:math';

import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../features/events/data/recurrence_expander.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_category.dart';
import '../../features/events/domain/recurrence_rule.dart';
import '../calendar/calendar_event_movement.dart';
import 'calendar_import_models.dart';
import 'calendar_import_service.dart';

/// Every zone name, the older ones calendars still use (`Asia/Calcutta`,
/// `UTC`) included.
final Map<String, tz.Location> _zones = () {
  // Loading replaces the shared database and its local zone, which the
  // notifications set.
  final local = tz.timeZoneDatabase.isInitialized ? tz.local : null;
  tz_data.initializeTimeZones();
  if (local != null) tz.setLocalLocation(local);
  return {...tz.timeZoneDatabase.locations};
}();

Iterable<tz.Location> get knownTimeZones => _zones.values;

/// The source calendar's zone, or null when it is missing or unknown.
tz.Location? calendarImportZone(String? id) => id == null ? null : _zones[id];

/// [instant] as [zone]'s wall clock; the device's when there is no zone.
DateTime wallClockIn(tz.Location? zone, DateTime instant) {
  if (zone == null) return instant.toLocal();
  final zoned = tz.TZDateTime.from(instant, zone);
  return DateTime(
    zoned.year,
    zoned.month,
    zoned.day,
    zoned.hour,
    zoned.minute,
    zoned.second,
  );
}

/// [raw] with its days as the source calendar means them, for a series whose
/// wall-clock start there is [wallStart] (#1346).
///
/// Daily ends a series by date only. `UNTIL` is therefore stored as the last
/// source date whose occurrence is not past it; an `UNTIL` without `Z` is a
/// wall clock of the source zone.
RecurrenceRule sourceRecurrence(
  String? raw, {
  required DateTime wallStart,
  required bool allDay,
  tz.Location? zone,
}) {
  final rule = CalendarImportService.recurrenceFromRrule(
    raw,
    startAt: wallStart,
  );
  final until = rule.until;
  if (until == null) return rule;
  final value = RegExp(
    r'(?:^|[;:])UNTIL=([^;]*)',
    caseSensitive: false,
  ).firstMatch(raw!)![1]!.trim();
  final wallUntil = value.endsWith('Z') ? wallClockIn(zone, until) : until;
  var last = DateTime(wallUntil.year, wallUntil.month, wallUntil.day);
  int seconds(DateTime at) => at.hour * 3600 + at.minute * 60 + at.second;
  if (!allDay && value.length > 8 && seconds(wallStart) > seconds(wallUntil)) {
    last = DateTime(last.year, last.month, last.day - 1);
  }
  // The start is always an occurrence.
  final first = DateTime(wallStart.year, wallStart.month, wallStart.day);
  return rule.copyWith(until: last.isBefore(first) ? first : last);
}

/// The rule Daily stores for a series imported at the device-local [startAt].
///
/// When the start falls on another date than in the source zone, the days the
/// rule names move by the same number of days. A rule that cannot be moved
/// (such as "2nd Tuesday") is kept as unsupported text.
RecurrenceRule importedRecurrence(
  String? raw, {
  required DateTime startAt,
  required bool allDay,
  String? timeZone,
}) {
  final zone = calendarImportZone(timeZone);
  final wallStart = allDay ? startAt : wallClockIn(zone, startAt);
  final rule = sourceRecurrence(
    raw,
    wallStart: wallStart,
    allDay: allDay,
    zone: zone,
  );
  final shift = calendarDayDifference(startAt, wallStart);
  if (shift == 0 || !rule.isRepeating) return rule;
  final moved = _moved(rule, wallStart, startAt, shift);
  if (moved == null) {
    final text = raw!.trim();
    return RecurrenceRule(
      rawRule: text.startsWith('RRULE:') ? text.substring(6) : text,
    );
  }
  return moved.copyWith(
    until: rule.until == null
        ? null
        : shiftCalendarDateByDays(rule.until!, shift),
  );
}

/// [stored] without the occurrences that [external]'s calendar no longer has,
/// because they were deleted or moved to another time (#1420).
///
/// The rule is expanded in the source zone, where its times do not drift over
/// daylight saving, and each missing one is left out at the same position of
/// the series Daily stores. When the source ends earlier than the rule, such as
/// a counted series that lost its first occurrence, it ends at its last one.
RecurrenceRule keepingSourceOccurrences(
  RecurrenceRule stored,
  ExternalCalendarEvent external,
) {
  final starts = external.occurrenceStarts;
  if (starts == null || !stored.isRepeating) return stored;
  final zone = external.allDay ? null : calendarImportZone(external.timeZone);
  DateTime dayOf(DateTime at) => DateTime(at.year, at.month, at.day);
  final present = {for (final at in starts) dayOf(wallClockIn(zone, at))};
  if (present.isEmpty) return stored;
  final last = present.reduce((a, b) => a.isAfter(b) ? a : b);

  final wallStart = wallClockIn(zone, external.startAt);
  final source = sourceRecurrence(
    external.recurrenceRule,
    wallStart: wallStart,
    allDay: external.allDay,
    zone: zone,
  );
  // iOS reads calendars up to the end of 2100.
  final end = source.until == null && source.count == null
      ? last
      : DateTime(2100, 12, 31);
  List<DateTime> days(DateTime start, RecurrenceRule rule) => [
    for (final occurrence in RecurrenceExpander().expand(
      _series(start, rule),
      start,
      shiftCalendarDateByDays(end, 3),
    ))
      dayOf(occurrence.startAt),
  ];
  final sourceDays = days(wallStart, source);
  final storedDays = days(
    external.startAt,
    stored.copyWith(excludedDates: const []),
  );
  final length = min(sourceDays.length, storedDays.length);

  final missing = <DateTime>[];
  var kept = 0;
  for (var index = 0; index < length; index++) {
    if (sourceDays[index].isAfter(end)) break;
    if (present.contains(sourceDays[index])) {
      kept = index;
    } else {
      missing.add(storedDays[index]);
    }
  }
  final lastKept = storedDays[kept];
  final endsEarlier = missing.isNotEmpty && missing.last.isAfter(lastKept);
  return stored.copyWith(
    until: endsEarlier ? lastKept : null,
    clearCount: endsEarlier,
    excludedDates: {
      ...stored.excludedDates,
      for (final day in missing)
        if (!day.isAfter(lastKept)) day,
    }.toList()..sort(),
  );
}

CalendarEvent _series(DateTime start, RecurrenceRule rule) => CalendarEvent(
  id: '',
  title: '',
  startAt: start,
  endAt: start.add(const Duration(minutes: 1)),
  allDay: false,
  category: EventCategory.basic,
  colorValue: EventCategory.basic.colorValue,
  recurrence: rule,
  createdAt: start,
  updatedAt: start,
);

RecurrenceRule? _moved(
  RecurrenceRule rule,
  DateTime wallStart,
  DateTime startAt,
  int shift,
) {
  final inYears = rule.frequency == RecurrenceFrequency.yearly;
  final inMonths = inYears || rule.frequency == RecurrenceFrequency.monthly;
  var months = rule.byMonth;
  var monthDays = rule.byMonthDay;
  if (inMonths && rule.byDay.isEmpty && monthDays.isEmpty) {
    // The start date itself names the day.
    monthDays = [wallStart.day];
    if (inYears && months.isEmpty) months = [wallStart.month];
  }
  // Without these, moving a day across a month boundary changes nothing else.
  final monthsMatter =
      months.isNotEmpty ||
      rule.bySetPos.isNotEmpty ||
      (inMonths && (rule.interval > 1 || inYears));

  if (monthDays.isEmpty) {
    if (months.isNotEmpty || (inMonths && monthsMatter)) return null;
  } else {
    final days = [
      for (final day in monthDays)
        _movedMonthDay(day, shift, acrossMonths: !monthsMatter),
    ];
    if (days.every((day) => day != null)) {
      monthDays = days.cast<int>();
    } else if (inYears &&
        months.length == 1 &&
        monthDays.length == 1 &&
        monthDays.single > 0 &&
        rule.byDay.isEmpty &&
        rule.bySetPos.isEmpty) {
      // One date a year: movable unless a leap day decides where it lands.
      final leap = DateTime.utc(2024, months.single, monthDays.single + shift);
      final common = DateTime.utc(
        2023,
        months.single,
        monthDays.single + shift,
      );
      final exists =
          DateTime.utc(2023, months.single, monthDays.single).month ==
          months.single;
      if (!exists || leap.month != common.month || leap.day != common.day) {
        return null;
      }
      months = [leap.month];
      monthDays = [leap.day];
    } else {
      return null;
    }
  }

  final byDay = <String>[];
  for (final token in rule.byDay) {
    final index = RecurrenceRule.weekdayCodes.indexOf(token);
    // "2TU" is not "the day after 1MO" in every month.
    if (index < 0) return null;
    byDay.add(RecurrenceRule.weekdayCodes[(index + shift) % 7]);
  }

  // Every month (or this date every year) on the start's own day.
  final plain =
      rule.byMonth.isEmpty &&
      rule.byMonthDay.isEmpty &&
      monthDays.length == 1 &&
      monthDays.single == startAt.day &&
      startAt.day <= 28;
  final weekStart = rule.weekStart;
  return rule.copyWith(
    byDay: byDay,
    byMonth: plain ? const [] : months,
    byMonthDay: plain ? const [] : monthDays,
    weekStart: weekStart == null ? null : (weekStart - 1 + shift) % 7 + 1,
  );
}

/// [day] moved by [shift] when every month has both days, else null. Only a
/// rule for which months do not matter may move between the 1st and the last.
int? _movedMonthDay(int day, int shift, {required bool acrossMonths}) {
  final moved = day + shift;
  if (day.abs() <= 28 && moved.abs() <= 28 && day.sign == moved.sign) {
    return moved;
  }
  if (!acrossMonths) return null;
  if (day > 0 && day <= 28 && moved <= 0) return moved - 1;
  if (day < 0 && day >= -28 && moved >= 0) return moved + 1;
  return null;
}
