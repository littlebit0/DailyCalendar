import 'package:uuid/uuid.dart';

/// ID of the event that '이 일정만' or '이후 일정' detaches when the occurrence
/// of [seriesId] starting at [start] is moved or edited. Both use the same ID,
/// so one occurrence is never detached twice.
String recurrenceMoveEventId(String seriesId, DateTime start) =>
    const Uuid().v5(
      Namespace.url.value,
      'daily:recurrence-move:$seriesId:${start.toIso8601String()}',
    );
