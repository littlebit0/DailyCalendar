import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';

class _Notifications extends Fake implements NotificationService {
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

/// #1315: an unreadable event file on Drive while the same event has a change
/// of this device waiting.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const email = 'a@example.com';
  const corrupt = {'event': 'text'};

  late FakeAppDataDrive drive;
  late SettingsRepository settings;
  late DriftEventRepository events;
  late GoogleDriveSyncService service;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    now = DateTime(2026, 12, 9, 12);
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    drive = FakeAppDataDrive();
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    events = DriftEventRepository(database);
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(email),
      eventRepository: events,
      notificationService: _Notifications(),
      settingsRepository: settings,
      httpClient: MockClient(drive.handle),
      changeSyncDelay: const Duration(days: 1),
      automaticRetryDelays: const [],
      now: () => now,
    );
    addTearDown(() async {
      await service.stop();
      service.dispose();
      await database.close();
    });
    await settings.saveGoogleAccount(const GoogleAccount(email: email));
    await service.startListeningOnly(flushPendingChanges: false);
  });

  CalendarEvent event(String id, {String? title, int minute = 0}) =>
      CalendarEvent(
        id: id,
        title: title ?? id,
        startAt: DateTime(2026, 12, 10, 9),
        endAt: DateTime(2026, 12, 10, 10),
        allDay: false,
        colorValue: 0xff2563eb,
        category: EventCategory.basic,
        createdAt: DateTime.utc(2026, 12),
        updatedAt: DateTime.utc(2026, 12, 1, 0, minute),
        syncStatus: 'pending',
      );

  String driveIdOf(String id) => drive.files.entries
      .singleWhere((file) => file.value.name == eventDriveFile(id))
      .key;
  void damage(String id) =>
      drive.put(driveIdOf(id), eventDriveFile(id), corrupt);

  Future<String?> statusOf(String id) async =>
      (await events.findById(id))?.syncStatus;

  void expectSkippedNotice() {
    final status = service.statusNotifier.value;
    expect(status.error, isNull);
    expect(status.message, contains('읽을 수 없는 일정 파일 1개는 건너뛰었어요'));
  }

  /// 'bad' and 'other' are backed up, then the file of 'bad' is damaged and
  /// 'bad' changes here.
  Future<void> prepare() async {
    await events.save(event('bad'));
    await events.save(event('other'));
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    damage('bad');
    await events.save(event('bad', title: '고친 일정', minute: 1));
  }

  final syncs = {
    'manual': () => service.syncPendingChangesNow(
      promptIfNecessary: true,
      restoreAfterBackup: true,
    ),
    'resume': () => service.syncPendingChangesNow(restoreAfterBackup: true),
    'leaving the app': () => service.syncPendingChangesNow(),
  };
  for (final MapEntry(key: name, value: sync) in syncs.entries) {
    test('$name sync uploads everything else and tells the user', () async {
      await prepare();
      for (var i = 0; i < 60; i++) {
        await events.save(event('new-$i'));
      }
      await settings.imogiStore.add('우산');
      await settings.timetableStore.createTerm(
        2026,
        '2',
        period: TimetablePeriod(
          start: DateTime(2026, 9, 1),
          end: DateTime(2026, 12, 21),
        ),
      );
      for (var run = 0; run < 2; run++) {
        await sync();
        expectSkippedNotice();
      }
      expect(
        drive.names,
        containsAll([
          for (var i = 0; i < 60; i++) eventDriveFile('new-$i'),
          imogiDriveFile,
          timetableDriveFile,
        ]),
      );
      // Kept as it is on both sides.
      expect(drive.payload(eventDriveFile('bad')), corrupt);
      expect((await events.findById('bad'))!.title, '고친 일정');
      expect(await statusOf('bad'), 'pending');
      expect(await service.hasPendingChanges(), isTrue);
    });
  }

  test('manual sync still receives the changes of another device', () async {
    await prepare();
    final payload = drive.payload(eventDriveFile('other'));
    drive.put(driveIdOf('other'), eventDriveFile('other'), {
      ...payload,
      'sourceDeviceId': 'another',
      'event': {
        ...payload['event']! as Map<String, Object?>,
        'title': '다른 기기에서 고침',
        'updatedAt': '2026-12-02T00:00:00.000Z',
      },
    });
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    expect((await events.findById('other'))!.title, '다른 기기에서 고침');
    expectSkippedNotice();
  });

  test('the change uploads once the file can be read again', () async {
    await prepare();
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    drive.files.remove(driveIdOf('bad'));
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    expect(
      drive.payload(eventDriveFile('bad'))['event'],
      containsPair('title', '고친 일정'),
    );
    expect(await service.hasPendingChanges(), isFalse);
    expect(service.statusNotifier.value.message, isNot(contains('건너뛰었어요')));
  });

  test('network and sign-in errors still fail the sync', () async {
    for (final code in [503, 401]) {
      await prepare();
      final bad = driveIdOf('bad');
      drive.intercept = (request) =>
          request.url.path.endsWith('/$bad') ? http.Response('', code) : null;
      await expectLater(
        service.syncPendingChangesNow(restoreAfterBackup: true),
        throwsA(anything),
      );
      expect(service.statusNotifier.value.error, isNotNull);
      expect(await statusOf('bad'), 'pending');
      drive.intercept = null;
    }
  });

  test('a finished deletion whose file is damaged does not stop the sync '
      'after its date', () async {
    await events.save(event('bad'));
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    await events.save(
      event('bad').copyWith(
        deletedAt: DateTime.utc(2026, 12, 2),
        updatedAt: DateTime.utc(2026, 12, 2),
      ),
    );
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    damage('bad');
    now = DateTime(2026, 12, 11, 12);
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    expectSkippedNotice();

    await events.save(event('later'));
    await service.backupNow(eventIds: {'later'});
    expectSkippedNotice();
    expect(drive.names, contains(eventDriveFile('later')));
    expect(drive.payload(eventDriveFile('bad')), corrupt);
    // The deletion is still waiting, not forgotten.
    final waiting = await events.deletionRecords(pendingOnly: true);
    expect(waiting.map((item) => item.id), ['bad']);
  });
}
