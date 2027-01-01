import '../calendar_import/imported_recurrence.dart';

/// The name of a time zone with this device's clock changes, such as
/// `Asia/Seoul`, or null when no known one has them.
///
/// Dart only tells the offset, so the zones are compared with the device over
/// the coming years and since the first of [starts], where events that still
/// repeat began. Zones that share a clock all that time are interchangeable.
String? deviceTimeZoneName({
  Iterable<DateTime> starts = const [],
  Duration Function(DateTime utc)? offsetAt,
  DateTime? now,
}) {
  final today = (now ?? DateTime.now()).toUtc();
  // Older clocks are not in every time zone database.
  final from = starts.fold(
    today,
    (first, start) => start.isBefore(first) ? start.toUtc() : first,
  );
  final oldest = DateTime.utc(1970);
  final first = from.isBefore(oldest) ? oldest : from;
  final end = today.add(const Duration(days: 7 * 156));
  final offset = offsetAt ?? (utc) => utc.toLocal().timeZoneOffset;
  (int, Duration) sample(DateTime at) =>
      (at.millisecondsSinceEpoch, offset(at));
  final weekly = [
    for (var at = first; at.isBefore(end); at = at.add(const Duration(days: 7)))
      sample(at),
  ];
  // Weekly, at each start, and on both sides of each clock change: zones can
  // change on the same day at different hours, like Havana and Detroit.
  final samples = [
    for (final start in starts)
      if (!start.isBefore(oldest)) sample(start.toUtc()),
    ...weekly,
    for (var i = 1; i < weekly.length; i++)
      if (weekly[i - 1].$2 != weekly[i].$2)
        ..._clockChange(weekly[i - 1], weekly[i], offset),
  ];
  String? name;
  for (final zone in knownTimeZones) {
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

/// The last moment before the clock change between two samples, and the first
/// one after it.
List<(int, Duration)> _clockChange(
  (int, Duration) before,
  (int, Duration) after,
  Duration Function(DateTime utc) offset,
) {
  while (after.$1 - before.$1 > 1) {
    final middle = (before.$1 + after.$1) ~/ 2;
    final at = offset(DateTime.fromMillisecondsSinceEpoch(middle, isUtc: true));
    if (at == before.$2) {
      before = (middle, at);
    } else {
      after = (middle, at);
    }
  }
  return [before, after];
}
