import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/data/event_template_store.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/data/timetable_sync_document.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/full_restore.dart';

const _timetableFile = 'daily-sync-v2-timetable.json';
const _templatesFile = 'daily-sync-v2-templates.json';

/// A change cursor Drive no longer takes.
const _rejectedCursor = 'rejected';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late bool previousDatabaseWarning;
  setUpAll(() {
    previousDatabaseWarning =
        driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    // Each simulated device owns a distinct NativeDatabase.memory executor.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });
  tearDownAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases =
        previousDatabaseWarning;
  });

  for (final grouped in [false, true]) {
    test(
      'academic profile restores the selected campus through Drive (${grouped ? 'institution and campus IDs' : 'legacy campus ID'})',
      () async {
        final drive = _TimetableDrive();
        final source = await _Device.create(drive);
        final cheonan = AcademicProfile(
          universityId: grouped
              ? 'institution:academyinfo:0000117'
              : 'academyinfo:0002959',
          campusId: grouped ? 'academyinfo:0002959' : null,
          universityName: '상명대학교',
          schoolKind: 'fourYear',
          campus: '천안캠퍼스',
          lmsUserId: 'student-42',
          lmsIntegrationEnabled: true,
        );
        await source.settings.saveAcademicProfile(
          cheonan,
          expectedGoogleEmail: source.auth.email,
        );
        await source.service.syncPendingChangesNow();
        final uploaded = drive.payload('daily-sync-v2-settings.json');
        expect(
          (uploaded['settings'] as Map)['academicProfile'],
          cheonan.toJson(),
        );
        expect(drive.writes, ['daily-sync-v2-settings.json']);
        final target = await _Device.create(drive);
        await target.service.checkForRemoteChangesNow();
        expect(target.settings.load().academicProfile, cheonan);
        expect(target.settings.load().academicProfile!.lmsUserId, 'student-42');
        expect(
          target.settings.load().academicProfile!.lmsIntegrationEnabled,
          isTrue,
        );
        expect(
          target.settings.load().academicProfile!.timetableCampus,
          'cheonan',
        );

        const other = AcademicProfile(
          universityId: 'academyinfo:another',
          universityName: '다른 대학교',
          schoolKind: 'fourYear',
        );
        await source.settings.saveAcademicProfile(
          other,
          expectedGoogleEmail: source.auth.email,
        );
        await source.service.syncPendingChangesNow();
        await target.service.restoreAll(target.settings);
        expect(target.settings.load().academicProfile, other);
        expect(
          target.settings.load().academicProfile!.timetableSupported,
          isFalse,
        );
        expect(await target.events.allEventsForSync(), isEmpty);
      },
    );
  }

  test('a course added from older school data does not block sync', () async {
    final drive = _TimetableDrive();
    final pc = await _Device.create(drive);
    final phone = await _Device.create(drive);
    TimetableClass course(String id, {bool period = false, String note = ''}) =>
        TimetableClass.fromJson({
          ..._course(id).toJson(),
          'sourceId': 'src',
          'sourceType': 'universityDataset',
          'note': note,
          if (period)
            'period': {'startDate': '2026-09-01', 'endDate': '2026-10-20'},
        });
    await pc.store.save(course('pc', period: true));
    await pc.service.syncPendingChangesNow();
    await phone.store.save(course('phone', note: '메모'));
    await phone.store.save(_course('another'));

    await phone.service.syncPendingChangesNow(restoreAfterBackup: true);
    await phone.service.backupNow();
    await phone.service.restoreAll(phone.settings);
    await pc.service.checkForRemoteChangesNow();

    for (final device in [pc, phone]) {
      final classes = {
        for (final item in device.store.classes) item.title: item,
      };
      expect(classes.keys, containsAll(['phone', 'another']));
      expect(classes['phone']!.period, isNotNull);
      expect(classes['phone']!.note, '메모');
      expect(device.store.hasPendingSync, isFalse);
    }
  });

  test(
    'a saved cursor cannot strand a preexisting academic profile on a new client',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      const profile = AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
        lmsCategoryId: 'course-work',
        lmsUserId: 'student-42',
        lmsIntegrationEnabled: true,
      );
      await source.settings.saveAcademicProfile(
        profile,
        expectedGoogleEmail: source.auth.email,
      );
      await source.service.syncPendingChangesNow();
      final target = await _Device.create(drive);
      await target.settings.saveDriveChangePageToken(
        accountEmail: target.auth.email,
        pageToken: drive.cursor,
      );
      drive.requests.clear();
      drive.writes.clear();

      await target.service.checkForRemoteChangesNow();

      expect(target.settings.load().academicProfile, profile);
      expect(target.settings.load().academicProfile!.lmsUserId, 'student-42');
      expect(
        target.settings.load().academicProfile!.lmsIntegrationEnabled,
        isTrue,
      );
      expect(drive.writes, isEmpty);
      expect(await target.events.deletionRecords(), isEmpty);
      final settingsReads = drive.requests
          .where(
            (r) => (r.url.queryParameters['q'] ?? '').contains(
              'daily-sync-v2-settings.json',
            ),
          )
          .length;
      expect(settingsReads, 1);
      await target.service.checkForRemoteChangesNow();
      expect(
        drive.requests
            .where(
              (r) => (r.url.queryParameters['q'] ?? '').contains(
                'daily-sync-v2-settings.json',
              ),
            )
            .length,
        settingsReads,
      );
    },
  );

  test(
    'old decoded profile restores new LMS fields beyond its cursor without losing pending settings',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      const profile = AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
        lmsCategoryId: 'course-work',
        lmsUserId: 'student-42',
        lmsIntegrationEnabled: true,
      );
      await source.settings.saveAcademicProfile(
        profile,
        expectedGoogleEmail: source.auth.email,
      );
      await source.service.syncPendingChangesNow();
      final target = await _Device.create(drive);
      // The old decoder wrote only fields it understood into the local profile,
      // while mergeSettingsSyncDocument retained the complete raw LWW register.
      final decodedByOldClient = Map<String, Object?>.from(profile.toJson())
        ..remove('lmsUserId')
        ..remove('lmsIntegrationEnabled');
      await target.preferences.setString(
        'academicProfile.v1',
        jsonEncode(decodedByOldClient),
      );
      await target.preferences.setString(
        'settingsSyncDocument.v1',
        jsonEncode(
          drive.payload('daily-sync-v2-settings.json')['fieldRevisions'],
        ),
      );
      await target.settings.save(
        target.settings.load().copyWith(themeMode: AppThemeMode.dark),
      );
      await target.settings.saveDriveChangePageToken(
        accountEmail: target.auth.email,
        pageToken: drive.cursor,
      );
      expect(target.settings.load().academicProfile!.lmsUserId, isNull);
      expect(
        target.settings.load().academicProfile!.lmsIntegrationEnabled,
        isNull,
      );
      expect(target.settings.hasPendingSettingsSync, isTrue);
      drive.requests.clear();
      drive.writes.clear();

      await target.service.checkForRemoteChangesNow();

      expect(target.settings.load().academicProfile, profile);
      expect(target.settings.load().themeMode, AppThemeMode.dark);
      expect(target.settings.hasPendingSettingsSync, isTrue);
      expect(drive.writes, isEmpty);
      await target.service.checkForRemoteChangesNow();
      expect(
        drive.requests.where(
          (r) => (r.url.queryParameters['q'] ?? '').contains(
            'daily-sync-v2-settings.json',
          ),
        ),
        hasLength(1),
      );
      await target.service.syncPendingChangesNow();
      expect(target.settings.hasPendingSettingsSync, isFalse);
      final uploaded =
          drive.payload('daily-sync-v2-settings.json')['settings'] as Map;
      expect(uploaded['academicProfile'], profile.toJson());
      expect(uploaded['themeMode'], 'dark');
    },
  );

  test(
    'an unconnected academic profile checks absent remote settings only once',
    () async {
      final drive = _TimetableDrive();
      final device = await _Device.create(drive);
      const profile = AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
      );
      await device.settings.saveAcademicProfile(
        profile,
        expectedGoogleEmail: device.auth.email,
      );
      await device.settings.saveDriveChangePageToken(
        accountEmail: device.auth.email,
        pageToken: drive.cursor,
      );
      await device.service.checkForRemoteChangesNow();
      await device.service.checkForRemoteChangesNow();
      expect(device.settings.load().academicProfile, profile);
      expect(device.settings.hasPendingSettingsSync, isTrue);
      expect(drive.writes, isEmpty);
      expect(
        drive.requests.where(
          (r) => (r.url.queryParameters['q'] ?? '').contains(
            'daily-sync-v2-settings.json',
          ),
        ),
        hasLength(1),
      );
    },
  );

  test(
    'missing remote academic data is checked once and creates no deletion',
    () async {
      final drive = _TimetableDrive();
      final device = await _Device.create(drive);
      await device.settings.saveDriveChangePageToken(
        accountEmail: device.auth.email,
        pageToken: drive.cursor,
      );
      await device.service.checkForRemoteChangesNow();
      await device.service.checkForRemoteChangesNow();
      expect(device.settings.load().academicProfile, isNull);
      expect(
        device.settings.settingsSyncDocument().fields.containsKey(
          'academicProfile',
        ),
        isFalse,
      );
      expect(drive.writes, isEmpty);
      expect(
        drive.requests.where(
          (r) => (r.url.queryParameters['q'] ?? '').contains(
            'daily-sync-v2-settings.json',
          ),
        ),
        hasLength(1),
      );
    },
  );

  test(
    'explicit newer academic deletion is not undone by an older Drive profile',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      const profile = AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
      );
      await source.settings.saveAcademicProfile(
        profile,
        expectedGoogleEmail: source.auth.email,
      );
      await source.service.syncPendingChangesNow();
      final target = await _Device.create(drive);
      await target.service.checkForRemoteChangesNow();
      await target.settings.save(
        target.settings.load().copyWith(clearAcademicProfile: true),
      );
      await target.settings.saveDriveChangePageToken(
        accountEmail: target.auth.email,
        pageToken: drive.cursor,
      );
      drive.requests.clear();
      drive.writes.clear();
      await target.service.checkForRemoteChangesNow();
      expect(target.settings.load().academicProfile, isNull);
      expect(
        target.settings.settingsSyncDocument().fields['academicProfile']!.value,
        isNull,
      );
      expect(drive.writes, isEmpty);
      expect(
        drive.requests.where(
          (r) => (r.url.queryParameters['q'] ?? '').contains(
            'daily-sync-v2-settings.json',
          ),
        ),
        isEmpty,
      );
      // Even an explicit full restore still respects the deletion's newer LWW
      // revision instead of interpreting null as missing configuration.
      await target.service.restoreAll(target.settings);
      expect(target.settings.load().academicProfile, isNull);
    },
  );

  test(
    'same-account Drive restores completed LMS source data without a local LMS session',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      const profile = AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
        lmsCategoryId: 'course-work',
        lmsUserId: 'student-42',
        lmsIntegrationEnabled: true,
      );
      await source.settings.saveAcademicProfile(
        profile,
        expectedGoogleEmail: source.auth.email,
      );
      final metadata = LmsEventMetadata(
        schoolId: 'smu',
        ownerId: source.auth.email,
        lmsUserId: 'student-42',
        courseId: 'course-123',
        courseTitle: '자료구조',
        activityType: 'assignment',
        activityId: 'activity-456',
        sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=456',
        dueAt: DateTime.utc(2026, 9, 29, 14, 59),
        submissionStatus: '채점 필요',
        sourceCompleted: true,
      );
      final event = CalendarEvent(
        id: 'lms:stable-source-identity',
        title: '제출한 과제',
        memo: '기기 A 개인 메모',
        startAt: DateTime(2026, 9, 29),
        endAt: DateTime(2026, 9, 30),
        allDay: true,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        completed: true,
        lms: metadata,
        createdAt: DateTime.utc(2026, 9, 26),
        updatedAt: DateTime.utc(2026, 9, 28),
        syncStatus: 'pending',
      );
      await source.events.save(event);
      await source.service.syncPendingChangesNow();
      final uploadedBefore = drive.files.map(
        (id, file) => MapEntry(id, jsonEncode(file.data)),
      );
      final target = await _Device.create(drive);
      expect(await target.events.allEventsForSync(), isEmpty);
      drive.writes.clear();

      await target.service.syncPendingChangesNow(restoreAfterBackup: true);

      expect(target.settings.load().academicProfile, profile);
      expect(target.settings.load().academicProfile!.lmsUserId, 'student-42');
      expect(
        target.settings.load().academicProfile!.lmsIntegrationEnabled,
        isTrue,
      );
      final restored = (await target.events.allEventsForSync()).single;
      expect(restored.id, event.id);
      expect(restored.lms, metadata);
      expect(restored.completed, isTrue);
      expect(restored.memo, event.memo);
      expect(await target.events.deletionRecords(), isEmpty);
      expect(drive.writes, isEmpty);
      expect(
        drive.files.map((id, file) => MapEntry(id, jsonEncode(file.data))),
        uploadedBefore,
      );
      await target.service.syncPendingChangesNow(restoreAfterBackup: true);
      expect(await target.events.allEventsForSync(), hasLength(1));
      expect(drive.writes, isEmpty);

      // A later verified LMS withdrawal must travel as explicit false values.
      // B still has an older pending completed snapshot; it must not send that
      // stale state back over A's newer source result during backup-first sync.
      final withdrawnMetadata = metadata.copyWith(
        submissionStatus: '미제출',
        sourceCompleted: false,
      );
      await source.events.save(
        event.copyWith(
          lms: withdrawnMetadata,
          completed: false,
          updatedAt: event.updatedAt.add(const Duration(hours: 2)),
          syncStatus: 'pending',
        ),
      );
      await source.service.syncPendingChangesNow();
      await target.events.save(
        restored.copyWith(
          updatedAt: event.updatedAt.add(const Duration(hours: 1)),
          syncStatus: 'pending',
        ),
      );
      drive.writes.clear();
      await target.service.syncPendingChangesNow(restoreAfterBackup: true);
      final reconciled = (await target.events.allEventsForSync()).single;
      expect(reconciled.id, event.id);
      expect(reconciled.completed, isFalse);
      expect(reconciled.lms, withdrawnMetadata);
      expect(reconciled.memo, event.memo);
      expect(reconciled.syncStatus, 'synced');
      final remoteEvent =
          drive.payload('daily-sync-v2-event-${event.id}.json')['event'] as Map;
      expect(remoteEvent['completed'], isFalse);
      expect((remoteEvent['lms'] as Map)['sourceCompleted'], isFalse);
      expect(drive.writes, isEmpty);
      expect(await target.events.deletionRecords(), isEmpty);
      // Manual completion provenance travels with the event, never credentials.
      final manual = withdrawnMetadata.copyWith(manuallyCompleted: true);
      await source.events.save(
        event.copyWith(
          completed: true,
          lms: manual,
          updatedAt: event.updatedAt.add(const Duration(hours: 3)),
          syncStatus: 'pending',
        ),
      );
      await source.service.syncPendingChangesNow();
      await target.service.syncPendingChangesNow(restoreAfterBackup: true);
      final manualRestored = (await target.events.allEventsForSync()).single;
      expect(manualRestored.completed, isTrue);
      expect(manualRestored.lms, manual);
      expect(manualRestored.lms!.sourceCompleted, isFalse);
      final payload =
          drive.payload('daily-sync-v2-event-${event.id}.json')['event'] as Map;
      expect((payload['lms'] as Map)['manuallyCompleted'], isTrue);
      expect((payload['lms'] as Map).containsKey('password'), isFalse);
    },
  );

  test(
    'account switching isolates academic profile uploads and retains offline edits',
    () async {
      final driveA = _TimetableDrive();
      final driveB = _TimetableDrive();
      final device = await _Device.create(
        driveA,
        accountDrives: {
          'tester@example.com': driveA,
          'second@example.com': driveB,
        },
      );
      const profileA = AcademicProfile(
        universityId: 'academyinfo:0002959',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
        campus: '천안캠퍼스',
      );
      await device.settings.saveAcademicProfile(
        profileA,
        expectedGoogleEmail: device.auth.email,
      );
      expect(driveA.writes, isEmpty);
      await device.settings.deleteGoogleAccount();
      device.auth.email = 'second@example.com';
      await device.settings.saveGoogleAccount(
        GoogleAccount(email: device.auth.email),
      );
      expect(device.settings.load().academicProfile, isNull);
      await device.settings.save(
        device.settings.load().copyWith(showLunarDates: false),
      );
      await device.service.syncPendingChangesNow();
      final uploadedB = driveB.payload('daily-sync-v2-settings.json');
      expect(
        (uploadedB['settings'] as Map).containsKey('academicProfile'),
        isFalse,
      );
      expect(
        (uploadedB['fieldRevisions'] as Map).containsKey('academicProfile'),
        isFalse,
      );

      device.auth.email = 'tester@example.com';
      await device.settings.saveGoogleAccount(
        GoogleAccount(email: device.auth.email),
      );
      expect(device.settings.load().academicProfile, profileA);
      await device.service.syncPendingChangesNow();
      expect(
        (driveA.payload('daily-sync-v2-settings.json')['settings']
            as Map)['academicProfile'],
        profileA.toJson(),
      );
      expect(await device.service.hasPendingChanges(), isFalse);
    },
  );

  test(
    'a local course change automatically uploads only the timetable',
    () async {
      final drive = _TimetableDrive();
      final device = await _Device.create(drive, automatic: true);
      await device.service.startListeningOnly(flushPendingChanges: false);
      await device.store.save(_course('local'));
      await _until(
        () => drive.writes.isNotEmpty && !device.store.hasPendingSync,
      );

      expect(drive.writes, [_timetableFile]);
      expect(await device.service.hasPendingChanges(), isFalse);
      expect(drive.payload(_timetableFile)['schemaVersion'], 2);
      expect(drive.payload(_timetableFile)['type'], 'timetable');
      expect(
        drive.requests
            .where((r) => r.url.path == '/drive/v3/files')
            .every(
              (r) =>
                  (r.url.queryParameters['q'] ?? '').contains(_timetableFile),
            ),
        isTrue,
      );
      expect(await device.events.allEventsForSync(), isEmpty);
    },
  );

  test(
    'an exam and its removal sync between devices as timetable version 3',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      await source.store.save(_course('exam'));
      await source.store.setExam(
        'exam',
        'meeting/2026-10-19',
        const ClassExam(
          date: '2026-10-22',
          startMinute: 600,
          endMinute: 720,
          classroom: '대강당',
        ),
      );
      await source.service.syncPendingChangesNow();
      expect(
        (drive.payload(_timetableFile)['document'] as Map)['schemaVersion'],
        3,
      );

      final target = await _Device.create(drive);
      await target.service.checkForRemoteChangesNow();
      final course = target.store.classes.single;
      expect(course.exams['meeting/2026-10-19']?.classroom, '대강당');
      expect(
        classOccurrences(
          [course],
          [DateTime(2026, 10, 19), DateTime(2026, 10, 22)],
        ).map((o) => o.mode),
        [LectureMode.exam],
      );

      await target.store.setExam('exam', 'meeting/2026-10-19', null);
      await target.service.syncPendingChangesNow();
      await source.service.checkForRemoteChangesNow();
      expect(source.store.classes.single.exams, isEmpty);
    },
  );

  test(
    'pending timetable changes survive restart and join lifecycle flush',
    () async {
      final drive = _TimetableDrive();
      final first = await _Device.create(drive);
      await first.store.save(_course('offline'));
      final persisted = first.preferences.getKeys().fold<Map<String, Object>>(
        {},
        (values, key) => values..[key] = first.preferences.get(key)!,
      );
      await first.close();
      final restarted = await _Device.create(drive, initial: persisted);

      expect(await restarted.service.hasPendingChanges(), isTrue);
      await restarted.service.syncPendingChangesNow();
      expect(restarted.store.classes.single.id, 'offline');
      expect(restarted.store.hasPendingSync, isFalse);
      expect(drive.writes, [_timetableFile]);
    },
  );

  test(
    'an existing Drive token still bootstraps a preexisting timetable once',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      await source.store.selectTerm(2026, '2');
      await source.store.save(_course('remote'));
      await source.store.renameTerm(
        source.store.activeYear,
        source.store.activeSemester,
        '가을 수업',
      );
      await source.store.setOverride(
        'remote',
        'meeting',
        DateTime(2026, 9, 28),
        LectureMode.cancelled,
      );
      await source.service.syncPendingChangesNow();
      final target = await _Device.create(drive);
      await target.store.selectTerm(2025, '1');
      await target.settings.saveDriveChangePageToken(
        accountEmail: target.auth.email,
        pageToken: drive.cursor,
      );
      drive.requests.clear();

      await target.service.checkForRemoteChangesNow();
      expect(target.store.classes.single.id, 'remote');
      expect(target.store.activeYear, 2025);
      expect(target.store.activeSemester, '1');
      await target.store.selectTerm(2026, '2');
      expect(target.store.activeName, '가을 수업');
      expect(
        target.store.classes.single.overrides.values.single,
        LectureMode.cancelled,
      );
      expect(target.store.hasPendingSync, isFalse);
      final downloads = drive.timetableDownloads;
      await target.service.checkForRemoteChangesNow();
      expect(drive.timetableDownloads, downloads);
      await source.store.save(_course('remote-addition'));
      await source.service.syncPendingChangesNow();
      drive.requests.clear();
      await target.service.checkForRemoteChangesNow();
      expect(target.store.classes.map((c) => c.id).toSet(), {
        'remote',
        'remote-addition',
      });
      expect(drive.timetableDownloads, downloads + 2);
      expect(
        drive.requests
            .where((r) => r.url.path == '/drive/v3/files')
            .every(
              (r) =>
                  (r.url.queryParameters['q'] ?? '').contains(_timetableFile),
            ),
        isTrue,
      );
    },
  );

  test(
    'selecting another term neither uploads nor moves another device',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      await source.store.selectTerm(2026, '2');
      await source.store.save(_course('shared'));
      await source.service.syncPendingChangesNow();
      final target = await _Device.create(drive);
      await target.store.selectTerm(2024, '여름');
      await target.service.checkForRemoteChangesNow();
      expect(target.store.activeYear, 2024);
      expect(target.store.activeSemester, '여름');
      drive.writes.clear();

      await source.store.selectTerm(2027, '1');
      expect(source.store.hasPendingSync, isFalse);
      expect(await source.service.hasPendingChanges(), isFalse);
      await source.service.syncPendingChangesNow();
      expect(drive.writes, isEmpty);

      // A later data change still synchronizes without carrying UI navigation.
      await source.store.save(_course('shared', title: 'Updated course'));
      await source.service.syncPendingChangesNow();
      await target.service.checkForRemoteChangesNow();
      expect(target.store.classes.single.title, 'Updated course');
      expect(target.store.activeYear, 2024);
      expect(target.store.activeSemester, '여름');
      expect(source.store.activeYear, 2027);
      expect(
        (drive.payload(_timetableFile)['document'] as Map)['activeTerm'],
        isNull,
      );
    },
  );

  test(
    'exact dated sessions upload and restore without becoming weekly',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      final course = TimetableClass(
        id: 'dated-summer',
        title: '여름 집중 수업',
        academicYear: 2026,
        semester: '2',
        meetings: const [
          ClassMeeting(
            id: 'session-1',
            weekday: 2,
            startMinute: 780,
            endMinute: 960,
            date: '2026-06-23',
          ),
        ],
      );
      await source.store.setTermPeriod(
        2026,
        '2',
        TimetablePeriod(
          start: DateTime(2026, 8, 31),
          end: DateTime(2026, 12, 18),
        ),
      );
      await source.store.save(course);
      await source.service.syncPendingChangesNow();
      final payload = drive.payload(_timetableFile);
      expect(
        payload['schemaVersion'],
        2,
      ); // Drive AppData envelope is unchanged.
      expect((payload['document'] as Map)['schemaVersion'], 2);
      final target = await _Device.create(drive);
      await target.service.checkForRemoteChangesNow();
      expect(target.store.classes.single.meetings.single.date, '2026-06-23');
      final days = [
        DateTime(2026, 6, 23),
        DateTime(2026, 6, 30),
        DateTime(2026, 9, 1),
      ];
      expect(
        classOccurrences(
          target.store.classes,
          days,
          periodFor: (c) => target.store.periodFor(c.academicYear, c.semester),
        ).map((o) => o.date),
        [DateTime(2026, 6, 23)],
      );
      expect(await target.events.allEventsForSync(), isEmpty);
      await target.store.setOverride(
        course.id,
        'session-1',
        DateTime(2026, 6, 23),
        LectureMode.cancelled,
      );
      await target.service.syncPendingChangesNow();
      await source.service.checkForRemoteChangesNow();
      expect(source.store.classes.single.meetings.single.date, '2026-06-23');
      expect(classOccurrences(source.store.classes, days), isEmpty);
    },
  );

  test(
    'term periods upload and restore through Drive independently of selection',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      final fall = TimetablePeriod(
        start: DateTime(2026, 9, 1),
        end: DateTime(2026, 12, 21),
      );
      final winter = TimetablePeriod(
        start: DateTime(2026, 12, 22),
        end: DateTime(2027, 1, 8),
      );
      await source.store.setTermPeriod(2026, '2', fall);
      await source.store.createTerm(2026, '겨울', period: winter, name: '겨울 수업');
      await source.store.save(_course('fall'));
      await source.service.syncPendingChangesNow();

      expect(drive.writes, [_timetableFile]);
      final document = Map<String, dynamic>.from(
        drive.payload(_timetableFile)['document'] as Map,
      );
      final periods = Map<String, dynamic>.from(document['termPeriods'] as Map);
      expect(periods[timetableTermSyncKey(2026, '2')]['value'], {
        'startDate': '2026-09-01',
        'endDate': '2026-12-21',
      });
      expect(periods[timetableTermSyncKey(2026, '겨울')]['value'], {
        'startDate': '2026-12-22',
        'endDate': '2027-01-08',
      });
      final target = await _Device.create(drive);
      await target.store.selectTerm(2025, '1');
      await target.service.checkForRemoteChangesNow();
      expect(target.store.periodFor(2026, '2'), fall);
      expect(target.store.periodFor(2026, '겨울'), winter);
      expect(
        target.store.terms.singleWhere((t) => t.semester == '겨울').courseCount,
        0,
      );
      expect(target.store.activeYear, 2025);
      expect(target.store.activeSemester, '1');
      expect(await target.events.allEventsForSync(), isEmpty);

      final shortened = TimetablePeriod(
        start: DateTime(2026, 9, 1),
        end: DateTime(2026, 12, 14),
      );
      await source.store.setTermPeriod(2026, '2', shortened);
      await source.service.syncPendingChangesNow();
      await target.service.checkForRemoteChangesNow();
      expect(target.store.periodFor(2026, '2'), shortened);
      expect(target.store.periodFor(2026, '겨울'), winter);
      expect(target.store.activeYear, 2025);
      expect(target.store.activeSemester, '1');
      expect(target.store.hasPendingSync, isFalse);
      expect(await target.events.allEventsForSync(), isEmpty);
    },
  );

  test(
    'a new device startup restores courses without ordinary calendar events',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      await source.store.save(_course('remote', mode: LectureMode.video));
      await source.service.syncPendingChangesNow();
      final target = await _Device.create(drive);
      final previousWrites = drive.writes.length;

      await target.service.start();
      expect(target.store.classes.single.defaultMode, LectureMode.video);
      expect(target.store.hasPendingSync, isFalse);
      expect(await target.events.allEventsForSync(), isEmpty);
      expect(drive.writes, hasLength(previousWrites));
    },
  );

  test(
    'an offline device cannot resurrect a remotely deleted course',
    () async {
      final drive = _TimetableDrive();
      final first = await _Device.create(drive);
      await first.store.save(_course('removed'));
      await first.service.syncPendingChangesNow();
      final stale = await _Device.create(drive);
      await stale.service.checkForRemoteChangesNow();
      await first.store.remove('removed');
      await first.service.syncPendingChangesNow();
      await stale.store.save(_course('offline-addition'));

      await stale.service.syncPendingChangesNow();
      expect(stale.store.classes.map((c) => c.id), ['offline-addition']);
      final fresh = await _Device.create(drive);
      await fresh.service.checkForRemoteChangesNow();
      expect(fresh.store.classes.map((c) => c.id), ['offline-addition']);
      expect(await stale.service.hasPendingChanges(), isFalse);
    },
  );

  test(
    'an edit during upload stays pending until its own snapshot is uploaded',
    () async {
      final drive = _TimetableDrive();
      final device = await _Device.create(drive);
      await device.store.save(_course('course', title: 'Original'));
      await device.service.syncPendingChangesNow();
      await device.store.save(_course('course', title: 'First edit'));
      drive.beforeWrite = () =>
          device.store.save(_course('course', title: 'Latest edit'));

      await expectLater(
        device.service.syncPendingChangesNow(),
        throwsA(isA<GoogleDriveSyncException>()),
      );
      expect(device.store.classes.single.title, 'Latest edit');
      expect(device.store.hasPendingSync, isTrue);
      await device.service.syncPendingChangesNow();
      expect(device.store.hasPendingSync, isFalse);
      final fresh = await _Device.create(drive);
      await fresh.service.checkForRemoteChangesNow();
      expect(fresh.store.classes.single.title, 'Latest edit');
    },
  );

  test('ETag conflict retry merges a course added by another device', () async {
    final drive = _TimetableDrive();
    final local = await _Device.create(drive);
    await local.store.save(_course('shared'));
    await local.service.syncPendingChangesNow();
    final remote = await _Device.create(drive);
    await remote.service.checkForRemoteChangesNow();
    await remote.store.save(_course('remote-addition'));
    final concurrent = _envelope(remote.store.syncDocument());
    await local.store.save(_course('local-addition'));
    drive.beforeWrite = () {
      drive.seed('timetable', _timetableFile, concurrent);
    };

    await local.service.syncPendingChangesNow();
    expect(drive.preconditionFailures, 1);
    expect(local.store.classes.map((c) => c.id).toSet(), {
      'shared',
      'local-addition',
      'remote-addition',
    });
    expect(local.store.hasPendingSync, isFalse);
    expect(
      drive.requests
          .where((r) => r.method == 'PUT')
          .every((r) => r.headers['if-match']?.isNotEmpty ?? false),
      isTrue,
    );
  });

  test(
    'malformed remote data preserves local data and the change cursor',
    () async {
      final drive = _TimetableDrive();
      final device = await _Device.create(drive);
      await device.store.save(_course('local'));
      await device.service.syncPendingChangesNow();
      await device.service.checkForRemoteChangesNow();
      final token = device.settings.driveChangePageToken(device.auth.email);
      final before = jsonEncode(device.store.syncDocument().toJson());
      drive.seed('timetable', _timetableFile, {
        'schemaVersion': 2,
        'type': 'timetable',
        'document': {'schemaVersion': 999, 'classes': []},
      });

      // Only this document is left out (#1316).
      await device.service.checkForRemoteChangesNow();
      expect(
        device.service.statusNotifier.value.message,
        contains('Google Drive에서 읽을 수 없는 시간표 데이터는 건너뛰었어요'),
      );
      expect(jsonEncode(device.store.syncDocument().toJson()), before);
      expect(device.settings.driveChangePageToken(device.auth.email), token);
      expect(device.store.classes.single.id, 'local');
    },
  );

  test(
    'stop during a download prevents applying the previous session data',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      await source.store.save(_course('remote'));
      await source.service.syncPendingChangesNow();
      final target = await _Device.create(drive);
      final downloading = Completer<void>();
      final release = Completer<void>();
      drive.beforeTimetableDownload = () async {
        downloading.complete();
        await release.future;
      };
      final operation = target.service.checkForRemoteChangesNow();
      final rejected = expectLater(
        operation,
        throwsA(isA<GoogleDriveAuthException>()),
      );
      await downloading.future;
      final stopped = target.service.stop();
      release.complete();
      await rejected;
      await stopped;
      expect(target.store.classes, isEmpty);
      expect(target.store.hasPendingSync, isFalse);
    },
  );

  test(
    'an account change during download rejects the old account snapshot',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      await source.store.save(_course('old-account'));
      await source.service.syncPendingChangesNow();
      final target = await _Device.create(drive);
      final downloading = Completer<void>();
      final release = Completer<void>();
      drive.beforeTimetableDownload = () async {
        downloading.complete();
        await release.future;
      };
      final operation = target.service.checkForRemoteChangesNow();
      final rejected = expectLater(
        operation,
        throwsA(isA<GoogleDriveAuthException>()),
      );
      await downloading.future;
      target.auth.email = 'other@example.com';
      await target.settings.saveGoogleAccount(
        const GoogleAccount(email: 'other@example.com'),
      );
      release.complete();
      await rejected;
      expect(target.store.classes, isEmpty);
      expect(
        target.settings.driveChangePageToken('tester@example.com'),
        isNull,
      );
    },
  );

  test('a local edit while stop waits cannot restart automatic sync', () async {
    final drive = _TimetableDrive();
    final source = await _Device.create(drive);
    await source.store.save(_course('remote'));
    await source.service.syncPendingChangesNow();
    final target = await _Device.create(drive, automatic: true);
    await target.service.startListeningOnly(flushPendingChanges: false);
    final downloading = Completer<void>();
    final release = Completer<void>();
    drive.beforeTimetableDownload = () async {
      downloading.complete();
      await release.future;
    };
    final operation = target.service.checkForRemoteChangesNow();
    final rejected = expectLater(
      operation,
      throwsA(isA<GoogleDriveAuthException>()),
    );
    await downloading.future;
    final writesBeforeStop = drive.writes.length;
    final stopped = target.service.stop();
    await target.store.save(_course('pending-after-stop'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    release.complete();
    await rejected;
    await stopped;
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(drive.writes, hasLength(writesBeforeStop));
    expect(target.store.classes.single.id, 'pending-after-stop');
    expect(target.store.hasPendingSync, isTrue);
  });

  test(
    'a mismatched restored Google session cannot receive linked account data',
    () async {
      final drive = _TimetableDrive();
      final device = await _Device.create(drive);
      await device.store.save(_course('private-course'));
      device.auth.email = 'another-account@example.com';

      await expectLater(
        device.service.syncPendingChangesNow(),
        throwsA(isA<GoogleDriveAuthException>()),
      );
      expect(drive.requests, isEmpty);
      expect(drive.files, isEmpty);
      expect(device.store.classes.single.id, 'private-course');
      expect(device.store.hasPendingSync, isTrue);
      expect(device.service.statusNotifier.value.lastSyncedAt, isNull);
    },
  );

  test(
    'legacy local timetable migrates without replacing existing cloud courses',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      await source.store.save(_course('remote'));
      await source.service.syncPendingChangesNow();
      final migrated = await _Device.create(
        drive,
        initial: {
          TimetableStore.storageKey: jsonEncode({
            'version': 1,
            'activeYear': 2026,
            'activeSemester': '2',
            'classes': [_course('legacy').toJson()],
            'termNames': {
              '2026': {'2': '기존 시간표'},
            },
          }),
        },
      );

      expect(migrated.store.hasPendingSync, isTrue);
      await migrated.service.start();
      expect(migrated.store.classes.map((c) => c.id).toSet(), {
        'remote',
        'legacy',
      });
      expect(migrated.store.activeName, '기존 시간표');
      expect(await migrated.service.hasPendingChanges(), isFalse);
      final fresh = await _Device.create(drive);
      await fresh.service.checkForRemoteChangesNow();
      expect(fresh.store.classes.map((c) => c.id).toSet(), {
        'remote',
        'legacy',
      });
    },
  );

  test(
    'ordinary event changes do not upload a synchronized timetable',
    () async {
      final drive = _TimetableDrive();
      final device = await _Device.create(drive);
      await device.store.save(_course('course'));
      await device.service.syncPendingChangesNow();
      drive.writes.clear();
      final event = CalendarEvent(
        id: 'event',
        title: 'Ordinary event',
        startAt: DateTime(2026, 9, 25, 9),
        endAt: DateTime(2026, 9, 25, 10),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: DateTime.utc(2026, 9, 25),
        updatedAt: DateTime.utc(2026, 9, 25),
        syncStatus: 'pending',
      );
      await device.events.save(event);
      await device.service.queueEventUpsert(event);
      await device.service.syncPendingChangesNow();

      expect(drive.writes, ['daily-sync-v2-event-event.json']);
      expect(device.store.classes.single.id, 'course');
      expect(await device.service.hasPendingChanges(), isFalse);
    },
  );

  test(
    'imogi items sync through their own Drive document with completion and deletion',
    () async {
      final drive = _TimetableDrive();
      final source = await _Device.create(drive);
      final parcel = await source.settings.imogiStore.add('택배 반품하기');
      final call = await source.settings.imogiStore.add('교수님께 질문하기');
      await source.service.syncPendingChangesNow();
      expect(drive.writes, ['daily-sync-v2-imogi.json']);
      expect(await source.service.hasPendingChanges(), isFalse);

      final target = await _Device.create(drive);
      await target.service.checkForRemoteChangesNow();
      final imogi = target.settings.imogiStore;
      expect(imogi.openCount, 2);
      expect(imogi.items.map((item) => item.title).toSet(), {
        '택배 반품하기',
        '교수님께 질문하기',
      });
      await imogi.setCompleted(parcel.id, true);
      await imogi.remove(call.id);
      await target.service.syncPendingChangesNow();

      await source.service.checkForRemoteChangesNow();
      final merged = source.settings.imogiStore;
      expect(merged.openCount, 0);
      expect(merged.items.single.id, parcel.id);
      expect(merged.items.single.completed, isTrue);
      expect(await target.events.pendingSyncEvents(), isEmpty);
      expect(target.store.classes, isEmpty);
    },
  );

  test(
    'an offline imogi upload merges instead of dropping remote items',
    () async {
      final drive = _TimetableDrive();
      final first = await _Device.create(drive);
      await first.settings.imogiStore.add('전화하기');
      await first.service.syncPendingChangesNow();

      final second = await _Device.create(drive);
      await second.settings.imogiStore.add('앱 버그 수정하기');
      await second.service.syncPendingChangesNow();

      final items =
          (drive.payload('daily-sync-v2-imogi.json')['document']
                  as Map)['items']
              as Map;
      expect(items, hasLength(2));
      expect(second.settings.imogiStore.openCount, 2);
      expect(await second.service.hasPendingChanges(), isFalse);
    },
  );

  group('unreadable local document (#867)', () {
    Future<void> uploadEvent(_Device device, String id) async {
      final event = _pendingEvent(id);
      await device.events.save(event);
      await device.service.queueEventUpsert(event);
      await device.service.syncPendingChangesNow();
    }

    for (final document in ['timetable', 'imogi']) {
      final timetable = document == 'timetable';
      final file = timetable ? _timetableFile : 'daily-sync-v2-imogi.json';
      // The state a store is in after its saved value failed to load.
      void setLoadError(_Device device, Object? error) => timetable
          ? device.store.loadError = error
          : device.settings.imogiStore.loadError = error;
      Future<void> changeDocument(_Device device) async {
        if (timetable) {
          await device.store.save(_course('remote-course'));
        } else {
          await device.settings.imogiStore.add('원격 잊모기');
        }
        await device.service.syncPendingChangesNow();
      }

      test('resume, manual sync and backup go on without the unreadable '
          '$document', () async {
        final drive = _TimetableDrive();
        final other = await _Device.create(drive);
        final device = await _Device.create(drive);
        await device.service.checkForRemoteChangesNow();
        setLoadError(device, StateError('unreadable'));
        drive.writes.clear();

        await uploadEvent(other, 'resume');
        await device.service.syncPendingChangesNow(restoreAfterBackup: true);
        expect(await device.events.findById('resume'), isNotNull);
        expect(device.service.statusNotifier.value.message, contains('건너뛰었어요'));

        await uploadEvent(other, 'manual');
        await device.service.syncPendingChangesNow(restoreAfterBackup: true);
        expect(await device.events.findById('manual'), isNotNull);

        await uploadEvent(device, 'local');
        expect(await device.events.pendingSyncEvents(), isEmpty);
        expect(drive.writes, isNot(contains(file)));
        // Logout still sees data that never reached Drive.
        expect(await device.service.hasPendingChanges(), isTrue);
      });

      test('a remote $document change waits until the local one is readable '
          'while events apply', () async {
        final drive = _TimetableDrive();
        final other = await _Device.create(drive);
        final device = await _Device.create(drive);
        await device.service.checkForRemoteChangesNow();
        final cursor = device.settings.driveChangePageToken(device.auth.email);
        await changeDocument(other);
        await uploadEvent(other, 'with-document');
        setLoadError(device, StateError('unreadable'));
        drive.writes.clear();

        await device.service.checkForRemoteChangesNow();
        expect(await device.events.findById('with-document'), isNotNull);
        expect(device.settings.driveChangePageToken(device.auth.email), cursor);
        expect(drive.writes, isEmpty);

        setLoadError(device, null);
        await device.service.checkForRemoteChangesNow();
        expect(
          timetable
              ? device.store.classes.map((course) => course.id)
              : device.settings.imogiStore.items.map((item) => item.title),
          [timetable ? 'remote-course' : '원격 잊모기'],
        );
        expect(
          device.settings.driveChangePageToken(device.auth.email),
          isNot(cursor),
        );
      });

      test('a rejected cursor keeps the remote $document for the first check '
          'after the local one is readable (#1322)', () async {
        final drive = _TimetableDrive();
        final other = await _Device.create(drive);
        final device = await _Device.create(drive);
        final email = device.auth.email;
        await device.service.checkForRemoteChangesNow();
        expect(device.settings.driveDocumentsBootstrapped(email), isTrue);
        await changeDocument(other);
        setLoadError(device, StateError('unreadable'));
        await device.settings.saveDriveChangePageToken(
          accountEmail: email,
          pageToken: _rejectedCursor,
        );

        await device.service.checkForRemoteChangesNow();
        expect(device.settings.driveChangePageToken(email), drive.cursor);

        setLoadError(device, null);
        await device.service.checkForRemoteChangesNow();
        expect(
          timetable
              ? device.store.classes.map((course) => course.id)
              : device.settings.imogiStore.items.map((item) => item.title),
          [timetable ? 'remote-course' : '원격 잊모기'],
        );
        expect(device.settings.driveDocumentsBootstrapped(email), isTrue);
      });
    }
  });

  group('unreadable local templates (#1320)', () {
    const damaged = '{"version":1,"owners":"비밀 메모"}';
    EventTemplate template(String id) => EventTemplate(
      id: id,
      name: id,
      title: id,
      startMinutes: 540,
      endMinutes: 600,
      categoryId: EventCategory.basic.id,
    );
    String? stored(_Device device) =>
        device.preferences.getString(EventTemplateStore.storageKey);
    Future<void> store(_Device device, String? raw) async => raw == null
        ? await device.preferences.remove(EventTemplateStore.storageKey)
        : await device.preferences.setString(
            EventTemplateStore.storageKey,
            raw,
          );
    List<String> names(_Device device) => [
      for (final item in device.settings.eventTemplates.templates) item.name,
    ];

    /// The skip is told without the exception or any stored text.
    void expectSkipped(_Device device) {
      final status = device.service.statusNotifier.value;
      expect(status.error, isNull);
      expect(status.message, contains('읽을 수 없는 일정 템플릿 데이터는 건너뛰었어요'));
      expect(status.message, isNot(contains('비밀')));
      expect(status.message, isNot(contains('Exception')));
      expect(stored(device), damaged);
    }

    for (final firstRestore in [true, false]) {
      test('${firstRestore ? 'the first restore' : 'a remote change'} leaves '
          'only the templates out', () async {
        final drive = _TimetableDrive();
        final other = await _Device.create(drive);
        await other.settings.eventTemplates.save(template('first'));
        await other.service.syncPendingChangesNow();
        final device = await _Device.create(drive);
        if (!firstRestore) {
          await device.service.checkForRemoteChangesNow();
          expect(names(device), ['first']);
        }
        final readable = stored(device);
        await other.settings.eventTemplates.save(template('second'));
        await other.settings.imogiStore.add('원격 잊모기');
        await other.service.syncPendingChangesNow();
        await store(device, damaged);
        final templatesOnDrive = drive.payload(_templatesFile);

        // Start, then coming back with changes of this device.
        for (var run = 0; run < 2; run++) {
          await device.service.checkForRemoteChangesNow();
          expectSkipped(device);
        }
        expect(device.settings.imogiStore.items.single.title, '원격 잊모기');
        await device.settings.save(
          device.settings.load().copyWith(use24HourTime: false),
        );
        await device.store.save(_course('local-course'));
        await device.settings.imogiStore.add('이 기기 잊모기');
        await device.events.save(_pendingEvent('local-event'));
        drive.writes.clear();
        await device.service.syncPendingChangesNow(restoreAfterBackup: true);
        expectSkipped(device);
        expect(drive.writes.toSet(), {
          'daily-sync-v2-event-local-event.json',
          'daily-sync-v2-settings.json',
          _timetableFile,
          'daily-sync-v2-imogi.json',
        });
        expect(drive.payload(_templatesFile), templatesOnDrive);
        // Logout still sees data that is not known to be on Drive.
        expect(await device.service.hasPendingChanges(), isTrue);

        await store(device, readable);
        await device.service.syncPendingChangesNow(restoreAfterBackup: true);
        expect(names(device), ['first', 'second']);
        expect(await device.service.hasPendingChanges(), isFalse);
      });
    }
  });

  test('event templates sync through their own Drive document', () async {
    const file = 'daily-sync-v2-templates.json';
    final drive = _TimetableDrive();
    final source = await _Device.create(drive);
    final template = EventTemplate(
      id: 'workout',
      name: '저녁 운동',
      title: '운동',
      startMinutes: 19 * 60,
      endMinutes: 20 * 60,
      categoryId: EventCategory.basic.id,
      reminderMinutesBeforeList: const [10],
    );
    await source.settings.eventTemplates.save(template);
    await source.service.syncPendingChangesNow();
    expect(drive.writes, [file]);
    expect(drive.payload(file)['type'], 'eventTemplates');
    expect(source.settings.eventTemplates.hasPendingSync, isFalse);

    final target = await _Device.create(drive);
    await target.service.checkForRemoteChangesNow();
    expect(
      target.settings.eventTemplates.templates.single.toJson(),
      template.toJson(),
    );
    // A template is not an event: nothing is created on restore.
    expect(await target.events.allEventsForSync(), isEmpty);

    await target.settings.saveDriveChangePageToken(
      accountEmail: target.auth.email,
      pageToken: drive.cursor,
    );
    await source.settings.eventTemplates.delete(template.id);
    await source.service.syncPendingChangesNow();
    await target.service.checkForRemoteChangesNow();
    expect(target.settings.eventTemplates.templates, isEmpty);
    expect(target.settings.eventTemplates.hasPendingSync, isFalse);
  });
}

