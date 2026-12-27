import 'dart:async';

import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_deletion.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';

const _account = 'a@example.com';
final _edited = DateTime.utc(2026, 9, 10);

class _Notifications extends Fake implements NotificationService {
  final cancelled = <String>[];

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {}
  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async => cancelled.add(eventId);
}

CalendarEvent _event(String id, {String syncStatus = 'synced'}) =>
    CalendarEvent(
      id: id,
      title: id,
      startAt: DateTime(2026, 9, 17, 9),
      endAt: DateTime(2026, 9, 17, 10),
      allDay: false,
      colorValue: EventCategory.basic.colorValue,
      category: EventCategory.basic,
      createdAt: DateTime.utc(2026, 9, 1),
      updatedAt: _edited,
      syncStatus: syncStatus,
    );

/// Conditions that silently lost data or reminders when they were removed,
/// while every other test still passed (#1529).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAppDataDrive drive;
  late AppDatabase database;
  late DriftEventRepository events;
  late _Notifications notifications;
  late GoogleDriveSyncService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(const GoogleAccount(email: _account));
    drive = FakeAppDataDrive();
    database = AppDatabase.forTesting(NativeDatabase.memory());
    events = DriftEventRepository(database);
    notifications = _Notifications();
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(_account),
      eventRepository: events,
      notificationService: notifications,
      settingsRepository: settings,
      httpClient: MockClient(drive.handle),
      changeSyncDelay: const Duration(days: 1),
      automaticRetryDelays: const [],
    );
    await service.startListeningOnly(flushPendingChanges: false);
  });

  tearDown(() async {
    await service.stop();
    service.dispose();
    await database.close();
  });

  void putDeletion(String id, DateTime deletedAt) =>
      drive.put('file-$id', eventDriveFile(id), {
        'schemaVersion': 2,
        'type': 'event',
        'compacted': true,
        'deletion': EventDeletion(id: id, deletedAt: deletedAt).toJson(),
      });

  test('an event newer than a received deletion keeps its reminder', () async {
    await events.save(_event('kept'));
    await events.save(_event('gone'));
    putDeletion('kept', _edited.subtract(const Duration(days: 1)));
    putDeletion('gone', _edited.add(const Duration(days: 1)));

    await service.checkForRemoteChangesNow();

    expect((await events.findById('kept'))?.isDeleted, isFalse);
    expect(await events.findById('gone'), isNull);
    expect(notifications.cancelled, contains('gone'));
    expect(notifications.cancelled, isNot(contains('kept')));
  });

  test('edits queued apart during an upload are all uploaded', () async {
    final uploading = Completer<void>();
    final release = Completer<void>();
    drive.intercept = (request) async {
      if (!uploading.isCompleted) uploading.complete();
      await release.future;
      return null;
    };
    for (final id in ['running', 'first', 'second']) {
      await events.save(_event(id, syncStatus: 'pending'));
    }
    final running = service.backupNow(eventIds: {'running'});
    await uploading.future;
    final queued = [
      service.backupNow(eventIds: {'first'}),
      service.backupNow(eventIds: {'second'}),
    ];
    release.complete();
    await Future.wait([running, ...queued]);

    expect(
      drive.names,
      containsAll([
        eventDriveFile('running'),
        eventDriveFile('first'),
        eventDriveFile('second'),
      ]),
    );
    expect(await events.pendingSyncEvents(), isEmpty);
  });

  test('a file that vanishes while it is replaced is uploaded again', () async {
    await events.save(_event('event', syncStatus: 'pending'));
    await service.backupNow(eventIds: {'event'});
    final oldFile = drive.files.keys.single;
    await events.save(
      _event('event', syncStatus: 'pending').copyWith(
        title: 'Edited',
        updatedAt: _edited.add(const Duration(days: 1)),
      ),
    );
    var replacements = 0;
    drive.intercept = (request) {
      if (request.method == 'PUT') {
        replacements++;
        drive.files.remove(oldFile);
      }
      return null;
    };

    await service.backupNow(eventIds: {'event'});

    expect(replacements, 1);
    expect(drive.files.keys, isNot(contains(oldFile)));
    final uploaded = drive.payload(eventDriveFile('event'));
    expect((uploaded['event'] as Map)['title'], 'Edited');
    expect((await events.findById('event'))?.syncStatus, 'synced');
  });

  test('a newer local event is marked for upload even when it read as '
      'synced', () async {
    await events.save(_event('event', syncStatus: 'pending'));
    await service.backupNow(eventIds: {'event'});
    await events.save(
      _event('event').copyWith(
        title: 'Edited',
        updatedAt: _edited.add(const Duration(days: 1)),
      ),
    );

    await service.checkForRemoteChangesNow();

    // Stored, so that the upload survives an app that closes before it.
    final kept = (await events.findById('event'))!;
    expect(kept.title, 'Edited');
    expect(kept.syncStatus, 'pending');
  });
}
