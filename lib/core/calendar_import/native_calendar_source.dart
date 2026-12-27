import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'calendar_import_models.dart';

class NativeCalendarSource {
  NativeCalendarSource({MethodChannel? channel, String Function(String)? tr})
    : _channel = channel ?? const MethodChannel('daily/calendar_import'),
      _tr = tr ?? ((korean) => korean);

  final MethodChannel _channel;

  /// Names what the calendar app left without a title, in the app language.
  final String Function(String korean) _tr;

  bool get isSupported =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;

  CalendarImportProvider? get provider => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => CalendarImportProvider.apple,
    TargetPlatform.android => CalendarImportProvider.samsung,
    _ => null,
  };

  Future<List<ImportableCalendar>> listCalendars() async {
    final sourceProvider = provider;
    if (!isSupported || sourceProvider == null) {
      return const [];
    }
    final values = await _channel.invokeListMethod<Object?>('listCalendars');
    return (values ?? const [])
        .whereType<Map<Object?, Object?>>()
        .map((value) => _calendarFromMap(value, sourceProvider))
        .whereType<ImportableCalendar>()
        .toList(growable: false);
  }

  Future<List<ExternalCalendarEvent>> loadEvents(
    Iterable<ImportableCalendar> calendars,
  ) async {
    final selected = calendars.toList(growable: false);
    if (!isSupported || selected.isEmpty) {
      return const [];
    }
    final sourceProvider = provider;
    if (sourceProvider == null) {
      return const [];
    }
    final values = await _channel.invokeListMethod<Object?>('loadEvents', {
      'calendarIds': selected.map((calendar) => calendar.id).toList(),
    });
    final calendarColors = {
      for (final calendar in selected) calendar.id: calendar.colorValue,
    };
    return (values ?? const [])
        .whereType<Map<Object?, Object?>>()
        .map(
          (value) => _eventFromMap(
            value,
            sourceProvider,
            calendarColors[value['calendarId']],
          ),
        )
        .whereType<ExternalCalendarEvent>()
        .toList(growable: false);
  }

  ImportableCalendar? _calendarFromMap(
    Map<Object?, Object?> value,
    CalendarImportProvider provider,
  ) {
    final id = value['id'] as String?;
    final title = (value['title'] as String?)?.trim() ?? '';
    if (id == null || id.isEmpty) {
      return null;
    }
    return ImportableCalendar(
      id: id,
      title: title.isEmpty ? _tr('내 캘린더') : title,
      provider: provider,
      accountName: value['accountName'] as String?,
      colorValue: (value['colorValue'] as num?)?.toInt(),
    );
  }

  /// (first, step, count) runs of milliseconds.
  static Iterable<DateTime> _startsOfRuns(List<int> runs) sync* {
    for (var index = 0; index + 2 < runs.length; index += 3) {
      for (var nth = 0; nth < runs[index + 2]; nth++) {
        yield DateTime.fromMillisecondsSinceEpoch(
          runs[index] + nth * runs[index + 1],
        );
      }
    }
  }

  ExternalCalendarEvent? _eventFromMap(
    Map<Object?, Object?> value,
    CalendarImportProvider provider,
    int? colorValue,
  ) {
    final sourceId = value['sourceId'] as String?;
    final calendarId = value['calendarId'] as String?;
    final startMilliseconds = (value['startMilliseconds'] as num?)?.toInt();
    final endMilliseconds = (value['endMilliseconds'] as num?)?.toInt();
    if (sourceId == null ||
        sourceId.isEmpty ||
        calendarId == null ||
        startMilliseconds == null ||
        endMilliseconds == null) {
      return null;
    }
    final start = DateTime.fromMillisecondsSinceEpoch(startMilliseconds);
    var end = DateTime.fromMillisecondsSinceEpoch(endMilliseconds);
    if (!end.isAfter(start)) {
      end = start.add(const Duration(hours: 1));
    }
    final allDay = value['allDay'] as bool? ?? false;
    return ExternalCalendarEvent(
      sourceId: sourceId,
      calendarId: calendarId,
      provider: provider,
      title: ((value['title'] as String?)?.trim().isNotEmpty ?? false)
          ? (value['title'] as String).trim()
          : _tr('제목 없음'),
      memo: value['memo'] as String?,
      location: value['location'] as String?,
      url: value['url'] as String?,
      startAt: start,
      endAt: end,
      allDay: allDay,
      recurrenceRule: value['recurrenceRule'] as String?,
      timeZone: value['timeZone'] as String?,
      // Android sends the starts of removed or moved occurrences; Daily's
      // repeat rule excludes whole local days.
      excludedDates:
          (value['excludedMilliseconds'] as List<Object?>? ?? const [])
              .whereType<num>()
              .map((value) {
                final at = DateTime.fromMillisecondsSinceEpoch(value.toInt());
                return DateTime(at.year, at.month, at.day);
              })
              .toSet()
              .toList()
            ..sort(),
      // iOS sends every start of a repeating event instead.
      occurrenceStarts: switch (value['occurrenceRuns']) {
        final List<Object?> runs when runs.isNotEmpty => _startsOfRuns(
          runs.whereType<num>().map((value) => value.toInt()).toList(),
        ),
        _ => null,
      },
      previousSourceId: value['previousSourceId'] as String?,
      colorValue: colorValue,
      reminderMinutesBeforeList:
          (value['reminderMinutesBeforeList'] as List<Object?>? ?? const [])
              .whereType<num>()
              .map((value) => value.toInt())
              // An all-day reminder is counted from 00:00, so one later that
              // day is negative until the import service converts it.
              .where((value) => allDay || value >= 0)
              .toSet()
              .toList()
            ..sort(),
    );
  }
}