CalendarEvent _pendingEvent(String id) => CalendarEvent(
  id: id,
  title: id,
  startAt: DateTime(2026, 9, 25, 9),
  endAt: DateTime(2026, 9, 25, 10),
  allDay: false,
  category: EventCategory.basic,
  colorValue: EventCategory.basic.colorValue,
  createdAt: DateTime.utc(2026, 9, 25),
  updatedAt: DateTime.utc(2026, 9, 25),
  syncStatus: 'pending',
);

Map<String, Object?> _envelope(TimetableSyncDocument document) => {
  'schemaVersion': 2,
  'type': 'timetable',
  'document': document.toJson(),
};

TimetableClass _course(
  String id, {
  String? title,
  LectureMode mode = LectureMode.inPerson,
}) => TimetableClass(
  id: id,
  title: title ?? id,
  academicYear: 2026,
  semester: '2',
  defaultMode: mode,
  meetings: const [
    ClassMeeting(
      id: 'meeting',
      weekday: 1,
      startMinute: 540,
      endMinute: 600,
      classroom: '공학관 101',
    ),
  ],
);

Future<void> _until(bool Function() done) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('The queued timetable change did not complete');
}

class _Device {
  _Device(
    this.preferences,
    this.settings,
    this.auth,
    this.database,
    this.events,
    this.service,
    this.client,
  );
  final SharedPreferences preferences;
  final SettingsRepository settings;
  final _Auth auth;
  final AppDatabase database;
  final DriftEventRepository events;
  final GoogleDriveSyncService service;
  final http.Client client;
  bool _closed = false;
  TimetableStore get store => settings.timetableStore;
  static int _serial = 0;

