import 'dart:math';

import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/notifications/event_schedule_reconciliation.dart';
import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/notifications/recoverable_notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';

const _owner = 'a@example.com';
const _channel = MethodChannel('daily/native_notifications');

class _Repository extends DriftEventRepository {
  _Repository(super.database);

  var fullReads = 0;

  @override
  Future<List<CalendarEvent>> allEventsForSync() {
    fullReads += 1;
    return super.allEventsForSync();
  }
}

class _Alarms extends UnsupportedAlarmService {
  _Alarms();

  final active = <String, DateTime>{};

  @override
  Future<void> scheduleEventAlarm(CalendarEvent event) async =>
      active[event.id] = event.startAt;

  @override
  Future<void> cancelEventAlarm(String eventId) async => active.remove(eventId);
}

class _NoSync implements SyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// The real import, sync and notification code over an in-memory database and
/// OS queue.
class _App {
  static Future<_App> create({int? limit, FakeAppDataDrive? drive}) async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    final app = _App();
    app.settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await app.settings.saveGoogleAccount(const GoogleAccount(email: _owner));
    await app.settings.save(
      app.settings.load().copyWith(morningBriefingEnabled: false),
    );
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    app.repository = _Repository(database);
    app.local = LocalNotificationService(
      settingsRepository: app.settings,
      eventRepository: app.repository,
      pendingRequestLimit: limit,
    );
    app.notifications = RecoverableNotificationService(app.local, app.settings);
    app.commands = EventCommandService(
      repository: app.repository,
      settingsRepository: app.settings,
      notificationService: app.notifications,
      alarmService: app.alarms,
      syncService: _NoSync(),
    );
    app.drive = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(_owner),
      eventRepository: app.repository,
      notificationService: app.notifications,
      alarmService: app.alarms,
      settingsRepository: app.settings,
      httpClient: MockClient((drive ?? FakeAppDataDrive()).handle),
      changeSyncDelay: const Duration(days: 1),
      automaticRetryDelays: const [],
    );
    addTearDown(() async {
      await app.drive.stop();
      app.drive.dispose();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, app._handle);
    return app;
  }

  late final SettingsRepository settings;
  late final _Repository repository;
  late final LocalNotificationService local;
  late final RecoverableNotificationService notifications;
  late final EventCommandService commands;
  late final GoogleDriveSyncService drive;
  final alarms = _Alarms();
  final pending = <int, String>{};
  var peak = 0;

  /// Ids another writer changed while the batch ran.
  var touched = <String>[];

  /// Runs once, when the first reminder reaches the OS.
  Future<void> Function()? onFirstSchedule;

  Future<Object?> _handle(MethodCall call) async {
    if (call.method == 'initialize') return true;
    final args = call.arguments as Map;
    final id = args['id'] as int;
    if (call.method == 'schedule') {
      pending[id] =
          '${args['payload']}|${args['title']}|${args['body']}|'
          '${args['scheduledAtMillis']}';
      peak = max(peak, pending.length);
      final hook = onFirstSchedule;
      onFirstSchedule = null;
      await hook?.call();
    }
    if (call.method == 'cancel' || call.method == 'cancelPending') {
      pending.remove(id);
    }
    return null;
  }

  /// Without the ids, which depend on the order of scheduling.
  List<String> get requests => [...pending.values]..sort();

  Iterable<String> of(String id) =>
      pending.values.where((request) => request.startsWith('$id:'));

  Future<void> reconcile() => reconcileEventSchedules(
    repository: repository,
    notificationService: notifications,
    alarmService: alarms,
    currentOwner: () => _owner,
    onEventFailure: (event) async => fail('${event.id} was not scheduled'),
  );

  Future<void> restore() =>
      drive.syncPendingChangesNow(restoreAfterBackup: true);
}

DateTime _day(int offset) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + offset, 10);
}

LmsEventMetadata _metadata(int index) => LmsEventMetadata(
  schoolId: 'smu',
  ownerId: _owner,
  lmsUserId: 'fixture-user',
  courseId: '1',
  courseTitle: 'course',
  activityType: 'assignment',
  activityId: '$index',
  sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=$index',
);

CalendarEvent _event(int index, {String prefix = 'event', bool lms = false}) {
  final start = _day(1 + index);
  return CalendarEvent(
    id: lms ? 'lms:$prefix-$index' : '$prefix-$index',
    title: '$prefix $index',
    startAt: start,
    endAt: start.add(const Duration(hours: 1)),
    allDay: false,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    reminderMinutesBeforeList: const [10],
    alarmEnabled: true,
    syncStatus: 'pending',
    lms: lms ? _metadata(index) : null,
  );
}

