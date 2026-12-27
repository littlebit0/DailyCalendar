import 'dart:convert';

import '../../../core/sync/sync_version.dart';
import '../../../core/lms/lms_models.dart';

import 'app_database.dart';
import 'stored_all_day_dates.dart';
import '../domain/alarm_triggers.dart';
import '../domain/calendar_event.dart';
import '../domain/event_category.dart';
import '../domain/recurrence_rule.dart';

/// Null for a damaged value too: one such row must not fail the whole query.
/// An `lms:` event without it is hidden, never uploaded, and filled again by
/// the next LMS sync.
LmsEventMetadata? _lmsMetadataFromJson(String? raw) {
  if (raw == null) return null;
  try {
    return LmsEventMetadata.fromJson(
      Map<String, Object?>.from(jsonDecode(raw) as Map),
    );
  } on Object {
    return null;
  }
}

extension EventRecordMapper on EventRecord {
  /// With [savedCategories], a category stored as a bare id takes its name from
  /// the settings. [repairMisread] also puts an event back in the imported
  /// category it was saved out of (#1534); sync reads leave that out, because
  /// a changed category without a newer change time would not settle.
  /// [otherSide] is for this method's own second reading of an all-day row.
  CalendarEvent toDomain({
    DateTime? occurrenceStart,
    List<EventCategory> Function()? savedCategories,
    bool repairMisread = false,
    bool otherSide = false,
  }) {
    final dates = allDay
        ? storedAllDayDates(
            startAt,
            endAt,
            recurrenceUntil,
            otherSide: otherSide,
          )
        : (start: startAt, end: endAt, until: recurrenceUntil);
    final baseStart = occurrenceStart ?? dates.start;
    final duration = dates.end.difference(dates.start);
    final mappedCategory = EventCategory.fromStored(
      category,
      colorValue: colorValue,
    );
    // Only schema 13+ code writes these columns, so they are trusted as-is.
    // Native partial updates (Siri moving start_at) leave the legacy alarm
    // columns stale; the representative is recomputed from the lists.
    final alarmMinutesList = decodeAlarmMinutesList(alarmMinutesBeforeList);
    final alarmCustomList = decodeAlarmCustomList(alarmCustomAtList);
    final event = CalendarEvent(
      id: id,
      occurrenceId: occurrenceStart == null
          ? null
          : '$id@${occurrenceStart.toIso8601String()}',
      title: title,
      memo: memo,
      location: location,
      url: url,
      weather: weather,
      lms: _lmsMetadataFromJson(lmsMetadata),
      startAt: baseStart,
      endAt: baseStart.add(duration),
      allDay: allDay,
      category: mappedCategory,
      colorValue: colorValue,
      reminderMinutesBeforeList: _reminderMinutesFromJson(
        reminderMinutesBeforeList,
        reminderMinutesBefore,
      ),
      recurrence: RecurrenceRule.withDetailsJson(
        RecurrenceRule(
          frequency: RecurrenceFrequency.fromName(recurrenceFrequency),
          interval: recurrenceInterval,
          until: dates.until,
          count: recurrenceCount,
          anchorDay: recurrenceAnchorDay,
          excludedDates: _excludedDatesFromJson(recurrenceExcludedDates),
        ),
        recurrenceDetails,
      ),
      createdAt: createdAt,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
      deviceId: deviceId,
      syncStatus: syncStatus,
      showDday: showDday,
      completed: completed,
      alarmEnabled: alarmEnabled,
      allDayAlarmMinutes: allDayAlarmMinutes,
      alarmMinutesBefore: alarmMinutesBefore,
      alarmCustomAt: alarmCustomAt,
      alarmMinutesBeforeList: alarmMinutesList,
      alarmCustomAtList: alarmCustomList,
      showOvernightOnFollowingDays: showOvernightOnFollowingDays,
      holiday: mappedCategory.id == EventCategory.holiday.id,
    ).normalizeAllDayBounds();
    var restored = restoreSyncTimestamps(
      event,
      syncTimestampDetails,
      storedCategory: category,
    );
    // The values this app signed tell which side of the date line they mean.
    if (allDay &&
        !otherSide &&
        hasOtherSide(startAt) &&
        !syncTimestampsMatch(restored, syncTimestampDetails)) {
      final other = toDomain(occurrenceStart: occurrenceStart, otherSide: true);
      if (syncTimestampsMatch(other, syncTimestampDetails)) restored = other;
    }
    if (savedCategories == null || restored.holiday) return restored;
    final read = restored.category;
    final wasMisread =
        repairMisread &&
        EventCategory.isImportedId(read.label) &&
        read.id == EventCategory.misreadId(read.label);
    final nameMissing =
        // The row had no category identity of its own.
        identical(read, mappedCategory) ||
        (repairMisread &&
            (read.label == '분류' || read.label == EventCategory.basic.label));
    if (!wasMisread && !nameMissing) return restored;
    final categoryId = wasMisread ? read.label : read.id;
    for (final saved in savedCategories()) {
      if (saved.id != categoryId) continue;
      if (saved.label == read.label && saved.locked == read.locked) break;
      return restored.copyWith(
        category: saved.copyWith(colorValue: read.colorValue),
      );
    }
    return restored;
  }

  List<DateTime> _excludedDatesFromJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      return decoded
          .whereType<String>()
          .map(DateTime.tryParse)
          .whereType<DateTime>()
          .map((date) => DateTime(date.year, date.month, date.day))
          .toList();
    } on Object {
      return const [];
    }
  }

  List<int> _reminderMinutesFromJson(String raw, int? legacyValue) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final values = normalizeReminderMinutes(decoded.whereType<int>());
        if (values.isNotEmpty || legacyValue == null) {
          return values;
        }
      }
    } on Object {
      // Fall back to the legacy single reminder column below.
    }
    return legacyValue == null
        ? const <int>[]
        : normalizeReminderMinutes([legacyValue]);
  }
}
