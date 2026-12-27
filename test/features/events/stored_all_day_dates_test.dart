import 'package:daily/core/calendar_import/imported_recurrence.dart';
import 'package:daily/features/events/data/stored_all_day_dates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// #1350. Runs in whatever zone the computer is in; CI also uses New York.
void main() {
  tz_data.initializeTimeZones();

  DateTime saved(tz.Location zone, DateTime date) =>
      DateTime.fromMillisecondsSinceEpoch(
        tz.TZDateTime(
          zone,
          date.year,
          date.month,
          date.day,
        ).millisecondsSinceEpoch,
      );

  test('a date saved in any time zone is read back as that date', () {
    var checked = 0;
    for (final zone in knownTimeZones) {
      // A research station, and the only zone that moves its clock two hours.
      if (zone.name == 'Antarctica/Troll') continue;
      for (var day = 1; day <= 366; day += 3) {
        final date = DateTime(2026, 1, day);
        final end = DateTime(2026, 1, day + 3);
        final until = DateTime(2026, 1, day + 200);
        final start = saved(zone, date);
        // One instant, two dates a day apart: decided by the signed values.
        if (hasOtherSide(start)) {
          final readings = [
            for (final otherSide in [false, true])
              storedAllDayDates(
                start,
                saved(zone, end),
                saved(zone, until),
                otherSide: otherSide,
              ),
          ];
          expect(readings, contains((start: date, end: end, until: until)));
          continue;
        }
        expect(
          storedAllDayDates(start, saved(zone, end), saved(zone, until)),
          (start: date, end: end, until: until),
          reason: '${zone.name} $date',
        );
        checked++;
      }
    }
    expect(checked, greaterThan(50000));
  });

  test('Hawaii and New Zealand win over the zones a day apart', () {
    final date = DateTime(2026, 12, 25);
    for (final name in ['Pacific/Honolulu', 'Pacific/Auckland']) {
      final start = saved(tz.getLocation(name), date);
      final local = start.toLocal();
      if (DateTime(local.year, local.month, local.day) == local) continue;
      final end = start.add(const Duration(days: 1));
      expect(storedAllDayDates(start, end, null).start, date, reason: name);
    }
  });

  test('daylight saving after 2037 is known too', () {
    // The zone data ends there, so these midnights are written out.
    final start = DateTime.utc(2045, 3, 1).toLocal();
    final read = storedAllDayDates(
      start,
      start.add(const Duration(days: 1)),
      DateTime.utc(2045, 6, 30, 23).toLocal(),
    );
    expect(read.start, DateTime(2045, 3));
    expect(read.until, DateTime(2045, 7));
  });

  test(
    'a start with a time, as Siri stored it, keeps the date it has here',
    () {
      final date = DateTime(2026, 12, 25);
      for (var hour = 1; hour < 24; hour++) {
        final start = DateTime(2026, 12, 25, hour);
        for (final end in [
          start.add(const Duration(hours: 1)),
          if (hour > 1 && hour < 23) DateTime(2026, 12, 26),
        ]) {
          final read = storedAllDayDates(start, end, null);
          expect(read.start, date, reason: '$start $end');
          expect(read.end, DateTime(end.year, end.month, end.day));
        }
      }
    },
  );

  test('an end with a time keeps the date it has here', () {
    final start = DateTime(2026, 12, 25);
    for (final time in [
      DateTime(2026, 12, 27, 15),
      DateTime(2026, 12, 27, 1),
      DateTime(2026, 12, 27, 22),
      DateTime(2026, 12, 27, 23),
      DateTime(2026, 12, 27, 23, 59, 59),
    ]) {
      final read = storedAllDayDates(start, time, time);
      expect(read.start, start);
      expect(read.end, DateTime(2026, 12, 27), reason: '$time');
      expect(read.until, DateTime(2026, 12, 27), reason: '$time');
    }
  });
}
