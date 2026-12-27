import 'package:uuid/uuid.dart';

/// ID of the event that '이 일정만' or '이후 일정' detaches when the occurrence
/// of [seriesId] starting at [start] is moved or edited. Both use the same ID,
/// so one occurrence is never detached twice. A changed series can bring a new
/// occurrence to the same start; that one gets the next [number] (#1355).
String recurrenceMoveEventId(
  String seriesId,
  DateTime start, {
  int number = 1,
}) => _moveId(seriesId, start.toIso8601String(), number);

/// Every ID that the occurrence on the day of [start] can have been detached
/// with. The ID holds the local start time, and that differs when the time zone
/// of the device was another one then. [seriesStart] is the first start of the
/// series; its time of day is tried in every zone.
Iterable<String> recurrenceMoveEventIds(
  String seriesId,
  DateTime start, {
  required DateTime seriesStart,
  int number = 1,
}) sync* {
  yield recurrenceMoveEventId(seriesId, start, number: number);
  final day = DateTime.utc(start.year, start.month, start.day);
  final instant = seriesStart.toUtc();
  // All zones are whole quarters of an hour from UTC.
  for (var quarter = 0; quarter < 4 * 24; quarter++) {
    final wall = instant.add(Duration(minutes: 15 * quarter));
    final local = day.add(
      wall.difference(DateTime.utc(wall.year, wall.month, wall.day)),
    );
    yield _moveId(
      seriesId,
      local.toIso8601String().replaceFirst('Z', ''),
      number,
    );
  }
}

String _moveId(String seriesId, String localStart, int number) =>
    const Uuid().v5(
      Namespace.url.value,
      'daily:recurrence-move:$seriesId:$localStart'
      '${number == 1 ? '' : '#$number'}',
    );