  static Future<_Device> create(
    _TimetableDrive drive, {
    bool automatic = false,
    Map<String, Object> initial = const {},
    Map<String, _TimetableDrive>? accountDrives,
  }) async {
    SharedPreferences.setMockInitialValues({
      'deviceId': 'device-${++_serial}',
      ...initial,
    });
    final preferences = await SharedPreferences.getInstance();
    final settings = SettingsRepository(preferences: preferences);
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'tester@example.com'),
    );
    final auth = _Auth();
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final events = DriftEventRepository(database);
    final client = MockClient(
      (request) => (accountDrives?[auth.email] ?? drive).handle(request),
    );
    final service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: auth,
      eventRepository: events,
      notificationService: _Notifications(),
      settingsRepository: settings,
      httpClient: client,
      changeSyncDelay: automatic ? Duration.zero : const Duration(days: 1),
      automaticRetryDelays: const [],
    );
    final device = _Device(
      preferences,
      settings,
      auth,
      database,
      events,
      service,
      client,
    );
    addTearDown(device.close);
    return device;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await service.stop();
    service.dispose();
    client.close();
    await auth.changes.close();
    await database.close();
  }
}

class _TimetableDrive {
  final files =
      <String, ({String name, Map<String, Object?> data, int version})>{};
  final changes = <Map<String, Object?>>[];
  final requests = <http.Request>[];
  final writes = <String>[];
  FutureOr<void> Function()? beforeWrite;
  Future<void> Function()? beforeTimetableDownload;
  int preconditionFailures = 0;
  int timetableDownloads = 0;
  String get cursor => '${changes.length}';

