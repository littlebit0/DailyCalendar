import 'dart:convert';
import 'dart:io';

import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';

const _account = 'student@example.com';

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

/// The Claude connector (`duet-mcp`) reads and writes the same event files.
/// `duet-mcp/test/contract.test.ts` checks the other side of this fixture, so
/// a format change here must update both.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixture =
      jsonDecode(
            File('test/fixtures/mcp_event_files.json').readAsStringSync(),
          )
          as Map<String, Object?>;

  late FakeAppDataDrive drive;
  late DriftEventRepository events;
  late GoogleDriveSyncService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(const GoogleAccount(email: _account));
    drive = FakeAppDataDrive();
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    events = DriftEventRepository(database);
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(_account),
      eventRepository: events,
      notificationService: _Notifications(),
      settingsRepository: settings,
      httpClient: MockClient(drive.handle),
      changeSyncDelay: const Duration(days: 1),
      automaticRetryDelays: const [],
    );
    addTearDown(service.dispose);
  });

  Future<CalendarEvent> restore(Map<String, Object?> event) async {
    final id = event['id']! as String;
    drive.put(id, eventDriveFile(id), {
      'schemaVersion': 2,
      'type': 'event',
      'updatedAt': event['updatedAt'],
      'sourceDeviceId': event['deviceId'],
      'event': event,
    });
    await service.checkForRemoteChangesNow();
    return (await events.findById(id))!;
  }

  // The app also writes local midnights in UTC for older versions; their
  // value depends on the time zone of the machine.
  Map<String, Object?> portable(Map<String, Object?> event) => {...event}
    ..remove('recurrenceUntil')
    ..remove('recurrenceExcludedDates');

  for (final item in fixture['app']! as List) {
    test('the app writes ${item['name']} as the connector expects', () async {
      final event = Map<String, Object?>.from(item['event'] as Map);
      final id = event['id']! as String;
      final restored = await restore(event);
      drive.files.clear();
      await events.save(restored.copyWith(syncStatus: 'pending'));
      await service.backupNow(eventIds: {id});

      final file = drive.payload(eventDriveFile(id));
      expect(file['schemaVersion'], 2);
      expect(file['type'], 'event');
      expect(
        portable(Map<String, Object?>.from(file['event']! as Map)),
        portable(event),
      );
    });
  }

  for (final item in fixture['connector']! as List) {
    test('the app reads ${item['name']} written by the connector', () async {
      final event = Map<String, Object?>.from(item['event'] as Map);
      final restored = await restore(event);
      expect(restored.title, event['title']);
      expect(restored.allDay, event['allDay']);
      expect(restored.category.label, event['categoryLabel']);
      expect(restored.recurrence.isRepeating, isFalse);
      if (restored.allDay) {
        expect(restored.startAt, DateTime.parse(event['startDate']! as String));
        expect(restored.endAt, DateTime.parse(event['endDate']! as String));
      } else {
        expect(
          restored.startAt.isAtSameMomentAs(
            DateTime.parse(event['startAt']! as String),
          ),
          isTrue,
        );
        expect(
          restored.endAt.isAtSameMomentAs(
            DateTime.parse(event['endAt']! as String),
          ),
          isTrue,
        );
      }
    });
  }
}
