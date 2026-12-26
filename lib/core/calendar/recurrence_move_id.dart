import 'package:uuid/uuid.dart';

/// ID of the event that '이 일정만' or '이후 일정' detaches when the occurrence
/// of [seriesId] starting at [start] is moved or edited. Both use the same ID,
/// so one occurrence is never detached twice. [number] counts the times the
/// occurrence came back to the series and was detached again (#1355).
String recurrenceMoveEventId(
  String seriesId,
  DateTime start, {
  int number = 1,
}) => recurrenceDetachedEventId('move', seriesId, start, number: number);

/// The same for any [kind] of detaching: 'move' or 'completion'.
String recurrenceDetachedEventId(
  String kind,
  String seriesId,
  DateTime start, {
  int number = 1,
}) => const Uuid().v5(
  Namespace.url.value,
  'daily:recurrence-$kind:$seriesId:${start.toIso8601String()}'
  '${number == 1 ? '' : '#$number'}',
);
