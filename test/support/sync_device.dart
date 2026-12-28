import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'event_command_harness.dart';
import 'fake_app_data_drive.dart';

/// One phone or PC of the account: its own database and settings, the real
/// command and sync services, and the Drive it shares with the others. It
/// syncs only when a test says so.
class SyncDevice {
  SyncDevice._(this.name, this.drive, this.database, this.settings)
    : repository = DriftEventRepository(database) {
    commands = EventCommandService(
      repository: repository,
      settingsRepository: settings,
      notificationService: RecordingNotifications(),
      syncService: RecordingSync(),
    );
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(_email),
      eventRepository: repository,
      notificationService: notifications,
      settingsRepository: settings,
      httpClient: MockClient(drive.handle),
      changeSyncDelay: const Duration(days: 1),
      automaticRetryDelays: const [],
      onEventsChanged: () async => widgetRefreshes++,
    );
  }

  static const _email = 'a@example.com';

  static Future<SyncDevice> create(
    String name,
    FakeAppDataDrive drive, {
    bool eventsOnly = true,
    QueryExecutor? executor,
  }) async {
    final settings = SettingsRepository(
      preferences: _MemoryPreferences({
        'deviceId': name,
        // Only the events matter: no first check of the other documents.
        if (eventsOnly) 'driveDocumentsBootstrapped': [_email],
      }),
    );
    final device = SyncDevice._(
      name,
      drive,
      AppDatabase.forTesting(executor ?? NativeDatabase.memory()),
      settings,
    );
    addTearDown(() async {
      await device.service.stop();
      device.service.dispose();
      await device.database.close();
    });
    await settings.saveGoogleAccount(const GoogleAccount(email: _email));
    await device.service.startListeningOnly(flushPendingChanges: false);
    return device;
  }

  final String name;
  final FakeAppDataDrive drive;
  final AppDatabase database;
  final DriftEventRepository repository;
  final SettingsRepository settings;
  int widgetRefreshes = 0;

  /// What the syncs scheduled and cancelled.
  final notifications = RecordingNotifications();
  late final EventCommandService commands;
  late final GoogleDriveSyncService service;

  /// What opening the app or '지금 동기화' does.
  Future<void> sync() =>
      service.syncPendingChangesNow(restoreAfterBackup: true);

  /// What an open app does a moment after a change here: upload only.
  /// That stops when Drive has a newer version, until the next [sync].
  Future<void> upload() async {
    try {
      await service.syncPendingChangesNow();
    } on GoogleDriveSyncException catch (error) {
      expect(error.message, contains('다른 기기에 더 새로운 변경이 있어'));
    }
  }

  Future<CalendarEvent> event(String id) async =>
      (await repository.findById(id))!;

  Future<CalendarEvent> occurrence(String id, DateTime day) async =>
      (await repository.eventsInRange(
        DateTime(day.year, day.month, day.day),
        DateTime(day.year, day.month, day.day + 1),
      )).singleWhere((event) => event.id == id && event.startAt.day == day.day);

  Future<void> complete(String id, DateTime day) async =>
      commands.setCompleted(await occurrence(id, day), true);

  /// '이 일정만' delete.
  Future<void> deleteOnly(String id, DateTime day) async =>
      commands.deleteRecurringOccurrence(
        await occurrence(id, day),
        scope: RecurringMoveScope.onlyThis,
      );

  /// '이후 일정' delete.
  Future<void> deleteFrom(String id, DateTime day) async =>
      commands.deleteRecurringOccurrence(
        await occurrence(id, day),
        scope: RecurringMoveScope.future,
      );

  Future<void> endAfter(String id, DateTime until) =>
      _change(id, (rule) => rule.copyWith(until: until, clearCount: true));

  Future<void> _change(
    String id,
    RecurrenceRule Function(RecurrenceRule rule) change,
  ) async {
    final base = await event(id);
    await commands.save(base.copyWith(recurrence: change(base.recurrence)));
  }

  /// `day title`, with `*` when completed, for every occurrence of [month].
  Future<List<String>> shown(DateTime month) async => [
    for (final event in await repository.eventsInRange(
      DateTime(month.year, month.month),
      DateTime(month.year, month.month + 1),
    ))
      '${event.startAt.day} ${event.title}${event.completed ? '*' : ''}',
  ]..sort(_byDay);

  static int _byDay(String a, String b) {
    final day = int.parse(
      a.split(' ').first,
    ).compareTo(int.parse(b.split(' ').first));
    return day != 0 ? day : a.compareTo(b);
  }
}

/// Syncs [devices] in turn until everyone has everything.
Future<void> settle(List<SyncDevice> devices) async {
  for (var round = 0; round < 3; round++) {
    for (final device in devices) {
      await device.sync();
    }
  }
}

/// Every device shows [expected] for [month], holds the same rows, and has
/// nothing left to upload.
Future<void> expectSettled(
  List<SyncDevice> devices,
  DateTime month,
  List<String> expected,
) async {
  final writes = devices.first.drive.writes.length;
  for (final device in devices) {
    expect(await device.shown(month), expected, reason: device.name);
    expect(await device.service.hasPendingChanges(), isFalse);
    await device.sync();
  }
  expect(
    devices.first.drive.writes,
    hasLength(writes),
    reason: 'the result must not be uploaded again and again',
  );
}

/// Preferences of one device: the plugin's own mock is shared by the process.
class _MemoryPreferences extends Fake implements SharedPreferences {
  _MemoryPreferences(this._values);
  final Map<String, Object> _values;

  Future<bool> _set(String key, Object value) async {
    _values[key] = value;
    return true;
  }

  @override
  Set<String> getKeys() => _values.keys.toSet();
  @override
  bool containsKey(String key) => _values.containsKey(key);
  @override
  Object? get(String key) => _values[key];
  @override
  String? getString(String key) => _values[key] as String?;
  @override
  bool? getBool(String key) => _values[key] as bool?;
  @override
  int? getInt(String key) => _values[key] as int?;
  @override
  double? getDouble(String key) => _values[key] as double?;
  @override
  List<String>? getStringList(String key) => _values[key] as List<String>?;
  @override
  Future<bool> setString(String key, String value) => _set(key, value);
  @override
  Future<bool> setBool(String key, bool value) => _set(key, value);
  @override
  Future<bool> setInt(String key, int value) => _set(key, value);
  @override
  Future<bool> setDouble(String key, double value) => _set(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) =>
      _set(key, value);
  @override
  Future<bool> remove(String key) async {
    _values.remove(key);
    return true;
  }

  @override
  Future<void> reload() async {}
}
