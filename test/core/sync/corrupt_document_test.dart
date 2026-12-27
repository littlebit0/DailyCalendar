import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/settings_sync_document.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

const _labels = {
  settingsDriveFile: '설정',
  timetableDriveFile: '시간표',
  imogiDriveFile: '잊모기',
  templatesDriveFile: '일정 템플릿',
};

/// #1316: one unreadable document on Drive must not stop the events and the
/// other documents.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAppDataDrive drive;
  late SyncDevice source;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    drive = FakeAppDataDrive();
    source = await SyncDevice.create('source', drive, eventsOnly: false);
  });

  Future<void> addEvent(SyncDevice device, String id) => device.repository.save(
    CalendarEvent(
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
    ),
  );
  Future<Set<String>> eventIds(SyncDevice device) async => {
    for (final event in await device.repository.allEventsForSync()) event.id,
  };

  /// Adds [name] to a document; for the settings, a hidden category.
  Future<void> change(SyncDevice device, String file, String name) async {
    final settings = device.settings;
    switch (file) {
      case settingsDriveFile:
        final current = settings.load();
        await settings.save(
          current.copyWith(
            hiddenCategoryIds: [...current.hiddenCategoryIds, name]..sort(),
          ),
        );
      case timetableDriveFile:
        await settings.timetableStore.createTerm(
          2026,
          name.length.isOdd ? '1' : '2',
          period: TimetablePeriod(
            start: DateTime(2026, 9),
            end: DateTime(2026, 12, 21),
          ),
        );
      case imogiDriveFile:
        await settings.imogiStore.add(name);
      case templatesDriveFile:
        await settings.eventTemplates.save(
          EventTemplate(
            id: name,
            name: name,
            title: name,
            startMinutes: 540,
            endMinutes: 600,
            categoryId: EventCategory.basic.id,
          ),
        );
    }
  }

  Set<String> shown(SyncDevice device, String file) => {
    ...switch (file) {
      settingsDriveFile => device.settings.load().hiddenCategoryIds,
      timetableDriveFile => [
        for (final term in device.settings.timetableStore.terms) term.semester,
      ],
      imogiDriveFile => [
        for (final item in device.settings.imogiStore.items) item.title,
      ],
      _ => [
        for (final item in device.settings.eventTemplates.templates) item.name,
      ],
    },
  };

  Future<void> changeAll(SyncDevice device, String name) async {
    for (final file in _labels.keys) {
      await change(device, file, name);
    }
    await addEvent(device, name);
  }

  Future<void> expectSame(SyncDevice device) async {
    for (final file in _labels.keys) {
      expect(shown(device, file), shown(source, file), reason: file);
      expect(shown(device, file), isNotEmpty, reason: file);
    }
    expect(await eventIds(device), await eventIds(source));
    expect(await device.service.hasPendingChanges(), isFalse);
    expect(device.service.statusNotifier.value.message, isNot(contains('건너뛰')));
  }

  String driveId(String file) =>
      drive.files.entries.singleWhere((entry) => entry.value.name == file).key;

  /// Drive answers with [body] for this file until it is repaired.
  void damage(String file, String body) {
    final id = driveId(file);
    drive.put(id, file, drive.payload(file));
    drive.intercept = (request) {
      if (request.method == 'PUT' && request.url.path.endsWith(id)) {
        fail('an unreadable document must not be overwritten');
      }
      return switch (request.url.path) {
        final path when path == '/drive/v3/files/$id' => http.Response(
          body,
          200,
        ),
        final path when path == '/drive/v2/files/$id' => http.Response(
          jsonEncode({
            'etag': '"${drive.files[id]!.version}"',
            'md5Checksum': md5.convert(utf8.encode(body)).toString(),
          }),
          200,
        ),
        _ => null,
      };
    };
  }

  void expectSkipped(SyncDevice device, String file) {
    final status = device.service.statusNotifier.value;
    expect(status.error, isNull);
    expect(
      status.message,
      contains('Google Drive에서 읽을 수 없는 ${_labels[file]} 데이터는 건너뛰었어요'),
    );
    expect(status.message, isNot(contains('Exception')));
  }

  for (final file in _labels.keys) {
    for (final (name, body) in [
      ('another format', '{"schemaVersion":99}'),
      ('broken JSON', '{"schemaVersion":2,'),
      ('no object', '[]'),
    ]) {
      group('$file with $name', () {
        test('leaves only itself out of the first restore', () async {
          await changeAll(source, 'one');
          await source.sync();
          damage(file, body);
          final device = await SyncDevice.create('b', drive, eventsOnly: false);
          for (var run = 0; run < 2; run++) {
            await device.service.checkForRemoteChangesNow();
            expectSkipped(device, file);
          }
          expect(await eventIds(device), {'one'});
          for (final other in _labels.keys) {
            expect(
              shown(device, other),
              other == file ? isEmpty : shown(source, other),
              reason: other,
            );
          }
          // An unreadable document is not a missing one.
          expect(await device.service.hasPendingChanges(), isFalse);

          drive.intercept = null;
          await device.service.checkForRemoteChangesNow();
          await expectSame(device);
        });

        test('leaves only itself out of a change check', () async {
          await changeAll(source, 'one');
          await source.sync();
          final device = await SyncDevice.create('b', drive, eventsOnly: false);
          await device.sync();
          final before = shown(device, file);
          await changeAll(source, 'four');
          await source.sync();
          damage(file, body);
          final writes = drive.writes.length;
          await device.service.checkForRemoteChangesNow();
          expectSkipped(device, file);
          expect(await eventIds(device), {'one', 'four'});
          for (final other in _labels.keys) {
            expect(
              shown(device, other),
              other == file ? before : shown(source, other),
              reason: other,
            );
          }
          expect(drive.writes, hasLength(writes));

          drive.intercept = null;
          await device.service.checkForRemoteChangesNow();
          await expectSame(device);
        });

        test('with a change here waiting, the rest syncs both ways', () async {
          await changeAll(source, 'one');
          await source.sync();
          final device = await SyncDevice.create('b', drive, eventsOnly: false);
          await device.sync();
          await addEvent(source, 'from-source');
          await source.sync();
          damage(file, body);
          await changeAll(device, 'four');
          final mine = shown(device, file);
          drive.writes.clear();

          for (final sync in [
            () => device.service.syncPendingChangesNow(
              promptIfNecessary: true,
              restoreAfterBackup: true,
            ),
            () =>
                device.service.syncPendingChangesNow(restoreAfterBackup: true),
            device.service.syncPendingChangesNow,
          ]) {
            await sync();
            expectSkipped(device, file);
          }
          expect(await eventIds(device), {'one', 'four', 'from-source'});
          expect(drive.writes.toSet(), {
            ..._labels.keys.where((other) => other != file),
            eventDriveFile('four'),
          });
          expect(shown(device, file), mine);
          // Not backed up yet: a logout still warns.
          expect(await device.service.hasPendingChanges(), isTrue);

          drive.intercept = null;
          await device.sync();
          await source.sync();
          await expectSame(device);
          expect(shown(source, file), mine);
        });
      });
    }

    test('a Drive error on $file still fails the run', () async {
      await changeAll(source, 'one');
      await source.sync();
      final id = driveId(file);
      drive.intercept = (request) => request.url.path == '/drive/v3/files/$id'
          ? http.Response('', 503)
          : null;
      final device = await SyncDevice.create('b', drive, eventsOnly: false);
      await expectLater(
        device.service.checkForRemoteChangesNow(),
        throwsA(isA<GoogleDriveSyncException>()),
      );
      expect(device.service.statusNotifier.value.error, isNotNull);
    });
  }

  group('settings with a school kind this version does not know', () {
    const known = AcademicProfile(
      universityId: 'khu',
      universityName: '경희대학교',
      schoolKind: 'fourYear',
      lmsUserId: 'student',
      lmsIntegrationEnabled: true,
    );
    final future = {...known.toJson(), 'schoolKind': 'graduateSchool'};

    void storeOnDrive(Object? profile, DateTime at) {
      final data =
          jsonDecode(jsonEncode(drive.payload(settingsDriveFile)))
              as Map<String, Object?>;
      (data['fieldRevisions'] as Map)['academicProfile'] = SettingsSyncValue(
        profile,
        at,
        'other',
      ).toJson();
      drive.put(driveId(settingsDriveFile), settingsDriveFile, data);
    }

    test('changes neither side and stops nothing else', () async {
      await changeAll(source, 'one');
      await source.settings.saveAcademicProfile(
        known,
        expectedGoogleEmail: 'a@example.com',
      );
      await source.sync();
      final device = await SyncDevice.create('b', drive, eventsOnly: false);
      await device.sync();
      expect(device.settings.load().academicProfile, known);

      storeOnDrive(future, DateTime.utc(2100));
      final onDrive = drive.payload(settingsDriveFile);
      await addEvent(source, 'two');
      await source.upload();
      await changeAll(device, 'four');
      final fresh = await SyncDevice.create('c', drive, eventsOnly: false);
      await fresh.settings.saveAcademicProfile(
        known,
        expectedGoogleEmail: 'a@example.com',
      );
      for (final other in [device, fresh]) {
        for (var run = 0; run < 2; run++) {
          await other.sync();
          expectSkipped(other, settingsDriveFile);
        }
        expect(await eventIds(other), {'one', 'two', 'four'});
        expect(shown(other, imogiDriveFile), {'one', 'four'});
        expect(other.settings.load().academicProfile, known);
        expect(await other.service.hasPendingChanges(), isTrue);
      }
      expect(drive.payload(settingsDriveFile), onDrive);

      // A version that knows the kind (here: a value this one knows) reads
      // the same file.
      final readable = {...future, 'schoolKind': 'juniorCollege'};
      storeOnDrive(readable, DateTime.utc(2100));
      for (final other in [device, fresh]) {
        await other.sync();
        expect(other.settings.load().academicProfile!.toJson(), readable);
        expect(await other.service.hasPendingChanges(), isFalse);
      }
    });

    test('is replaced by a school chosen here later', () async {
      await changeAll(source, 'one');
      await source.sync();
      storeOnDrive(future, DateTime.utc(2020));
      await source.settings.saveAcademicProfile(
        known,
        expectedGoogleEmail: 'a@example.com',
      );
      await source.sync();
      expect(source.service.statusNotifier.value.message, '동기화 완료');
      expect(
        ((drive.payload(settingsDriveFile)['fieldRevisions']
                as Map)['academicProfile']
            as Map)['value'],
        known.toJson(),
      );
    });
  });
}
