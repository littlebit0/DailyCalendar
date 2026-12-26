import 'calendar_event.dart';
import 'recurrence_rule.dart';

/// When an event happens: its first start and end, and how it repeats.
///
/// The sync keeps the schedule a series had when this device and Drive last
/// agreed, to tell which side changed which part since then (#1578).
class EventSchedule {
  const EventSchedule({
    required this.startAt,
    required this.endAt,
    required this.allDay,
    required this.recurrence,
  });

  EventSchedule.of(CalendarEvent event)
    : startAt = event.startAt,
      endAt = event.endAt,
      allDay = event.allDay,
      recurrence = event.recurrence;

  final DateTime startAt;
  final DateTime endAt;
  final bool allDay;
  final RecurrenceRule recurrence;

  Map<String, Object?> toJson() => {
    'startAt': _write(startAt),
    'endAt': _write(endAt),
    'allDay': allDay,
    'frequency': recurrence.frequency.name,
    'interval': recurrence.interval,
    'until': recurrence.until == null ? null : _writeDay(recurrence.until!),
    'count': recurrence.count,
    'anchorDay': recurrence.anchorDay,
    'details': recurrence.detailsJson,
    'excluded': recurrence.excludedDates.map(_writeDay).toList(),
  };

  static EventSchedule? tryFromJson(Object? json) {
    try {
      final data = json as Map<String, Object?>;
      return EventSchedule(
        startAt: _read(data['startAt']! as String),
        endAt: _read(data['endAt']! as String),
        allDay: data['allDay']! as bool,
        recurrence: RecurrenceRule.withDetailsJson(
          RecurrenceRule(
            frequency: RecurrenceFrequency.fromName(
              data['frequency']! as String,
            ),
            interval: data['interval']! as int,
            until: data['until'] == null
                ? null
                : DateTime.parse(data['until']! as String),
            count: data['count'] as int?,
            anchorDay: data['anchorDay'] as int?,
            excludedDates: [
              for (final day in data['excluded']! as List)
                DateTime.parse(day as String),
            ],
          ),
          data['details'],
        ),
      );
    } on Object {
      return null;
    }
  }

  // All-day bounds are dates; a time zone change must not shift them.
  String _write(DateTime value) =>
      allDay ? _writeDay(value) : value.toUtc().toIso8601String();
  static DateTime _read(String value) => DateTime.parse(value).toLocal();

  static String _writeDay(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

/// [EventSchedule] of a Drive version, and when that version was made.
typedef SeriesBase = ({EventSchedule schedule, DateTime changedAt});

/// One occurrence that one device moved with '이후 일정', which [ended] the series
/// there, and another with '이 일정만', which left it [open]. Both use
/// [detachedId] for what they made of it. The end was chosen while only the
/// event created at [createdAt] was here; null when neither was.
typedef ContestedSplit = ({
  String seriesId,
  String detachedId,
  DateTime? createdAt,
  EventSchedule ended,
  EventSchedule open,
});

/// Device-local store of the last version of each repeating event that this
/// device and [account]'s Drive had in common. Never uploaded.
abstract interface class SeriesBaseStore {
  /// Runs a merge and the [saveSeriesBases] for it as one transaction.
  Future<T> atomically<T>(Future<T> Function() action);

  Future<Map<String, SeriesBase>> seriesBases(
    Iterable<String> ids,
    String account,
  );

  /// Records that Drive now holds exactly [events].
  Future<void> saveSeriesBases(Iterable<CalendarEvent> events, String account);

  /// Records every synced series without a base, for the first sync after an
  /// app update.
  Future<void> addMissingSeriesBases(String account);

  Future<List<ContestedSplit>> contestedSplits(
    Iterable<String> detachedIds,
    String account,
  );

  Future<void> saveContestedSplit(ContestedSplit split, String account);

  Future<void> removeContestedSplit(String detachedId);
}
