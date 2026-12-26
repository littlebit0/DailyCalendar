import 'dart:convert';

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

http.Response _badRequest(String location) => http.Response(
  jsonEncode({
    'error': {
      'code': 400,
      'message': 'Invalid Value',
      'errors': [
        {
          'domain': 'global',
          'reason': 'invalid',
          'location': location,
          'locationType': 'parameter',
        },
      ],
    },
  }),
  400,
);

/// #1322: Drive no longer takes the saved change cursor.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const email = 'a@example.com';

  late FakeAppDataDrive drive;
  late SettingsRepository settings;
  late AppDatabase database;
  late DriftEventRepository events;
  late GoogleDriveSyncService service;
  late int checks;
  late int restores;
  // What the change list answers for the cursor the device had saved.
  late http.Response rejection;
  late bool failRestore;

  CalendarEvent event(String id) => CalendarEvent(
    id: id,
    title: id,
    startAt: DateTime(2026, 9, 17, 9),
    endAt: DateTime(2026, 9, 17, 10),
    allDay: false,
    colorValue: 0xff2563eb,
    category: EventCategory.basic,
    createdAt: DateTime.utc(2026, 9, 1),
    updatedAt: DateTime.utc(2026, 9, 1),
    syncStatus: 'pending',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    database = AppDatabase.forTesting(NativeDatabase.memory());
    events = DriftEventRepository(database);
    checks = restores = 0;
    failRestore = false;
    rejection = _badRequest('pageToken');
    drive = FakeAppDataDrive()
      ..intercept = (request) {
        if (request.url.path == '/drive/v3/changes' &&
            request.url.queryParameters['pageToken'] == 'old') {
          checks++;
          return rejection;
        }
        if (request.url.path == '/drive/v3/changes/startPageToken') {
          restores++;
          if (failRestore) return http.Response('', 404);
        }
        return null;
      };
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(email),
      eventRepository: events,
      notificationService: _Notifications(),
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
    await service.startListeningOnly(flushPendingChanges: false);

    // Another device's event, which only a full restore can bring now.
    await events.save(event('remote'));
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    await database.delete(database.eventRecords).go();
    await settings.saveDriveChangePageToken(
      accountEmail: email,
      pageToken: 'old',
    );
    checks = restores = 0;
  });

  String? cursor() => settings.driveChangePageToken(email);

  test('a rejected cursor is replaced by one full restore', () async {
    await events.save(event('local'));

    await service.checkForRemoteChangesNow();

    expect((checks, restores), (1, 1));
    expect(await events.findById('remote'), isNotNull);
    expect(cursor(), isNot('old'));
    expect((await events.findById('local'))!.syncStatus, 'pending');
    expect(await service.hasPendingChanges(), isTrue);

    await service.checkForRemoteChangesNow();
    expect((checks, restores), (1, 1));
  });

  test('a failed full restore is reported once and tried by the next '
      'sync', () async {
    failRestore = true;
    await expectLater(
      service.checkForRemoteChangesNow(),
      throwsA(isA<GoogleDriveSyncException>()),
    );
    expect((checks, restores), (1, 1));

    failRestore = false;
    await service.checkForRemoteChangesNow();
    expect(await events.findById('remote'), isNotNull);
    expect(cursor(), isNot('old'));
  });

  for (final (name, response) in [
    ('another bad request', _badRequest('fields')),
    ('a bad request without details', http.Response('Bad Request', 400)),
    ('missing permission', http.Response('{"error":"forbidden"}', 403)),
  ]) {
    test('$name keeps the cursor', () async {
      rejection = response;
      await expectLater(
        service.checkForRemoteChangesNow(),
        throwsA(isA<GoogleDriveSyncException>()),
      );
      expect((checks, restores), (1, 0));
      expect(cursor(), 'old');
    });
  }
}
