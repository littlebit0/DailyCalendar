import 'package:uuid/uuid.dart';

/// ID of the event that an occurrence of [seriesId] starting at [start] becomes
/// when it is completed, moved or edited. '이 일정만', '이후 일정' and a completion
/// use the same ID, so that one occurrence detached on two devices ends up as
/// one event (#1580). [number] counts the times the occurrence came back to the
/// series and was detached again (#1355).
String detachedOccurrenceId(
  String seriesId,
  DateTime start, {
  int number = 1,
}) => _id('move', seriesId, start, number);

/// The ID a completed occurrence got until 4.3.1. Older versions still use it.
String legacyCompletionId(String seriesId, DateTime start, {int number = 1}) =>
    _id('completion', seriesId, start, number);

String _id(String kind, String seriesId, DateTime start, int number) =>
    const Uuid().v5(
      Namespace.url.value,
      'daily:recurrence-$kind:$seriesId:${start.toIso8601String()}'
      '${number == 1 ? '' : '#$number'}',
    );
