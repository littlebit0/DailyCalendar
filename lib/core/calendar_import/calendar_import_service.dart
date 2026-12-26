import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../features/events/application/event_command_service.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_category.dart';
import '../../features/events/domain/event_deletion.dart';
import '../../features/events/domain/event_repository.dart';
import '../../features/events/domain/recurrence_rule.dart';
import '../settings/settings_repository.dart';
import 'calendar_import_models.dart';
import 'google_calendar_source.dart';
import 'imported_recurrence.dart';
import 'native_calendar_source.dart';

/// A required update was detected before the import committed anything further.
class CalendarImportCancelled implements Exception {
  const CalendarImportCancelled();
}

class CalendarImportService {
  CalendarImportService({
    required NativeCalendarSource nativeSource,
    required GoogleCalendarSource googleSource,
    required EventRepository eventRepository,
    required EventCommandService eventCommandService,
    required SettingsRepository settingsRepository,
    bool Function()? blocked,
  }) : _blocked = blocked,
       _nativeSource = nativeSource,
       _googleSource = googleSource,
       _eventRepository = eventRepository,
       _eventCommandService = eventCommandService,
       _settingsRepository = settingsRepository;

  final NativeCalendarSource _nativeSource;
  final GoogleCalendarSource _googleSource;
  final EventRepository _eventRepository;
  final EventCommandService _eventCommandService;
  final SettingsRepository _settingsRepository;
  final bool Function()? _blocked;

  bool get _isBlocked => _blocked?.call() ?? false;

  void _checkNotBlocked() {
    if (_isBlocked) throw const CalendarImportCancelled();
  }

  NativeCalendarSource get nativeSource => _nativeSource;

  Future<List<ImportableCalendar>> listNativeCalendars() =>
      _nativeSource.listCalendars();

  Future<List<ImportableCalendar>> listGoogleCalendars() =>
      _googleSource.listCalendars();

  void endGoogleImportSession() => _googleSource.endImportSession();

  /// Google, Apple and Android calendars count an all-day event's reminder in
  /// minutes before 00:00 of its start date, while Daily counts it back from
  /// the all-day reminder time. Timed events need no change. A reminder later
  /// than the all-day reminder time has no representation and is left out.
  // shortcut: stored relative to the all-day reminder time at import, so changing that setting later shifts these reminders too; keeping them exact needs a 00:00-based reminder field in the event schema.
  static List<int> allDayReminderMinutes(
    List<int> minutes, {
    required int hour,
    required int minute,
  }) {
    final offset = hour * 60 + minute;
    return [
      for (final value in minutes)
        if (value + offset >= 0) value + offset,
    ];
  }

