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
  // Weekly, which holds each clock change to its week, and at each start.
  (int, Duration) sample(DateTime at) =>
      (at.millisecondsSinceEpoch, offset(at));
  final samples = [
    for (final start in starts)
      if (!start.isBefore(oldest)) sample(start.toUtc()),
    for (var at = first; at.isBefore(end); at = at.add(const Duration(days: 7)))
      sample(at),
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