/// #1572
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  Future<FakeAppDataDrive> driveWith(Iterable<CalendarEvent> events) async {
    final drive = FakeAppDataDrive();
    final other = await _App.create(drive: drive);
    for (final event in events) {
      await other.repository.save(event);
    }
    await other.restore();
    return drive;
  }

  Future<(int, List<String>)> receive(
    String path,
    int count,
    int? limit, {
    bool shared = true,
  }) async {
    final events = [
      for (var i = 0; i < count; i++) _event(i, lms: path == 'lms'),
    ];
    final drive = path == 'drive' ? await driveWith(events) : null;
    final app = await _App.create(limit: limit, drive: drive);
    app.local.shareReconciliationSnapshot = shared;
    app.repository.fullReads = 0;
    if (path == 'drive') {
      await app.restore();
    } else {
      expect(await app.commands.importBatch(events), hasLength(count));
    }
    expect(app.alarms.active, hasLength(count));
    if (limit != null) expect(app.peak, lessThanOrEqualTo(limit));
    return (app.repository.fullReads, app.requests);
  }

  for (final path in ['import', 'lms', 'drive']) {
    for (final limit in [null, 64]) {
      test('$path with limit $limit reads the event list a fixed number of '
          'times and schedules the same reminders', () async {
        final (few, _) = await receive(path, 20, limit);
        final (many, requests) = await receive(path, 80, limit);
        expect(many, few);
        expect(many, lessThanOrEqualTo(path == 'drive' ? 6 : 3));
        expect(requests, hasLength(limit ?? 80));
        final (_, separate) = await receive(path, 80, limit, shared: false);
        expect(requests, separate);
      });
    }

    test('$path during a full rebuild stays within the limit', () async {
      final incoming = [
        for (var i = 0; i < 40; i++)
          _event(i, prefix: 'new', lms: path == 'lms'),
      ];
      final drive = path == 'drive' ? await driveWith(incoming) : null;
      final app = await _App.create(limit: 64, drive: drive);
      for (var i = 0; i < 60; i++) {
        await app.repository.save(_event(i));
      }
      final rebuild = app.reconcile();
      await Future<void>.delayed(Duration.zero);
      await Future.wait([
        rebuild,
        path == 'drive' ? app.restore() : app.commands.importBatch(incoming),
      ]);
      expect(app.peak, lessThanOrEqualTo(64));
      expect(app.pending, hasLength(64));
    });
  }

  for (final path in ['import', 'drive']) {
    test('$path: an event deleted, moved or completed meanwhile is not '
        'scheduled with its old values', () async {
      final events = [for (var i = 0; i < 6; i++) _event(i)];
      final drive = path == 'drive' ? await driveWith(events) : null;
      final app = await _App.create(drive: drive);
      final moved = _day(40);
      app.onFirstSchedule = () async {
        final first = app.pending.values.single.split(':').first;
        final rest = [
          for (final event in events)
            if (event.id != first) event.id,
        ];
        // As another writer: its own follow-up runs before the batch goes on.
        await app.repository.delete(rest[0]);
        final later = (await app.repository.findById(rest[1]))!;
        await app.repository.save(
          later.copyWith(
            startAt: moved,
            endAt: moved.add(const Duration(hours: 1)),
            updatedAt: DateTime.now(),
          ),
        );
        final done = (await app.repository.findById(rest[2]))!;
        await app.repository.save(
          done.copyWith(completed: true, updatedAt: DateTime.now()),
        );
        expect(app.of(rest[0]), isEmpty);
        app.touched = rest;
      };
      await (path == 'drive'
          ? app.restore()
          : app.commands.importBatch(events));
      final [deleted, later, done, ...] = app.touched;
      expect(app.of(deleted), isEmpty);
      expect(app.alarms.active, isNot(contains(deleted)));
      expect(
        app.of(later).single,
        endsWith(
          '|${moved.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch}',
        ),
      );
      expect(app.alarms.active[later], moved);
      expect(app.of(done), isEmpty);
    });
  }

  test(
    'what a changed session left out is filled by the next rebuild',
    () async {
      final app = await _App.create();
      var current = true;
      app.onFirstSchedule = () async => current = false;
      final ids = await app.commands.importBatch([
        for (var i = 0; i < 10; i++) _event(i),
      ], isCurrent: () => current);
      expect(ids, hasLength(10));
      expect(app.pending, hasLength(1));
      expect(app.alarms.active, isEmpty);

      await app.reconcile();
      expect(app.pending, hasLength(10));
      expect(app.alarms.active, hasLength(10));
    },
  );

  test('one failing reminder does not stop the others', () async {
    final app = await _App.create();
    app.onFirstSchedule = () async => throw PlatformException(code: 'failed');
    await app.commands.importBatch([for (var i = 0; i < 5; i++) _event(i)]);
    expect(await app.repository.allEventsForSync(), hasLength(5));
    expect(app.alarms.active, hasLength(5));
    expect({for (var i = 1; i < 5; i++) app.of('event-$i').length}, {1});
  });
}