  Future<CalendarImportResult> importCalendars(
    Iterable<ImportableCalendar> calendars,
  ) async {
    _checkNotBlocked();
    final selected = calendars.toList(growable: false);
    final nativeCalendars = selected
        .where((calendar) => calendar.provider != CalendarImportProvider.google)
        .toList(growable: false);
    final googleCalendars = selected
        .where((calendar) => calendar.provider == CalendarImportProvider.google)
        .toList(growable: false);
    final failures = <(ImportableCalendar, Object, StackTrace)>[];
    void failed(ImportableCalendar calendar, Object error) =>
        failures.add((calendar, error, StackTrace.current));
    // One unreadable calendar does not hold back the others.
    Future<List<ExternalCalendarEvent>> read(
      List<ImportableCalendar> calendars,
      Future<List<ExternalCalendarEvent>> Function() load,
    ) async {
      try {
        return await load();
      } on Object catch (error, stackTrace) {
        failures.addAll([
          for (final calendar in calendars) (calendar, error, stackTrace),
        ]);
        return const [];
      }
    }

    final events = <ExternalCalendarEvent>[
      ...await read(
        nativeCalendars,
        () => _nativeSource.loadEvents(nativeCalendars),
      ),
      ...await read(
        googleCalendars,
        () => _googleSource.loadEvents(googleCalendars, onFailed: failed),
      ),
    ];
    _checkNotBlocked();
    if (failures.isNotEmpty && failures.length == selected.length) {
      final (_, error, stackTrace) = failures.first;
      Error.throwWithStackTrace(error, stackTrace);
    }
    final failedKeys = {
      for (final (calendar, _, _) in failures) calendar.selectionKey,
    };
    final categoriesByCalendar = await _ensureImportedCategories([
      for (final calendar in selected)
        if (!failedKeys.contains(calendar.selectionKey)) calendar,
    ]);

    var skipped = 0;
    final now = DateTime.now();
    final deviceId = await _settingsRepository.deviceId();
    final settings = _settingsRepository.load();
    final pending = <CalendarEvent>[];
    for (final external in events) {
      try {
        final id = externalEventId(external);
        if (await _eventRepository.findById(id) != null ||
            await _importedUnderPreviousId(external)) {
          skipped += 1;
          continue;
        }
        final event = CalendarEvent(
          id: id,
          title: external.title,
          memo: external.memo,
          location: external.location,
          url: external.url,
          startAt: external.startAt,
          endAt: external.endAt,
          allDay: external.allDay,
          category:
              categoriesByCalendar[_calendarKey(
                external.provider,
                external.calendarId,
              )] ??
              EventCategory.basic,
          colorValue:
              categoriesByCalendar[_calendarKey(
                    external.provider,
                    external.calendarId,
                  )]
                  ?.colorValue ??
              external.colorValue ??
              EventCategory.basic.colorValue,
          reminderMinutesBeforeList: external.allDay
              ? allDayReminderMinutes(
                  external.reminderMinutesBeforeList,
                  hour: settings.allDayReminderHour,
                  minute: settings.allDayReminderMinute,
                )
              : external.reminderMinutesBeforeList,
          recurrence: keepingSourceOccurrences(
            importedRecurrence(
              external.recurrenceRule,
              startAt: external.startAt,
              allDay: external.allDay,
              timeZone: external.timeZone,
            ).copyWith(excludedDates: external.excludedDates),
            external,
          ),
          createdAt: now,
          updatedAt: now,
          deviceId: deviceId,
          syncStatus: 'pending',
        );
        pending.add(event);
      } on Object {
        // Invalid source records are counted after the valid batch is saved.
      }
    }
    _checkNotBlocked();
    // The event service stops before each write once an update is required;
    // what it already saved keeps its reminder, alarm and upload.
    final invalid = events.length - skipped - pending.length;
    // A deletion that was compacted out of the event table is only visible in
    // the write transaction; neither it nor a row saved meanwhile is replaced.
    final recordedDeletions = <String>{};
    var keptExisting = 0;
    final importedIds = await _eventCommandService.importBatch(
      pending,
      skippedDeleted: recordedDeletions,
      resolveLatest: (local, incoming) {
        if (local == null) return incoming;
        keptExisting += 1;
        return null;
      },
    );
    final skippedInWrite = recordedDeletions.length + keptExisting;
    skipped += skippedInWrite;
    return CalendarImportResult(
      imported: importedIds.length,
      skipped: skipped,
      failed: invalid + pending.length - importedIds.length - skippedInWrite,
      unsupportedRecurrence: pending
          .where(
            (event) =>
                importedIds.contains(event.id) &&
                event.recurrence.rawRule != null,
          )
          .length,
      failedCalendars: [
        for (final (calendar, _, _) in failures) calendar.title,
      ],
    );
  }

  Future<Map<String, EventCategory>> _ensureImportedCategories(
    List<ImportableCalendar> calendars,
  ) async {
    final settings = _settingsRepository.load();
    final existingById = {
      for (final category in settings.categories) category.id: category,
    };
    final imported = <String, EventCategory>{};
    final replacements = <String, EventCategory>{};
    for (final calendar in calendars) {
      final categoryId = importedCategoryId(calendar);
      final category =
          existingById[categoryId] ??
          EventCategory(
            id: categoryId,
            label: calendar.title.trim().isEmpty
                ? calendar.provider.label
                : calendar.title.trim(),
            colorValue: calendar.colorValue ?? EventCategory.basic.colorValue,
          );
      imported[_calendarKey(calendar.provider, calendar.id)] = category;
      replacements[category.id] = category;
    }
    if (replacements.isEmpty) {
      return imported;
    }

    final categories = <EventCategory>[
      for (final category in settings.categories)
        replacements.remove(category.id) ?? category,
      ...replacements.values,
    ];
    final changed =
        categories.length != settings.categories.length ||
        List.generate(categories.length, (index) => index).any(
          (index) =>
              categories[index].id != settings.categories[index].id ||
              categories[index].label != settings.categories[index].label ||
              categories[index].colorValue !=
                  settings.categories[index].colorValue,
        );
    if (changed) {
      await _settingsRepository.save(
        settings.copyWith(categories: categories),
        changedFrom: settings,
      );
    }
    return imported;
  }

