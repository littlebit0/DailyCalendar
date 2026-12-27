import 'dart:io';

import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/migration/todo_database_migration_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/settings/application/device_cleanup.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

/// #1332
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late File databaseFile;
  late Directory copies;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('daily-copies-');
    databaseFile = File('${directory.path}/daily.sqlite');
    copies = databaseCopiesDirectory(databaseFile);
    final database = AppDatabase.forTesting(NativeDatabase(databaseFile));
    await database.customSelect('SELECT 1 FROM event_records').get();
    await database.close();
  });

  tearDown(() => directory.delete(recursive: true));

  void makeOld() {
    final raw = sqlite3.open(databaseFile.path);
    raw.execute(
      'PRAGMA user_version = ${AppDatabase.currentSchemaVersion - 1}',
    );
    raw.close();
  }

  Future<TodoMigrationResult> run({void Function()? beforeCommit}) async {
    final service = TodoDatabaseMigrationService(
      databaseFile: () async => databaseFile,
      hasLinkedGoogleAccount: () => false,
      loadRemoteEvents: () async => [],
      backupMigratedEvents: () async {},
      beforeCommit: beforeCommit,
    );
    try {
      return await service.migrateIfNeeded();
    } finally {
      service.dispose();
    }
  }

  List<String> names() => copies.existsSync()
      ? (copies.listSync().map((file) => file.uri.pathSegments.last).toList()
          ..sort())
      : [];

  /// A copy as an earlier version of the app left it.
  Future<String> oldCopy(Duration age) async {
    await copies.create(recursive: true);
    final stamp = DateTime.now().toUtc().subtract(age).toIso8601String();
    final name = 'daily-before-todo-${stamp.replaceAll(':', '-')}.sqlite';
    await File('${copies.path}/$name').writeAsString('copy');
    return name;
  }

  test('every update keeps only its own copy', () async {
    await oldCopy(const Duration(days: 3));
    for (var i = 0; i < 3; i++) {
      makeOld();
      final result = await run();
      expect(result.migrated, isTrue);
      expect(names(), [File(result.snapshotPath!).uri.pathSegments.last]);
    }
  });

  test('retries of a failing update keep the newest copy and the '
      'original', () async {
    makeOld();
    for (var i = 0; i < 3; i++) {
      await expectLater(
        run(beforeCommit: () => throw StateError('cut off')),
        throwsA(isA<TodoMigrationException>()),
      );
      expect(names(), hasLength(1));
    }
    final copy = sqlite3.open('${copies.path}/${names().single}');
    addTearDown(copy.close);
    final original = sqlite3.open(databaseFile.path);
    addTearDown(original.close);
    for (final database in [copy, original]) {
      expect(
        database.select('PRAGMA user_version').single.values.single,
        AppDatabase.currentSchemaVersion - 1,
      );
    }
  });

  test('a start without an update clears copies that piled up earlier and '
      'leaves other files', () async {
    await oldCopy(const Duration(days: 20));
    final newest = await oldCopy(const Duration(days: 2));
    await oldCopy(const Duration(days: 90));
    await File('${copies.path}/other.sqlite').writeAsString('other');
    expect((await run()).migrated, isFalse);
    expect(names(), [newest, 'other.sqlite']);
  });

  test('the last copy goes after 30 days', () async {
    await oldCopy(const Duration(days: 31));
    await run();
    expect(names(), isEmpty);
  });

  test('a copy that cannot be deleted does not stop the start', () async {
    final stuck = await oldCopy(const Duration(days: 40));
    await File('${copies.path}/$stuck').delete();
    await File('${copies.path}/$stuck/x').create(recursive: true);
    await oldCopy(const Duration(days: 50));
    expect((await run()).migrated, isFalse);
  });

  test('the cleanup after a logout, a reset or a withdrawal deletes every '
      'copy, and a failure keeps the mark for the next start', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final lms = _Lms();
    await oldCopy(const Duration(days: 1));

    expect(
      await clearDeviceSecretsAndLogs(
        settings,
        lms,
        () async => throw const FileSystemException('denied'),
      ),
      isFalse,
    );
    expect(settings.deviceSecretCleanupPending, isTrue);

    expect(
      await clearDeviceSecretsAndLogs(settings, lms, () async => databaseFile),
      isTrue,
    );
    expect(settings.deviceSecretCleanupPending, isFalse);
    expect(copies.existsSync(), isFalse);
    expect(databaseFile.existsSync(), isTrue);
  });
}

class _Lms extends Fake implements LmsController {
  @override
  Future<void> forgetLocalSecrets() async {}
}
