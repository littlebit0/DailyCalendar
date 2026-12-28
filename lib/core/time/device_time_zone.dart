import 'package:timezone/timezone.dart' as tz;

import '../calendar_import/imported_recurrence.dart';

/// The name of a time zone with this device's clock changes, such as
/// `Asia/Seoul`, or null when no known one has them.
///
/// Dart only tells the offset, so the zones are compared with the device over
/// the coming years. Zones that share a clock are interchangeable here.
String? deviceTimeZoneName({
  Iterable<tz.Location>? zones,
  Duration Function(DateTime utc)? offsetAt,
  DateTime? now,
}) {
  final start = (now ?? DateTime.now()).toUtc();
  final offset = offsetAt ?? (utc) => utc.toLocal().timeZoneOffset;
  // Weekly over three years, which holds each clock change to its week.
  final samples = [
    for (var week = 0; week < 156; week++)
      () {
        final at = start.add(Duration(days: 7 * week));
        return (at.millisecondsSinceEpoch, offset(at));
      }(),
  ];
  String? name;
  for (final zone in zones ?? knownTimeZones) {
    if (!samples.every(
      (sample) => zone.timeZone(sample.$1).offset == sample.$2,
    )) {
      continue;
    }
    // A place rather than `ROK` or `Etc/GMT-9`, whose data may be missing
    // elsewhere.
    if (zone.name.contains('/') && !zone.name.startsWith('Etc/')) {
      return zone.name;
    }
    name ??= zone.name;
  }
  return name;
}
