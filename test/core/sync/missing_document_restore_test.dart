import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';
import '../../support/full_restore.dart';

const _a = 'a@example.com';
const _b = 'b@example.com';
const _documents = {
  settingsDriveFile,
  timetableDriveFile,
  imogiDriveFile,
  templatesDriveFile,
};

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, FakeAppDataDrive> drives;
  late FakeGoogleAuth auth;
  late SharedPreferences preferences;
  late SettingsRepository settings;
  late AppDatabase database;
  late DriftEventRepository events;
  late GoogleDriveSyncService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    settings = SettingsRepository(preferences: preferences);
    drives = {_a: FakeAppDataDrive(), _b: FakeAppDataDrive()};
    auth = FakeGoogleAuth(_a);
    database = AppDatabase.forTesting(NativeDatabase.memory());
    events = DriftEventRepository(database);
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: auth,
      eventRepository: events,
      notificationService: _Notifications(),
      settingsRepository: settings,
      httpClient: MockClient((request) => drives[auth.email]!.handle(request)),
      changeSyncDelay: const Duration(days: 1),
      automaticRetryDelays: const [],
    );
  });

  tearDown(() async {
    await service.stop();
    service.dispose();
    await database.close();
  });

  CalendarEvent event(String id, {LmsEventMetadata? lms}) => CalendarEvent(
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
    lms: lms,
  );

  // The same calls, in the same order, as the account screen.
  Future<void> connect(String email) async {
    auth.email = email;
    await settings.saveGoogleAccount(GoogleAccount(email: email));
    await service.startListeningOnly(flushPendingChanges: false);
    await service.syncPendingChangesNow(restoreAfterBackup: true);
  }

  Future<void> disconnect({bool deleteBackup = false}) async {
    if (deleteBackup) await service.deleteCloudBackup();
    await auth.signOut();
    await settings.deleteGoogleAccount();
  }

  Future<void> logout() async {
    await service.stop();
    await auth.signOut();
    await events.clearAll();
    await settings.resetAll();
  }

  Future<void> seedEverything() async {
    await events.save(event('ordinary'));
    await settings.timetableStore.createTerm(
      2026,
      '2',
      period: TimetablePeriod(
        start: DateTime(2026, 9, 1),
        end: DateTime(2026, 12, 21),
      ),
    );
    await settings.imogiStore.add('우산');
    await settings.eventTemplates.save(
      EventTemplate(
        id: 'workout',
        name: '저녁 운동',
        title: '운동',
        startMinutes: 19 * 60,
        endMinutes: 20 * 60,
        categoryId: EventCategory.basic.id,
        reminderMinutesBeforeList: const [10],
      ),
    );
    await settings.save(settings.load().copyWith(themeMode: AppThemeMode.dark));
  }

  Future<void> expectEverything() async {
    expect((await events.allEventsForSync()).map((e) => e.id), ['ordinary']);
    expect(settings.timetableStore.terms, isNotEmpty);
    expect(settings.imogiStore.items.single.title, '우산');
    expect(settings.eventTemplates.templates.single.id, 'workout');
    expect(settings.load().themeMode, AppThemeMode.dark);
  }

  test('reconnecting after deleting the backup uploads all four documents, and '
      'they survive a logout (#1318)', () async {
    await connect(_a);
    await seedEverything();
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    final everything = {..._documents, eventDriveFile('ordinary')};
    expect(drives[_a]!.names, everything);

    await disconnect(deleteBackup: true);
    expect(drives[_a]!.names, isEmpty);
    expect(await service.hasPendingChanges(), isFalse);

    await connect(_a);
    expect(drives[_a]!.names, everything);
    expect(service.statusNotifier.value.error, isNull);
    expect(await service.hasPendingChanges(), isFalse);

    await logout();
    expect(await events.allEventsForSync(), isEmpty);
    expect(settings.imogiStore.items, isEmpty);
    await connect(_a);
    await expectEverything();
  });

  for (final file in _documents) {
    test('a failed upload of $file is not a completed sync and stays pending '
        '(#1318)', () async {
      await connect(_a);
      await seedEverything();
      await service.syncPendingChangesNow(restoreAfterBackup: true);
      await disconnect(deleteBackup: true);
      drives[_a]!.intercept = (request) =>
          request.method == 'POST' && request.body.contains('"$file"')
          ? http.Response('', 503)
          : null;

      await expectLater(connect(_a), throwsA(isA<Exception>()));

      expect(drives[_a]!.names, isNot(contains(file)));
      expect(service.statusNotifier.value.error, isNotNull);
      expect(service.statusNotifier.value.message, isNot(contains('완료')));
      // The logout screen warns while this is true.
      expect(await service.hasPendingChanges(), isTrue);

      drives[_a]!.intercept = null;
      await service.syncPendingChangesNow();
      expect(drives[_a]!.names, containsAll(_documents));
      expect(await service.hasPendingChanges(), isFalse);
    });

    for (final failure in ['damaged', 'unreadable', 'list fails']) {
      test('$file is never overwritten when it cannot be read: $failure '
          '(#1318)', () async {
        await connect(_a);
        await seedEverything();
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        await disconnect();
        final drive = drives[_a]!;
        final id = drive.files.entries
            .singleWhere((entry) => entry.value.name == file)
            .key;
        if (failure == 'damaged') drive.put(id, file, {'schemaVersion': 99});
        final before = drive.files[id];
        drive.writes.clear();
        drive.intercept = (request) {
          if (request.method != 'GET') return null;
          final query = request.url.queryParameters['q'] ?? '';
          final fails = switch (failure) {
            'unreadable' => request.url.path == '/drive/v3/files/$id',
            'list fails' => query.contains(file),
            _ => false,
          };
          return fails ? http.Response('', 503) : null;
        };

        // A damaged document is left out of the run; Drive errors end it.
        failure == 'damaged'
            ? await connect(_a)
            : await expectLater(connect(_a), throwsA(isA<Exception>()));

        expect(drive.files[id], before);
        expect(drive.writes, isEmpty);
        // Nothing was marked for upload because of the failed read.
        expect(await service.hasPendingChanges(), isFalse);
        await expectEverything();
      });
    }
  }

  test('switching to an empty account uploads shared data like ordinary '
      'events, never data kept per account (#1318)', () async {
    await connect(_a);
    await seedEverything();
    await settings.saveAcademicProfile(
      const AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
        lmsUserId: 'student-42',
      ),
      expectedGoogleEmail: _a,
    );
    await events.save(
      event(
        'lms',
        lms: LmsEventMetadata(
          schoolId: 'smu',
          ownerId: _a,
          lmsUserId: '42',
          courseId: '123',
          courseTitle: '자료구조',
          activityType: 'assignment',
          activityId: '456',
          sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=456',
          dueAt: DateTime.utc(2026, 9, 17),
          submissionStatus: '제출 완료',
          progressPercent: 100,
        ),
      ),
    );
    await service.syncPendingChangesNow(restoreAfterBackup: true);
    expect(drives[_a]!.names, contains(eventDriveFile('lms')));
    drives[_a]!.writes.clear();

    await connect(_b);

    expect(drives[_b]!.names, {
      settingsDriveFile,
      timetableDriveFile,
      imogiDriveFile,
      eventDriveFile('ordinary'),
    });
    final uploaded = drives[_b]!.payload(settingsDriveFile);
    expect(uploaded['settings'], isNot(contains('academicProfile')));
    expect(uploaded['fieldRevisions'], isNot(contains('academicProfile')));
    expect((uploaded['settings'] as Map)['themeMode'], 'dark');
    expect(drives[_a]!.writes, isEmpty);
    expect(await service.hasPendingChanges(), isFalse);
  });

  test(
    'a device with nothing of its own creates no documents (#1318)',
    () async {
      await connect(_a);
      expect(drives[_a]!.names, isEmpty);
      expect(await service.hasPendingChanges(), isFalse);
    },
  );

  test('unreadable templates on the device do not stop the restore of the rest '
      '(#1318)', () async {
    await preferences.setString('eventTemplates.v1', '{damaged');
    await settings.imogiStore.add('우산');
    await connect(_a);
    expect(drives[_a]!.names, {imogiDriveFile});
    expect(preferences.getString('eventTemplates.v1'), '{damaged');
  });

  test(
    'a full restore queues the settings Drive does not have (#1318)',
    () async {
      await connect(_a);
      await settings.save(
        settings.load().copyWith(themeMode: AppThemeMode.dark),
      );
      await service.syncPendingChangesNow();
      drives[_a]!.files.clear();
      await service.restoreAll(settings);
      expect(await service.hasPendingChanges(), isTrue);
      await service.syncPendingChangesNow();
      expect(drives[_a]!.names, {settingsDriveFile});
    },
  );
}