  static String importedCategoryId(ImportableCalendar calendar) {
    final value = _calendarKey(calendar.provider, calendar.id);
    return 'import_${sha256.convert(utf8.encode(value)).toString().substring(0, 16)}';
  }

  static String _calendarKey(
    CalendarImportProvider provider,
    String calendarId,
  ) => '${provider.name}:$calendarId';

  /// Whether an earlier version imported [event], also when it was deleted since.
  Future<bool> _importedUnderPreviousId(ExternalCalendarEvent event) async {
    final sourceId = event.previousSourceId;
    if (sourceId == null) return false;
    final id = externalEventId(event, sourceId: sourceId);
    final stored = await _eventRepository.findById(id);
    // A series under that id is the one the occurrence was moved out of.
    if (stored != null) return !stored.recurrence.isRepeating;
    return switch (_eventRepository) {
      final EventSyncMaintenance maintenance =>
        (await maintenance.deletionRecords()).any((record) => record.id == id),
      _ => false,
    };
  }

  static String externalEventId(
    ExternalCalendarEvent event, {
    String? sourceId,
  }) {
    final value = [
      'daily-calendar-import-v1',
      event.provider.name,
      event.calendarId,
      sourceId ?? event.sourceId,
    ].join('\u001f');
    final hex = sha256.convert(utf8.encode(value)).toString().substring(0, 32);
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  /// Reads the rule's own words, in the source calendar's dates. To store a
  /// series on this device use [importedRecurrence].
  ///
  /// [startAt] is the series start; a non-Monday WKST is only representable
  /// when it matches the start weekday, which is where the app's weeks begin.
  static RecurrenceRule recurrenceFromRrule(String? raw, {DateTime? startAt}) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) {
      return const RecurrenceRule();
    }
    final body = value.startsWith('RRULE:') ? value.substring(6) : value;
    final fields = <String, String>{};
    for (final field in body.split(';')) {
      final separator = field.indexOf('=');
      if (separator <= 0) {
        continue;
      }
      fields[field.substring(0, separator).toUpperCase()] = field.substring(
        separator + 1,
      );
    }
    final frequency = switch (fields['FREQ']?.toUpperCase()) {
      'DAILY' => RecurrenceFrequency.daily,
      'WEEKLY' => RecurrenceFrequency.weekly,
      'MONTHLY' => RecurrenceFrequency.monthly,
      'YEARLY' => RecurrenceFrequency.yearly,
      _ => RecurrenceFrequency.none,
    };
    if (frequency == RecurrenceFrequency.none) {
      // HOURLY/MINUTELY/SECONDLY (or garbage) cannot be represented: keep the
      // text instead of silently treating the event as a plain single event.
      return fields.containsKey('FREQ')
          ? RecurrenceRule(rawRule: body)
          : const RecurrenceRule();
    }
    final interval = int.tryParse(fields['INTERVAL'] ?? '') ?? 1;
    final count = int.tryParse(fields['COUNT'] ?? '');
    final days = _rruleList(fields['BYDAY']);
    final monthDays = _rruleInts(fields['BYMONTHDAY']);
    final months = _rruleInts(fields['BYMONTH']);
    final positions = _rruleInts(fields['BYSETPOS']);
    final dayPattern = RegExp(r'^[+-]?\d{0,2}(MO|TU|WE|TH|FR|SA|SU)$');
    final hasOrdinal = days.any((day) => RegExp(r'\d').hasMatch(day));
    final unsupported =
        fields.containsKey('BYWEEKNO') ||
        fields.containsKey('BYYEARDAY') ||
        fields.containsKey('BYHOUR') ||
        fields.containsKey('BYMINUTE') ||
        fields.containsKey('BYSECOND') ||
        days.any((day) => !dayPattern.hasMatch(day)) ||
        monthDays.any((day) => day == 0 || day.abs() > 31) ||
        months.any((month) => month < 1 || month > 12) ||
        // Ordinal weekdays only mean something in a month (or a year with a
        // month); BYSETPOS needs a set to pick from.
        (hasOrdinal &&
            frequency != RecurrenceFrequency.monthly &&
            !(frequency == RecurrenceFrequency.yearly && months.isNotEmpty)) ||
        (positions.isNotEmpty && days.isEmpty && monthDays.isEmpty) ||
        (frequency == RecurrenceFrequency.yearly &&
            days.isNotEmpty &&
            months.isEmpty) ||
        // A week start other than Monday (the default) or the start weekday
        // changes which days share a week.
        (frequency == RecurrenceFrequency.weekly &&
            interval > 1 &&
            !_weekStartSupported(fields['WKST'], startAt));
    if (unsupported) {
      return RecurrenceRule(rawRule: body);
    }
    // RFC 5545 skips months/years without the start day (31st, Feb 29th);
    // a simple app rule would clamp to the month end instead (#97, #954).
    final skipsMissingDay =
        startAt != null &&
        startAt.day >= 29 &&
        days.isEmpty &&
        monthDays.isEmpty &&
        (frequency == RecurrenceFrequency.monthly ||
            frequency == RecurrenceFrequency.yearly);
    return RecurrenceRule(
      frequency: frequency,
      interval: interval < 1 ? 1 : interval,
      until: _rruleDate(fields['UNTIL']),
      count: count != null && count > 0 ? count : null,
      byDay: days,
      byMonthDay: skipsMissingDay ? [startAt.day] : monthDays,
      byMonth:
          skipsMissingDay &&
              frequency == RecurrenceFrequency.yearly &&
              months.isEmpty
          ? [startAt.month]
          : months,
      bySetPos: positions,
      // RFC 5545 weeks start on WKST (Monday when absent), not on the start
      // weekday the app assumes for its own rules.
      weekStart: frequency == RecurrenceFrequency.weekly && interval > 1
          ? _weekStart(fields['WKST'])
          : null,
    );
  }

  static int _weekStart(String? wkst) {
    final index = RecurrenceRule.weekdayCodes.indexOf(
      wkst?.trim().toUpperCase() ?? 'MO',
    );
    return index < 0 ? DateTime.monday : index + 1;
  }

  static bool _weekStartSupported(String? wkst, DateTime? startAt) {
    final code = wkst?.trim().toUpperCase() ?? 'MO';
    if (code == 'MO') return true;
    const codes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
    return startAt != null && codes[startAt.weekday - 1] == code;
  }

  static List<String> _rruleList(String? value) => value == null
      ? const []
      : [
          for (final part in value.split(','))
            if (part.trim().isNotEmpty) part.trim().toUpperCase(),
        ];

  static List<int> _rruleInts(String? value) => [
    for (final part in _rruleList(value))
      if (int.tryParse(part) != null) int.parse(part),
  ];

  static DateTime? _rruleDate(String? value) {
    if (value == null || value.isEmpty) {
      return null;
    }
    if (value.length == 8) {
      final year = int.tryParse(value.substring(0, 4));
      final month = int.tryParse(value.substring(4, 6));
      final day = int.tryParse(value.substring(6, 8));
      if (year != null && month != null && day != null) {
        return DateTime(year, month, day);
      }
    }
    final match = RegExp(
      r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z?$',
    ).firstMatch(value);
    if (match == null) {
      return null;
    }
    final values = [
      for (var index = 1; index <= 6; index++) int.parse(match[index]!),
    ];
    final construct = value.endsWith('Z') ? DateTime.utc : DateTime.new;
    return construct(
      values[0],
      values[1],
      values[2],
      values[3],
      values[4],
      values[5],
    ).toLocal();
  }
}
