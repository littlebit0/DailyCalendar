import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/settings_sync_document.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';

/// #1505: settings that reached Drive must count as backed up.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const email = 'a@example.com';
  const oldField = 'calendarShowOvernightEventsOnFollowingDays';

  late FakeAppDataDrive drive;
  late SettingsRepository settings;
  late GoogleDriveSyncService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    drive = FakeAppDataDrive();
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(email),
      eventRepository: DriftEventRepository(database),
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
  });

  Future<void> save(AppSettings Function(AppSettings) change) =>
      settings.save(change(settings.load()));

  Future<void> uploadCompletely() async {
    expect(settings.hasPendingSettingsSync, isTrue);
    await service.syncPendingChangesNow();
    expect(service.statusNotifier.value.error, isNull);
    expect(service.statusNotifier.value.message, '백업 완료');
    expect(await service.hasPendingChanges(), isFalse);
  }

  Map<String, Object?> register(Object? value, DateTime at) =>
      SettingsSyncValue(value, at, 'other').toJson();

  /// Another device adds [fields] to the settings file.
  void addToDrive(Map<String, Object?> fields) {
    final file = drive.files.entries.singleWhere(
      (file) => file.value.name == settingsDriveFile,
    );
    final data = Map<String, Object?>.from(file.value.data);
    data['fieldRevisions'] = {...data['fieldRevisions'] as Map, ...fields};
    drive.put(file.key, settingsDriveFile, data);
  }

  Map<String, Object?> driveFields() => Map<String, Object?>.from(
    drive.payload(settingsDriveFile)['fieldRevisions'] as Map,
  );

  for (final order in [
    ['holiday', 'basic'],
    ['basic', 'holiday'],
    ['holiday', 'custom_1', 'basic'],
    ['basic', 'academic_x', 'holiday'],
  ]) {
    test('hiding $order one after another is a completed backup', () async {
      for (var i = 1; i <= order.length; i++) {
        await save((s) => s.copyWith(hiddenCategoryIds: order.sublist(0, i)));
        await uploadCompletely();
        // The order they were hidden in stays as it is on this device.
        expect(settings.load().hiddenCategoryIds, order.sublist(0, i));
      }
      for (final id in order) {
        expect((driveFields()['hidden/$id'] as Map)['value'], isTrue);
      }
    });
  }

  test('fields and values of another version do not block the backup and '
      'stay on Drive', () async {
    await save((s) => s.copyWith(hiddenCategoryIds: ['holiday', 'basic']));
    await uploadCompletely();
    final added = {
      oldField: register(true, DateTime.utc(2026)),
      'category/basic/icon': register('star', DateTime.utc(2026)),
      'appTextSize': register('gigantic', DateTime.utc(2100)),
    };
    addToDrive(added);
    for (final use24HourTime in [false, true, false]) {
      await save((s) => s.copyWith(use24HourTime: use24HourTime));
      await uploadCompletely();
      final fields = driveFields();
      for (final MapEntry(:key, :value) in added.entries) {
        expect(fields[key], value, reason: key);
      }
      expect((fields['use24HourTime'] as Map)['value'], use24HourTime);
    }
  });

  test('a known value of another device is still applied first', () async {
    await save((s) => s.copyWith(use24HourTime: false));
    await uploadCompletely();
    const profile = AcademicProfile(
      universityId: 'khu',
      universityName: '경희대학교',
      schoolKind: 'fourYear',
    );
    addToDrive({
      'academicProfile': register(profile.toJson(), DateTime.utc(2100)),
    });
    await save((s) => s.copyWith(weekStartsOnMonday: true));
    await expectLater(
      service.syncPendingChangesNow(),
      throwsA(isA<GoogleDriveSyncException>()),
    );
    expect(settings.hasPendingSettingsSync, isTrue);

    await service.syncPendingChangesNow(restoreAfterBackup: true);
    expect(settings.load().academicProfile, profile);
    expect(settings.hasPendingSettingsSync, isFalse);
  });

  test('a school this version cannot read is not taken as applied', () async {
    await save((s) => s.copyWith(use24HourTime: false));
    await uploadCompletely();
    final future = register({
      'universityId': 'new',
      'universityName': '새 학교',
      'schoolKind': 'graduateSchool',
    }, DateTime.utc(2100));
    addToDrive({'academicProfile': future});
    await save((s) => s.copyWith(weekStartsOnMonday: true));
    // Whether the run fails or leaves the settings out is not the point here.
    try {
      await service.syncPendingChangesNow();
    } on GoogleDriveSyncException {
      // Reported to the user.
    }
    expect(settings.hasPendingSettingsSync, isTrue);
    expect(driveFields()['academicProfile'], future);
  });

  test('a setting changed during the upload stays pending', () async {
    await save((s) => s.copyWith(hiddenCategoryIds: ['holiday', 'basic']));
    var changed = false;
    drive.intercept = (request) async {
      if (request.method != 'POST' || changed) return null;
      changed = true;
      await save((s) => s.copyWith(use24HourTime: false));
      return null;
    };
    await expectLater(
      service.syncPendingChangesNow(),
      throwsA(isA<GoogleDriveSyncException>()),
    );
    expect(changed, isTrue);
    expect(settings.hasPendingSettingsSync, isTrue);
    await uploadCompletely();
    expect((driveFields()['use24HourTime'] as Map)['value'], isFalse);
  });
}

class _Notifications extends Fake implements NotificationService {}
