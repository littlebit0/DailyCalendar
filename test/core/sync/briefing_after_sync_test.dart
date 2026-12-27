import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/full_restore.dart';
import '../../support/fake_app_data_drive.dart';

/// Records what a briefing scheduled at that moment would say.
class _Notifications extends Fake implements NotificationService {
  _Notifications(this.events);

  final DriftEventRepository events;
  final briefings = <List<String>>[];
  var fail = false;

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {
    final rows = await events.eventsInRange(
      DateTime(2030, 1, 2),
      DateTime(2030, 1, 3),
    );
    briefings.add(
      [for (final event in rows) '${event.title}${event.completed ? '*' : ''}']
        ..sort(),
    );
    if (fail) throw StateError('briefing failed');
  }

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {}

  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {}
}

/// #1431: events received from another device reach the morning briefing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const email = 'a@example.com';

  late FakeAppDataDrive drive;
  late DriftEventRepository events;
  late SettingsRepository settings;
  late _Notifications notifications;
  late GoogleDriveSyncService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    drive = FakeAppDataDrive();
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    events = DriftEventRepository(database);
    notifications = _Notifications(events);
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(email),
      eventRepository: events,
      notificationService: notifications,
      settingsRepository: settings,
      httpClient: MockClient(drive.handle),
      changeSyncDelay: const Duration(days: 1),
      automaticRetryDelays: const [],
    );
    addTearDown(() async {
      await service.stop();
      service.dispose();
      await database.close();
    });
    await settings.saveGoogleAccount(const GoogleAccount(email: email));
    for (final id in ['a', 'b']) {
      await events.save(
        CalendarEvent(
          id: id,
          title: id,
          startAt: DateTime(2030, 1, 2, 15),
          endAt: DateTime(2030, 1, 2, 16),
          allDay: false,
          colorValue: 0xff2563eb,
          category: EventCategory.basic,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          syncStatus: 'pending',
        ),
      );
    }
    await service.startListeningOnly(flushPendingChanges: false);
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    notifications.briefings.clear();
  });

  String fileName(String id) => 'daily-sync-v2-event-$id.json';

  /// Another device stores event [id] with [changes].
  void remote(String id, Map<String, Object?> changes, {String from = 'a'}) {
    final data = drive.payload(fileName(from));
    drive.put('drive-$id', fileName(id), {
      ...data,
      'sourceDeviceId': 'other',
      'event': {
        ...data['event']! as Map<String, Object?>,
        'id': id,
        'updatedAt': '2026-06-01T00:00:00.000Z',
        ...changes,
      },
    });
  }

  String driveId(String id) => drive.files.entries
      .singleWhere((entry) => entry.value.name == fileName(id))
      .key;

  void remoteEdit(String id, Map<String, Object?> changes) {
    final key = driveId(id);
    remote(id, changes, from: id);
    final data = drive.files.remove('drive-$id')!.data;
    drive.put(key, fileName(id), data);
  }

  void remoteDelete(String id) => drive.put(driveId(id), fileName(id), {
    'schemaVersion': 2,
    'type': 'event',
    'sourceDeviceId': 'other',
    'compacted': true,
    'deletion': {'id': id, 'deletedAt': '2026-06-01T00:00:00.000Z'},
  });

  test('an added event is in a new briefing', () async {
    remote('c', {'title': 'c'});
    await service.checkForRemoteChangesNow();
    expect(notifications.briefings, [
      ['a', 'b', 'c'],
    ]);
  });

  test('an edited and a completed event are, too', () async {
    remoteEdit('a', {'title': 'renamed'});
    await service.checkForRemoteChangesNow();
    expect(notifications.briefings.single, ['b', 'renamed']);

    remoteEdit('b', {'completed': true});
    await service.checkForRemoteChangesNow();
    expect(notifications.briefings, hasLength(2));
    expect(notifications.briefings.last, ['b*', 'renamed']);
  });

  test('a deleted event leaves the briefing, once', () async {
    remoteDelete('a');
    await service.checkForRemoteChangesNow();
    expect(notifications.briefings, [
      ['b'],
    ]);

    // The deletion record stays on Drive and is read again by a full restore.
    await service.restoreAll(settings);
    expect(notifications.briefings, hasLength(1));
  });

  test('many events in one sync make one briefing', () async {
    for (final id in ['c', 'd', 'e']) {
      remote(id, {'title': id});
    }
    remoteDelete('b');
    await service.checkForRemoteChangesNow();
    expect(notifications.briefings, [
      ['a', 'c', 'd', 'e'],
    ]);
  });

  test('nothing new, or a briefing that is off, schedules none', () async {
    await service.checkForRemoteChangesNow();
    await service.restoreAll(settings);
    expect(notifications.briefings, isEmpty);

    await settings.save(
      settings.load().copyWith(morningBriefingEnabled: false),
    );
    remote('c', {'title': 'c'});
    await service.checkForRemoteChangesNow();
    expect(await events.findById('c'), isNotNull);
    expect(notifications.briefings, isEmpty);
  });

  test('a failed briefing keeps the sync and is tried next time', () async {
    notifications.fail = true;
    remote('c', {'title': 'c'});
    await service.checkForRemoteChangesNow();
    expect(service.statusNotifier.value.error, isNull);
    expect(notifications.briefings, hasLength(1));

    notifications.fail = false;
    await service.checkForRemoteChangesNow();
    expect(notifications.briefings, hasLength(2));
    await service.checkForRemoteChangesNow();
    expect(notifications.briefings, hasLength(2));
  });

  test('a day received while uploading the same series leaves it', () async {
    final series = (await events.findById('a'))!.copyWith(
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      updatedAt: DateTime.utc(2026, 5),
      syncStatus: 'pending',
    );
    await events.save(series);
    await service.syncPendingChangesNow();
    notifications.briefings.clear();

    // Another device removed the day of the briefing; this one, not having seen
    // that, renamed the series later.
    final data = drive.payload(fileName('a'));
    drive.put(driveId('a'), fileName('a'), {
      ...data,
      'sourceDeviceId': 'other',
      'event': {
        ...data['event']! as Map<String, Object?>,
        'recurrenceExcludedDatesOnly': ['2030-01-02'],
        'recurrenceExcludedDates': ['2030-01-02T00:00:00.000'],
        'updatedAt': '2026-06-01T00:00:00.000Z',
      },
    });
    await events.save(
      series.copyWith(title: 'renamed', updatedAt: DateTime.utc(2026, 7)),
    );
    await service.syncPendingChangesNow();
    expect((await events.findById('a'))!.recurrence.excludedDates, [
      DateTime(2030, 1, 2),
    ]);
    expect(notifications.briefings, [
      ['b'],
    ]);
  });

  test('events stored before a later step failed are in it', () async {
    remote('c', {'title': 'c'});
    await events.save(
      (await events.findById('a'))!.copyWith(
        title: 'local',
        updatedAt: DateTime.utc(2026, 7),
        syncStatus: 'pending',
      ),
    );
    drive.intercept = (request) =>
        request.method == 'GET' ? null : http.Response('', 503);
    await expectLater(
      service.checkForRemoteChangesNow().then(
        (_) => service.syncPendingChangesNow(),
      ),
      throwsA(anything),
    );
    expect(notifications.briefings, [
      ['b', 'c', 'local'],
    ]);
  });
}
