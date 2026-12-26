import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The real command service on an in-memory database, with recording
/// notification and sync services.
class EventCommandHarness {
  EventCommandHarness._(this.database, this.repository, this.settings) {
    commands = EventCommandService(
      repository: repository,
      settingsRepository: settings,
      notificationService: notifications,
      syncService: sync,
    );
  }

  static Future<EventCommandHarness> create({
    SettingsRepository Function(SharedPreferences preferences)? settings,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final preferences = await SharedPreferences.getInstance();
    return EventCommandHarness._(
      database,
      DriftEventRepository(database),
      settings?.call(preferences) ??
          SettingsRepository(preferences: preferences),
    );
  }

  final AppDatabase database;
  final DriftEventRepository repository;
  final SettingsRepository settings;
  final notifications = RecordingNotifications();
  final sync = RecordingSync();
  late final EventCommandService commands;

  /// Live occurrences whose start falls on [day].
  Future<List<CalendarEvent>> on(DateTime day) async {
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day + 1);
    return [
      for (final event in await repository.eventsInRange(start, end))
        if (!event.startAt.isBefore(start)) event,
    ];
  }

  /// The occurrence the calendar shows for series [id] on [day].
  Future<CalendarEvent> occurrence(String id, DateTime day) async =>
      (await on(day)).singleWhere((event) => event.id == id);

  /// `title` or `title*` when completed, for each occurrence on [day].
  Future<List<String>> titlesOn(DateTime day) async => [
    for (final event in await on(day))
      '${event.title}${event.completed ? '*' : ''}',
  ]..sort();

  /// The stored change '이 일정만' delete makes for [day].
  Future<void> exclude(String id, DateTime day) async {
    final base = (await repository.findById(id))!;
    await commands.save(
      base.copyWith(
        recurrence: base.recurrence.copyWith(
          excludedDates: [...base.recurrence.excludedDates, day],
        ),
      ),
    );
  }
}

CalendarEvent harnessEvent(
  String id,
  DateTime start, {
  String? title,
  RecurrenceRule recurrence = const RecurrenceRule(),
}) => CalendarEvent(
  id: id,
  title: title ?? id,
  startAt: start,
  endAt: start.add(const Duration(hours: 1)),
  allDay: false,
  category: EventCategory.basic,
  colorValue: EventCategory.basic.colorValue,
  recurrence: recurrence,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  deviceId: 'test',
);

class RecordingSync implements SyncService {
  final upserts = <String>[];
  final deletes = <String>[];
  @override
  Future<void> start() async {}
  @override
  Future<void> queueEventDelete(String id) async => deletes.add(id);
  @override
  Future<void> queueEventUpsert(CalendarEvent event) async =>
      upserts.add(event.id);
  @override
  Future<void> queueSettingsBackup() async {}
}

class RecordingNotifications implements NotificationService {
  final scheduled = <String>[];
  final cancelled = <String>[];
  @override
  Future<void> initialize() async {}
  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async => scheduled.add(event.id);
  @override
  Future<void> cancelEventReminder(
    String id, {
    List<int> reminderMinutesBeforeList = const [],
  }) async => cancelled.add(id);
  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}
  @override
  Future<void> cancelMorningBriefing() async {}
  @override
  Future<int> pendingNotificationCount() async => 0;
  @override
  Future<String> permissionSummary() async => 'test';
}
