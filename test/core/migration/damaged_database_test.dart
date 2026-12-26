import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:daily/app/daily_bootstrap.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/migration/todo_database_migration_service.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/fake_app_data_drive.dart';

const _email = 'a@example.com';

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

/// #1537
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late File databaseFile;
  late SharedPreferences preferences;
  late SettingsRepository settings;

  Future<void> loadSettings() async {
    preferences = await SharedPreferences.getInstance();
    settings = SettingsRepository(preferences: preferences);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    await loadSettings();
    directory = Directory.systemTemp.createTempSync('daily-damaged-');
    databaseFile = File('${directory.path}/daily.sqlite');
  });

  tearDown(() => directory.deleteSync(recursive: true));

  TodoDatabaseMigrationService migration() {
    final service = TodoDatabaseMigrationService(
      databaseFile: () async => databaseFile,
      hasLinkedGoogleAccount: () => false,
      loadRemoteEvents: () async => [],
      backupMigratedEvents: () async {},
      onNoEvents: settings.clearDriveChangePageToken,
    );
    addTearDown(service.dispose);
    return service;
  }

  CalendarEvent event(int i) {
    final at = DateTime.utc(2026, 12, 1).add(Duration(hours: i));
    return CalendarEvent(
      id: 'event-$i',
      title: '일정 $i ${'가' * 60}',
      startAt: at,
      endAt: at.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: at,
      updatedAt: at,
      syncStatus: 'pending',
    );
  }

  /// Runs [action] with the event database open, as the app would.
  Future<T> withEvents<T>(
    Future<T> Function(DriftEventRepository events) action,
  ) async {
    final database = AppDatabase.forTesting(NativeDatabase(databaseFile));
    try {
      return await action(DriftEventRepository(database));
    } finally {
      await database.close();
    }
  }

  Future<void> store(int count) => withEvents((events) async {
    for (var i = 0; i < count; i++) {
      await events.save(event(i));
    }
  });

  Future<int> count() =>
      withEvents((events) async => (await events.allEventsForSync()).length);

  Matcher fails(TodoMigrationFailure failure) => throwsA(
    isA<TodoMigrationException>().having(
      (error) => error.failure,
      'failure',
      failure,
    ),
  );

  final damages = <String, Uint8List Function(Uint8List bytes)>{
    'the first 100 bytes': (bytes) => bytes..fillRange(0, 100, 0),
    'the second half': (bytes) => bytes.sublist(0, bytes.length ~/ 2),
    '8 KB in the middle': (bytes) => bytes
      ..fillRange(
        bytes.length ~/ 8192 * 4096,
        bytes.length ~/ 8192 * 4096 + 8192,
        0,
      ),
  };

  for (final MapEntry(key: name, value: damage) in damages.entries) {
    test('without $name the file is reported as damaged, and stays until a new '
        'one is asked for', () async {
      await store(400);
      final bytes = damage(await databaseFile.readAsBytes());
      await databaseFile.writeAsBytes(bytes, flush: true);
      await File('${databaseFile.path}-journal').writeAsBytes([]);
      await settings.saveDriveChangePageToken(
        accountEmail: _email,
        pageToken: '7',
      );
      final service = migration();

      for (var i = 0; i < 2; i++) {
        await expectLater(
          service.migrateIfNeeded(),
          fails(TodoMigrationFailure.damaged),
        );
      }
      expect(await databaseFile.readAsBytes(), bytes);
      expect(settings.driveChangePageToken(_email), '7');

      await service.startNewDatabase();
      expect((await service.migrateIfNeeded()).migrated, isFalse);
      expect(settings.driveChangePageToken(_email), isNull);
      expect(await count(), 0);
      final copies = databaseCopiesDirectory(databaseFile);
      final kept = copies.listSync().whereType<File>().singleWhere(
        (file) => file.path.endsWith('.sqlite'),
      );
      expect(await kept.readAsBytes(), bytes);

      // The kept file outlives the cleanup of update copies on later starts,
      // and goes with a logout.
      await service.migrateIfNeeded();
      expect(kept.existsSync(), isTrue);
      await deleteDatabaseCopies(databaseFile);
      expect(kept.existsSync(), isFalse);
      expect(await count(), 0);
    });
  }

  test('a file that is in use is not damaged and opens afterwards', () async {
    await store(1);
    final other = sqlite3.open(databaseFile.path);
    addTearDown(other.close);
    other.execute('BEGIN EXCLUSIVE');
    final service = migration();
    await expectLater(
      service.migrateIfNeeded(),
      fails(TodoMigrationFailure.busy),
    );
    other.execute('ROLLBACK');
    expect((await service.migrateIfNeeded()).migrated, isFalse);
    expect(await count(), 1);
  });

  test('an intact file without events keeps its change cursor', () async {
    await store(0);
    expect(await count(), 0);
    await settings.saveDriveChangePageToken(
      accountEmail: _email,
      pageToken: '7',
    );
    await migration().migrateIfNeeded();
    expect(settings.driveChangePageToken(_email), '7');
  });

  final losses = <String, Future<void> Function()>{
    'missing': () => databaseFile.delete(),
    'empty': () => databaseFile.writeAsBytes([], flush: true),
    'damaged and started new': () async {
      await databaseFile.writeAsBytes(
        (await databaseFile.readAsBytes())..fillRange(0, 100, 0),
        flush: true,
      );
      await migration().startNewDatabase();
    },
  };
  for (final MapEntry(key: name, value: lose) in losses.entries) {
    test('the events on Drive come back when the file is $name', () async {
      final drive = FakeAppDataDrive();
      await settings.saveGoogleAccount(const GoogleAccount(email: _email));
      Future<void> sync(DriftEventRepository events) async {
        final service = GoogleDriveSyncService(
          driveRequestDelay: Duration.zero,
          authService: FakeGoogleAuth(_email),
          eventRepository: events,
          notificationService: _Notifications(),
          settingsRepository: settings,
          httpClient: MockClient(drive.handle),
          changeSyncDelay: const Duration(days: 1),
          automaticRetryDelays: const [],
        );
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        await service.stop();
        service.dispose();
      }

      await store(3);
      await withEvents(sync);
      expect(settings.driveChangePageToken(_email), isNotNull);

      await lose();
      await migration().migrateIfNeeded();
      await withEvents(sync);
      expect(await count(), 3);
    });
  }

  for (final linked in [true, false]) {
    testWidgets('the damage screen asks before starting a new file '
        '(${linked ? 'Google linked' : 'no account'})', (tester) async {
      // Under the fake clock, futures made in setUp never complete.
      SharedPreferences.setMockInitialValues({'deviceId': 'device'});
      await loadSettings();
      if (linked) {
        await settings.saveGoogleAccount(const GoogleAccount(email: _email));
      }
      await settings.save(
        settings.load().copyWith(language: AppLanguage.korean),
      );
      final service = _Damaged();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            todoDatabaseMigrationServiceProvider.overrideWithValue(service),
          ],
          child: const DailyBootstrap(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('일정 파일을 읽을 수 없어요'), findsOneWidget);
      expect(find.textContaining('앱을 지우지 마세요'), findsOneWidget);
      expect(find.text('다시 시도'), findsOneWidget);

      await tester.tap(find.text('일정 파일 새로 만들기'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          linked ? 'Drive에 백업된 일정을 다시 받아요' : '이 기기에만 있던 일정은 돌아오지 않아요',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(service.calls, ['check']);

      await tester.tap(find.text('일정 파일 새로 만들기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('새로 만들기'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(service.calls, ['check', 'new', 'check']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  }

  testWidgets('a busy file only offers another try', (tester) async {
    // Under the fake clock, futures made in setUp never complete.
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    await loadSettings();
    await settings.save(settings.load().copyWith(language: AppLanguage.korean));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          todoDatabaseMigrationServiceProvider.overrideWithValue(
            _Damaged(TodoMigrationFailure.busy),
          ),
        ],
        child: const DailyBootstrap(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('일정을 아직 열 수 없어요'), findsOneWidget);
    expect(find.text('다시 시도'), findsOneWidget);
    expect(find.text('일정 파일 새로 만들기'), findsNothing);
  });
}

/// Fails until a new file is started, then stays on the progress screen.
class _Damaged extends Fake implements TodoDatabaseMigrationService {
  _Damaged([this.failure = TodoMigrationFailure.damaged]);
  final TodoMigrationFailure failure;
  final calls = <String>[];

  @override
  final progress = ValueNotifier(
    const TodoMigrationProgress(TodoMigrationStage.checking, ''),
  );

  @override
  Future<TodoMigrationResult> migrateIfNeeded() {
    calls.add('check');
    if (calls.contains('new')) return Completer<TodoMigrationResult>().future;
    return Future.error(
      TodoMigrationException(
        stage: TodoMigrationStage.checking,
        failure: failure,
        message: failure == TodoMigrationFailure.damaged
            ? '시간표, 잊모기, 설정은 그대로 있어요. 앱을 지우지 마세요.'
            : '다른 작업이 일정을 쓰고 있어요. 잠시 뒤 다시 시도해 주세요.',
      ),
    );
  }

  @override
  Future<void> startNewDatabase() async => calls.add('new');
}
