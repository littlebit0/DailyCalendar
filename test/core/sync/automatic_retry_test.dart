import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';

class _Notifications extends Fake implements NotificationService {}

/// #1317: each kind of sync has its own automatic retries.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const email = 'a@example.com';
  const quick = Duration(milliseconds: 5);

  late FakeAppDataDrive drive;
  late DriftEventRepository events;
  late GoogleDriveSyncService service;
  late int running;
  // Requests Drive refuses, by what they do.
  late bool failChecks;
  late bool failUploads;
  late int checks;
  late int uploads;

  Future<void> start(List<Duration> retryDelays) async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    running = checks = uploads = 0;
    failChecks = failUploads = false;
    drive = FakeAppDataDrive()
      ..intercept = (request) async {
        expect(++running, 1, reason: 'two syncs must never run at once');
        await Future<void>.delayed(Duration.zero);
        running--;
        if (request.url.path.startsWith('/drive/v3/changes')) {
          checks++;
          if (failChecks) return http.Response('', 503);
        }
        if (request.method == 'POST') {
          uploads++;
          if (failUploads) return http.Response('', 503);
        }
        return null;
      };
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    events = DriftEventRepository(database);
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(email),
      eventRepository: events,
      notificationService: _Notifications(),
      settingsRepository: settings,
      httpClient: MockClient(drive.handle),
      changeSyncDelay: Duration.zero,
      automaticRetryDelays: retryDelays,
    );
    addTearDown(() async {
      await service.stop();
      service.dispose();
      await database.close();
    });
    await settings.saveGoogleAccount(const GoogleAccount(email: email));
    await service.startListeningOnly(flushPendingChanges: false);
  }

  Future<void> save(String id) async {
    final event = CalendarEvent(
      id: id,
      title: id,
      startAt: DateTime(2026, 12, 10, 9),
      endAt: DateTime(2026, 12, 10, 10),
      allDay: false,
      colorValue: 0xff2563eb,
      category: EventCategory.basic,
      createdAt: DateTime.utc(2026, 12),
      updatedAt: DateTime.utc(2026, 12),
      syncStatus: 'pending',
    );
    await events.save(event);
    await service.queueEventUpsert(event);
  }

  Future<void> until(bool Function() done, String what) async {
    for (var i = 0; i < 400; i++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('never happened: $what');
  }

  /// Long enough for every short retry to have run.
  Future<void> settled() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await service.whenIdle();
  }

  bool onDrive(String id) => drive.names.contains(eventDriveFile(id));
  Future<void> check() => expectLater(
    service.checkForRemoteChangesNow(),
    throwsA(isA<GoogleDriveSyncException>()),
  );

  test('an upload is retried after an offline start used up the retries of '
      'the change check', () async {
    await start(const [quick, quick, quick]);
    failChecks = true;
    await check();
    await settled();
    expect(checks, 4, reason: 'the first check and three retries');

    failChecks = false;
    await save('A');
    await until(() => onDrive('A'), 'A uploaded');
    failUploads = true;
    await save('B');
    await until(() => uploads == 2, 'B refused');
    failUploads = false;
    await until(() => onDrive('B'), 'B retried');
    await service.whenIdle();
    expect(await service.hasPendingChanges(), isFalse);
  });

  test('a failed upload is retried while a check waits for its retry, and '
      'neither kind retries more than three times', () async {
    await start(const [quick, quick, quick]);
    failChecks = failUploads = true;
    await check();
    await save('A');
    await settled();
    expect(checks, 4);
    expect(uploads, 4);
    expect(onDrive('A'), isFalse);
  });

  test('a check that succeeds leaves the upload retry waiting', () async {
    await start(const [Duration(milliseconds: 300)]);
    failUploads = true;
    await save('A');
    await until(() => uploads == 1, 'A refused');
    await service.whenIdle();
    failUploads = false;
    await service.checkForRemoteChangesNow();
    expect(onDrive('A'), isFalse);
    await until(() => onDrive('A'), 'A retried');
  });

  test('uploading a later event leaves the retry of the earlier one '
      'waiting', () async {
    await start(const [Duration(milliseconds: 300)]);
    failUploads = true;
    await save('A');
    await until(() => uploads == 1, 'A refused');
    await service.whenIdle();
    failUploads = false;
    await save('B');
    await until(() => onDrive('B'), 'B uploaded');
    expect(onDrive('A'), isFalse);
    await until(() => onDrive('A'), 'A retried');
  });

  test('a retry that finds everything uploaded already gives the next '
      'failure its retries back', () async {
    await start(const [Duration(milliseconds: 100)]);
    failUploads = true;
    await save('A');
    await until(() => uploads == 1, 'A refused');
    await service.whenIdle();
    failUploads = false;
    await save('A');
    await until(() => onDrive('A'), 'A uploaded before its retry');
    // The retry runs and has nothing to send.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await service.whenIdle();
    expect(await service.hasPendingChanges(), isFalse);

    failUploads = true;
    final before = uploads;
    await save('B');
    await until(() => uploads == before + 1, 'B refused');
    failUploads = false;
    await until(() => onDrive('B'), 'B retried');
  });
}