  void seed(String id, String name, Map<String, Object?> data) {
    files[id] = (
      name: name,
      data: data,
      version: (files[id]?.version ?? 0) + 1,
    );
    changes.add({
      'fileId': id,
      'removed': false,
      'file': {'id': id, 'name': name, 'trashed': false},
    });
  }

  Map<String, Object?> payload(String name) =>
      files.values.firstWhere((file) => file.name == name).data;

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    final path = request.url.path;
    final id = request.url.pathSegments.last;
    if (request.method == 'GET' && path == '/drive/v3/changes/startPageToken') {
      return _json({'startPageToken': cursor});
    }
    if (request.method == 'GET' && path == '/drive/v3/changes') {
      if (request.url.queryParameters['pageToken'] == _rejectedCursor) {
        return http.Response(
          '{"error":{"code":400,"errors":[{"location":"pageToken"}]}}',
          400,
        );
      }
      final previous = int.parse(request.url.queryParameters['pageToken']!);
      return _json({
        'changes': changes.skip(previous).toList(),
        'newStartPageToken': cursor,
      });
    }
    if (request.method == 'GET' && path == '/drive/v3/files') {
      final query = request.url.queryParameters['q'] ?? '';
      final equals = RegExp(
        "name = '([^']+)'",
      ).allMatches(query).map((match) => match[1]!).toSet();
      final prefixes = RegExp(
        "name contains '([^']+)'",
      ).allMatches(query).map((match) => match[1]!);
      return _json({
        'files': [
          for (final entry in files.entries)
            if (equals.contains(entry.value.name) ||
                prefixes.any(entry.value.name.contains))
              {'id': entry.key, 'name': entry.value.name},
        ],
      });
    }
    if (request.method == 'GET' && path.startsWith('/drive/v3/files/')) {
      final file = files[id];
      if (file == null) return http.Response('', 404);
      final snapshot = _json(file.data);
      if (file.name == _timetableFile) {
        timetableDownloads++;
        final action = beforeTimetableDownload;
        beforeTimetableDownload = null;
        await action?.call();
      }
      return snapshot;
    }
    if (request.method == 'GET' && path.startsWith('/drive/v2/files/')) {
      final file = files[id];
      if (file == null) return http.Response('', 404);
      return _json({
        'etag': '"${file.version}"',
        'md5Checksum': md5
            .convert(utf8.encode(jsonEncode(file.data)))
            .toString(),
      });
    }
    if (request.method == 'PUT') {
      final action = beforeWrite;
      beforeWrite = null;
      await action?.call();
      final file = files[id];
      if (file == null) return http.Response('', 404);
      if (request.headers['if-match'] != '"${file.version}"') {
        preconditionFailures++;
        return http.Response('', 412);
      }
      writes.add(file.name);
      seed(id, file.name, jsonDecode(request.body) as Map<String, Object?>);
      return _json({'id': id});
    }
    if (request.method == 'POST') {
      final boundary = request.headers['content-type']!.split('boundary=').last;
      final jsonParts = request.body
          .split('--$boundary')
          .where((part) => part.contains('\r\n\r\n'))
          .map(
            (part) =>
                jsonDecode(part.substring(part.indexOf('\r\n\r\n') + 4).trim())
                    as Map<String, Object?>,
          )
          .toList();
      final name = jsonParts.first['name'] as String;
      expect(jsonParts.first['parents'], ['appDataFolder']);
      final key = name == _timetableFile
          ? 'timetable'
          : 'created-${files.length}';
      writes.add(name);
      seed(key, name, jsonParts.last);
      return _json({'id': key});
    }
    return http.Response('Unexpected request: ${request.method} $path', 500);
  }
}

http.Response _json(Map<String, Object?> data) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

class _Auth extends GoogleDriveAuthService {
  String email = 'tester@example.com';
  final changes = StreamController<GoogleDriveAccount?>.broadcast();
  @override
  GoogleDriveAccount get currentAccount => GoogleDriveAccount(email: email);
  @override
  Stream<GoogleDriveAccount?> get accountChanges => changes.stream;
  @override
  Future<void> initialize() async {}
  @override
  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) async => const {'Authorization': 'Bearer test-token'};
}

class _Notifications implements NotificationService {
  @override
  Future<void> initialize() async {}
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
  Future<String> permissionSummary() async => '';
}
