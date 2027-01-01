import 'package:uuid/uuid.dart';

/// ID of the event that an occurrence of [seriesId] starting at [start] becomes
/// when it is completed, moved or edited. '이 일정만', '이후 일정' and a completion
/// use the same ID, so that one occurrence detached on two devices ends up as
/// one event (#1580). A changed series can bring a new occurrence to the same
/// start; that one gets the next [number] (#1355).
String detachedOccurrenceId(
  String seriesId,
  DateTime start, {
  int number = 1,
}) => _id('move', seriesId, start.toIso8601String(), number);

/// The ID a completed occurrence got until 4.3.1. Older versions still use it.
String legacyCompletionId(String seriesId, DateTime start, {int number = 1}) =>
    _id('completion', seriesId, start.toIso8601String(), number);

/// Every ID that the occurrence on the day of [start] can have been detached
/// with. The ID holds the local start time, and that differs when the time zone
/// of the device was another one then. [seriesStart] is the first start of the
/// series; its time of day is tried in every zone.
Iterable<String> detachedOccurrenceIds(
  String seriesId,
  DateTime start, {
  required DateTime seriesStart,
  int number = 1,
}) => _idsInEveryZone('move', seriesId, start, seriesStart, number);

/// The same for [legacyCompletionId].
Iterable<String> legacyCompletionIds(
  String seriesId,
  DateTime start, {
  required DateTime seriesStart,
  int number = 1,
}) => _idsInEveryZone('completion', seriesId, start, seriesStart, number);

Iterable<String> _idsInEveryZone(
  String kind,
  String seriesId,
  DateTime start,
  DateTime seriesStart,
  int number,
) sync* {
  yield _id(kind, seriesId, start.toIso8601String(), number);
  final day = DateTime.utc(start.year, start.month, start.day);
  final instant = seriesStart.toUtc();
  // All zones are whole quarters of an hour from UTC.
  for (var quarter = 0; quarter < 4 * 24; quarter++) {
    final wall = instant.add(Duration(minutes: 15 * quarter));
    final local = day.add(
      wall.difference(DateTime.utc(wall.year, wall.month, wall.day)),
    );
    yield _id(
      kind,
      seriesId,
      local.toIso8601String().replaceFirst('Z', ''),
      number,
    );
  }
}

/// The IDs that completing the occurrence of [seriesId] at the instant of
/// [start] gives, one pair for every time zone a device can have been in then.
/// No released version (up to 4.3.1) ever numbered the legacy one.
Iterable<({String legacy, String Function(int number) shared})> completionIds(
  String seriesId,
  DateTime start, {
  required bool allDay,
}) sync* {
  // All zones are whole quarters of an hour from UTC, -12 to +14 hours.
  final walls = allDay
      ? [start.toIso8601String()]
      : [
          for (var quarter = -12 * 4; quarter <= 14 * 4; quarter++)
            start
                .toUtc()
                .add(Duration(minutes: 15 * quarter))
                .toIso8601String()
                .replaceFirst('Z', ''),
        ];
  for (final wall in walls) {
    yield (
      legacy: _id('completion', seriesId, wall, 1),
      shared: (number) => _id('move', seriesId, wall, number),
    );
  }
}

/// ID of the single day that an '이후 일정' change to the series [movedId] split
/// off because the clock change shifted it (#1504). It follows from the series
/// alone, so that a sync finds the day when the series was replaced.
/// No released version (up to 4.3.1) splits off such a day, so none has an older
/// ID.
String shiftedDayId(String movedId) =>
    const Uuid().v5(Namespace.url.value, 'daily:recurrence-shifted:$movedId');

/// Whether [id] is one of the IDs above. Any other event has a random one.
bool isDetachedId(String id) => id.length == 36 && id[14] == '5';

String _id(String kind, String seriesId, String localStart, int number) =>
    const Uuid().v5(
      Namespace.url.value,
      'daily:recurrence-$kind:$seriesId:$localStart'
      '${number == 1 ? '' : '#$number'}',
    );
