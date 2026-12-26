import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/data/event_template_store.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../support/fake_app_data_drive.dart';

const _a = 'a@example.com';
const _b = 'b@example.com';

class _Notifications extends Fake implements NotificationService {}

/// Refuses every write while [failing].
class _Store extends InMemorySharedPreferencesStore {
  _Store() : super.withData({'flutter.deviceId': 'device'});
  var failing = false;
  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      !(failing && key.endsWith(EventTemplateStore.storageKey)) &&
      await super.setValue(valueType, key, value);
}

/// #1538
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, FakeAppDataDrive> drives;
  late FakeGoogleAuth auth;
  late _Store storage;
  late SettingsRepository settings;
  late AppDatabase database;
  late GoogleDriveSyncService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = storage = _Store();
    FlutterSecureStorage.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    drives = {_a: FakeAppDataDrive(), _b: FakeAppDataDrive()};
    auth = FakeGoogleAuth(_a);
    database = AppDatabase.forTesting(NativeDatabase.memory());
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: auth,
      eventRepository: DriftEventRepository(database),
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

  Future<void> save(String name) => settings.eventTemplates.save(
    EventTemplate(
      id: name,
      name: name,
      title: name,
      startMinutes: 19 * 60,
      endMinutes: 20 * 60,
      categoryId: EventCategory.basic.id,
      reminderMinutesBeforeList: const [10],
    ),
  );

  Set<String> shown() => {
    for (final template in settings.eventTemplates.templates) template.name,
  };

  /// The same calls, in the same order, as the account screen.
  Future<void> connect(String email) async {
    auth.email = email;
    await settings.saveGoogleAccount(GoogleAccount(email: email));
    await service.startListeningOnly(flushPendingChanges: false);
    await service.syncPendingChangesNow(restoreAfterBackup: true);
  }

  Future<void> disconnect() async {
    await auth.signOut();
    await settings.deleteGoogleAccount();
  }

  Future<void> logout() async {
    await service.stop();
    await auth.signOut();
    await settings.resetAll();
  }

  test('templates made before linking join the account, reach Drive and '
      'survive a logout', () async {
    await connect(_a);
    await save('계정');
    await service.syncPendingChangesNow();
    await disconnect();
    await save('운동');
    expect(shown(), {'운동'});

    await connect(_a);
    expect(shown(), {'계정', '운동'});
    expect(await service.hasPendingChanges(), isFalse);

    await logout();
    expect(shown(), isEmpty);
    await connect(_a);
    expect(shown(), {'계정', '운동'});
  });

  test('they join one account only, and accounts still never mix', () async {
    await save('운동');
    await connect(_a);
    await connect(_b);
    expect(shown(), isEmpty);
    expect(drives[_b]!.names, isNot(contains(templatesDriveFile)));
    await disconnect();
    expect(shown(), isEmpty);
  });

  test('a failed merge keeps them, and the next start finishes it', () async {
    await save('운동');
    storage.failing = true;
    await settings.saveGoogleAccount(const GoogleAccount(email: _a));
    // The app is closed here; what reached the disk is what the next start has.
    storage.failing = false;
    final preferences = await SharedPreferences.getInstance();
    await preferences.reload();
    final next = SettingsRepository(preferences: preferences);
    expect(next.eventTemplates.templates, isEmpty);
    expect(next.eventTemplates.hasPendingSyncElsewhere, isTrue);

    await next.adoptSignedOutTemplates();
    expect(next.eventTemplates.templates.single.name, '운동');
    expect(next.eventTemplates.hasPendingSync, isTrue);
    expect(next.eventTemplates.hasPendingSyncElsewhere, isFalse);
  });

  test('a change that another account never uploaded is known', () async {
    await settings.saveGoogleAccount(const GoogleAccount(email: _a));
    await save('A 계정');
    expect(settings.eventTemplates.hasPendingSyncElsewhere, isFalse);
    await settings.saveGoogleAccount(const GoogleAccount(email: _b));
    expect(settings.eventTemplates.hasPendingSync, isFalse);
    expect(settings.eventTemplates.hasPendingSyncElsewhere, isTrue);
  });
}
