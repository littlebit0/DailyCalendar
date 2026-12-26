import 'dart:io';

import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/migration/todo_database_migration_service.dart';
import 'package:daily/core/sync/sync_version.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/domain/event_deletion.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('only schemas before 8 need the old cloud migration', () {
    expect(requiresLegacyCloudMigrationFrom(7), isTrue);
    // Independent of the current schema version: raising it changes nothing.
    for (
      var version = 8;
      version <= AppDatabase.currentSchemaVersion + 3;
      version++
    ) {
      expect(requiresLegacyCloudMigrationFrom(version), isFalse);
    }
  });

  late Directory directory;
  late File databaseFile;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('daily-todo-migration-');
    databaseFile = File('${directory.path}/daily.sqlite');
  });

  tearDown(() async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  TodoDatabaseMigrationService migration({void Function()? beforeCommit}) =>
      TodoDatabaseMigrationService(
        databaseFile: () async => databaseFile,
        hasLinkedGoogleAccount: () => false,
        loadRemoteEvents: () async => [],
        backupMigratedEvents: () async {},
        beforeCommit: beforeCommit,
      );

  test(
    'recovers missing primary from validated interrupted legacy replacement',
    () async {
      await _createSchemaSixDatabase(databaseFile, [_event(id: 'kept')]);
      await databaseFile.rename('${databaseFile.path}.before-todo-replace');
      await File(
        '${databaseFile.path}.todo-migration',
      ).writeAsString('unfinished');
      final service = migration();
      addTearDown(service.dispose);
      expect((await service.migrateIfNeeded()).migrated, isTrue);
      final db = sqlite3.open(databaseFile.path);
      addTearDown(db.close);
      expect(db.select('SELECT id FROM event_records').single['id'], 'kept');
      expect(
        await File('${databaseFile.path}.before-todo-replace').exists(),
        isFalse,
      );
    },
  );

  test(
    'ambiguous legacy candidates are preserved and startup fails closed',
    () async {
      await _createSchemaSixDatabase(databaseFile, [_event(id: 'kept')]);
      final previous = await databaseFile.copy(
        '${databaseFile.path}.before-todo-replace',
      );
      final bytes = await databaseFile.readAsBytes();
      final service = migration();
      addTearDown(service.dispose);
      await expectLater(
        service.migrateIfNeeded(),
        throwsA(isA<TodoMigrationException>()),
      );
      expect(await databaseFile.readAsBytes(), bytes);
      expect(await previous.readAsBytes(), bytes);
    },
  );

  for (final suffix in ['.todo-migration', '.before-todo-replace']) {
    test(
      'orphan or corrupt $suffix cannot silently create an empty primary',
      () async {
        final candidate = File('${databaseFile.path}$suffix');
        await candidate.writeAsString('interrupted bytes');
        final service = migration();
        addTearDown(service.dispose);
        await expectLater(
          service.migrateIfNeeded(),
          throwsA(isA<TodoMigrationException>()),
        );
        expect(await databaseFile.exists(), isFalse);
        expect(await candidate.readAsString(), 'interrupted bytes');
      },
    );
  }

  for (final journal in ['delete', 'wal']) {
    test(
      'publication rollback preserves original rows/schema ($journal)',
      () async {
        await _createSchemaSixDatabase(databaseFile, [_event(id: 'kept')]);
        final observer = sqlite3.open(databaseFile.path);
        addTearDown(observer.close);
        observer.execute('PRAGMA journal_mode = $journal');
        final service = migration(
          beforeCommit: () => throw StateError('injected interruption'),
        );
        addTearDown(service.dispose);
        await expectLater(
          service.migrateIfNeeded(),
          throwsA(isA<TodoMigrationException>()),
        );
        expect(_userVersion(observer), 6);
        expect(_hasColumn(observer, 'completed'), isFalse);
        expect(
          observer.select('SELECT id FROM event_records').single['id'],
          'kept',
        );
        final retry = migration();
        addTearDown(retry.dispose);
        expect((await retry.migrateIfNeeded()).migrated, isTrue);
      },
    );

    test(
      'existing writer is blocked during migration and keeps same database ($journal)',
      () async {
        await _createSchemaSixDatabase(databaseFile, [_event(id: 'kept')]);
        final writer = sqlite3.open(databaseFile.path);
        addTearDown(writer.close);
        writer.execute('PRAGMA journal_mode = $journal');
        writer.execute('PRAGMA busy_timeout = 0');
        var attempts = 0;
        final service = migration(
          beforeCommit: () {
            attempts++;
            expect(
              () => writer.execute("UPDATE event_records SET title='lost'"),
              throwsA(isA<SqliteException>()),
            );
          },
        );
        addTearDown(service.dispose);
        await service.migrateIfNeeded();
        expect(attempts, 1);
        writer.execute("UPDATE event_records SET title='after', completed=1");
        final reader = sqlite3.open(databaseFile.path);
        addTearDown(reader.close);
        expect(
          reader
              .select('SELECT title, completed FROM event_records')
              .single
              .values,
          ['after', 1],
        );
        expect(
          await File('${databaseFile.path}.before-todo-replace').exists(),
          isFalse,
        );
      },
    );
  }

  test('a database newer than the app is left untouched', () async {
    final database = AppDatabase.forTesting(NativeDatabase(databaseFile));
    await DriftEventRepository(database).save(_event(id: 'future'));
    await database.close();
    final newer = AppDatabase.currentSchemaVersion + 1;
    final raw = sqlite3.open(databaseFile.path);
    raw.execute('PRAGMA user_version = $newer');
    final rows = _storedRows(raw, 'event_records');
    raw.close();
    var cloudCalls = 0;
    final service = TodoDatabaseMigrationService(
      databaseFile: () async => databaseFile,
      hasLinkedGoogleAccount: () => true,
      loadRemoteEvents: () async {
        cloudCalls++;
        return null;
      },
      backupMigratedEvents: () async => cloudCalls++,
    );
    addTearDown(service.dispose);

    final result = await service.migrateIfNeeded();

    expect(result.migrated, isFalse);
    expect(result.backupPending, isFalse);
    expect(cloudCalls, 0);
    final reader = sqlite3.open(databaseFile.path);
    addTearDown(reader.close);
    expect(_userVersion(reader), newer);
    expect(_storedRows(reader, 'event_records'), rows);
  });

  test('write completed during cloud wait participates in merge', () async {
    final local = _event(id: 'kept');
    await _createSchemaSixDatabase(databaseFile, [local]);
    final service = TodoDatabaseMigrationService(
      databaseFile: () async => databaseFile,
      hasLinkedGoogleAccount: () => true,
      loadRemoteEvents: () async {
        final writer = sqlite3.open(databaseFile.path);
        writer.execute(
          "UPDATE event_records SET title='new local', updated_at=?",
          [
            local.updatedAt
                    .add(const Duration(days: 3))
                    .millisecondsSinceEpoch ~/
                1000,
          ],
        );
        writer.close();
        return [
          local.copyWith(
            title: 'older remote',
            updatedAt: local.updatedAt.add(const Duration(days: 1)),
          ),
        ];
      },
      backupMigratedEvents: () async {},
    );
    addTearDown(service.dispose);
    await service.migrateIfNeeded();
    final reader = sqlite3.open(databaseFile.path);
    addTearDown(reader.close);
    expect(
      reader.select('SELECT title FROM event_records').single['title'],
      'new local',
    );
  });

  for (final oldVersion in [8, 9, 10, 11, 14]) {
    for (final hasLmsColumns in [false, true]) {
      test('schema $oldVersion adds nullable columns locally without cloud work '
          '(existing metadata: $hasLmsColumns)', () async {
        final timestamp = DateTime.utc(2026, 9, 26, 0, 0, 0, 123, 456);
        final synced = _event(id: 'synced').copyWith(
          memo: '개인 메모',
          location: '강의실',
          url: 'https://example.com/personal',
          weather: '맑음',
          createdAt: timestamp.subtract(const Duration(days: 1)),
          updatedAt: timestamp,
          completed: true,
          reminderMinutesBeforeList: [10, 30],
          alarmEnabled: true,
          showDday: true,
          deviceId: 'existing-device',
        );
        final events = [
          synced,
          synced.copyWith(id: 'pending', syncStatus: 'pending'),
          synced.copyWith(
            id: 'soft-deleted',
            syncStatus: 'pending',
            deletedAt: timestamp.add(const Duration(microseconds: 7)),
          ),
          if (hasLmsColumns)
            synced.copyWith(
              id: 'lms:known-source',
              lms: LmsEventMetadata(
                schoolId: 'smu',
                ownerId: 'owner@example.com',
                lmsUserId: 'student-1',
                courseId: 'course-1',
                courseTitle: '수업',
                activityType: 'assignment',
                activityId: 'activity-1',
                sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=1',
                dueAt: timestamp,
                submissionStatus: '제출 완료',
              ),
            ),
        ];
        final database = AppDatabase.forTesting(NativeDatabase(databaseFile));
        final repository = DriftEventRepository(database);
        for (final event in events) {
          await repository.save(event);
        }
        await database.close();

        final before = sqlite3.open(databaseFile.path);
        late final List<Map<String, Object?>> eventRows;
        late final List<Map<String, Object?>> deletionRows;
        try {
          before.execute(
            'INSERT INTO sync_event_deletions '
            '(id, deleted_at, pending, lms_owner_id) VALUES (?, ?, ?, ?)',
            [
              hasLmsColumns ? 'lms:compact-pending' : 'compact-pending',
              timestamp.toIso8601String(),
              1,
              hasLmsColumns ? 'owner@example.com' : null,
            ],
          );
          before.execute(
            'INSERT INTO sync_event_deletions '
            '(id, deleted_at, pending) VALUES (?, ?, 0)',
            ['compact-synced', timestamp.toIso8601String()],
          );
          if (!hasLmsColumns) {
            before.execute(
              'ALTER TABLE event_records DROP COLUMN lms_metadata',
            );
            before.execute(
              'ALTER TABLE sync_event_deletions DROP COLUMN lms_owner_id',
            );
          }
          before.execute('PRAGMA user_version = $oldVersion');
          eventRows = _storedRows(before, 'event_records');
          deletionRows = _storedRows(before, 'sync_event_deletions');
        } finally {
          before.close();
        }

        var restoreCalls = 0;
        var deletionCalls = 0;
        var backupCalls = 0;
        final stages = <TodoMigrationStage>[];
        final service = TodoDatabaseMigrationService(
          databaseFile: () async => databaseFile,
          hasLinkedGoogleAccount: () => true,
          loadRemoteEvents: () async {
            restoreCalls++;
            return null;
          },
          remoteDeletionRecords: () {
            deletionCalls++;
            return const [];
          },
          backupMigratedEvents: () async {
            backupCalls++;
            throw StateError('Cloud unavailable during additive migration');
          },
        );
        addTearDown(service.dispose);
        service.progress.addListener(
          () => stages.add(service.progress.value.stage),
        );

        final result = await service.migrateIfNeeded();

        expect(result.migrated, isTrue);
        expect(result.backupPending, isFalse);
        expect(restoreCalls, 0);
        expect(deletionCalls, 0);
        expect(backupCalls, 0);
        expect(stages, contains(TodoMigrationStage.snapshotting));
        expect(stages, contains(TodoMigrationStage.validating));
        expect(stages, isNot(contains(TodoMigrationStage.restoring)));
        expect(stages, isNot(contains(TodoMigrationStage.backingUp)));

        final snapshot = sqlite3.open(result.snapshotPath!);
        addTearDown(snapshot.close);
        expect(_userVersion(snapshot), oldVersion);
        expect(_storedRows(snapshot, 'event_records'), eventRows);
        expect(_storedRows(snapshot, 'sync_event_deletions'), deletionRows);

        final migrated = sqlite3.open(databaseFile.path);
        addTearDown(migrated.close);
        expect(_userVersion(migrated), AppDatabase.currentSchemaVersion);
        expect(_hasColumn(migrated, 'lms_metadata'), isTrue);
        expect(
          migrated
              .select('PRAGMA table_info(sync_event_deletions)')
              .any((row) => row['name'] == 'lms_owner_id'),
          isTrue,
        );
        expect(
          _storedRows(
            migrated,
            'event_records',
            omit: hasLmsColumns ? const [] : ['lms_metadata'],
          ),
          eventRows,
        );
        expect(
          _storedRows(
            migrated,
            'sync_event_deletions',
            omit: hasLmsColumns ? const [] : ['lms_owner_id'],
          ),
          deletionRows,
        );
        expect(
          migrated.select(
            'SELECT sync_status FROM event_records WHERE id = ?',
            ['synced'],
          ).single['sync_status'],
          'synced',
        );
        if (!hasLmsColumns) {
          expect(
            migrated.select(
              'SELECT id FROM event_records WHERE lms_metadata IS NOT NULL',
            ),
            isEmpty,
          );
          expect(
            migrated.select(
              'SELECT id FROM sync_event_deletions WHERE lms_owner_id IS NOT NULL',
            ),
            isEmpty,
          );
        }
        expect((await service.migrateIfNeeded()).migrated, isFalse);
        expect(restoreCalls + deletionCalls + backupCalls, 0);
      });
    }
  }

  for (final legacyValue in [false, true]) {
    test('schema 12 seeds each event with the removed overnight setting '
        '($legacyValue) without uploads', () async {
      final database = AppDatabase.forTesting(NativeDatabase(databaseFile));
      final repository = DriftEventRepository(database);
      await repository.save(_event(id: 'night'));
      await repository.save(_event(id: 'pending', syncStatus: 'pending'));
      await database.close();
      final before = sqlite3.open(databaseFile.path);
      try {
        before.execute(
          'ALTER TABLE event_records DROP COLUMN show_overnight_on_following_days',
        );
        before.execute('PRAGMA user_version = 12');
      } finally {
        before.close();
      }

      final service = TodoDatabaseMigrationService(
        databaseFile: () async => databaseFile,
        hasLinkedGoogleAccount: () => true,
        loadRemoteEvents: () async =>
            throw StateError('additive migration must not restore'),
        backupMigratedEvents: () async {},
        legacyShowOvernightOnFollowingDays: () => legacyValue,
      );
      addTearDown(service.dispose);
      expect((await service.migrateIfNeeded()).migrated, isTrue);

      final migrated = sqlite3.open(databaseFile.path);
      addTearDown(migrated.close);
      expect(_userVersion(migrated), AppDatabase.currentSchemaVersion);
      final rows = migrated.select(
        'SELECT id, sync_status, show_overnight_on_following_days AS shown '
        'FROM event_records ORDER BY id',
      );
      expect(
        rows.map((row) => row['shown']),
        everyElement(legacyValue ? 1 : 0),
      );
      expect(rows.map((row) => row['sync_status']), ['synced', 'pending']);
      expect((await service.migrateIfNeeded()).migrated, isFalse);

      final reopened = AppDatabase.forTesting(NativeDatabase(databaseFile));
      addTearDown(reopened.close);
      final events = await DriftEventRepository(reopened).allEventsForSync();
      expect(
        events.map((event) => event.showOvernightOnFollowingDays),
        everyElement(legacyValue),
      );
    });
  }

  test(
    'schema 13 gains the Drive file cache locally and retries after interruption (#786)',
    () async {
      final database = AppDatabase.forTesting(NativeDatabase(databaseFile));
      await DriftEventRepository(database).save(_event(id: 'synced'));
      await database.close();
      final before = sqlite3.open(databaseFile.path);
      try {
        before.execute('DROP TABLE sync_remote_event_files');
        before.execute('PRAGMA user_version = 13');
      } finally {
        before.close();
      }
      var cloudCalls = 0;
      TodoDatabaseMigrationService linked({void Function()? beforeCommit}) =>
          TodoDatabaseMigrationService(
            databaseFile: () async => databaseFile,
            hasLinkedGoogleAccount: () => true,
            loadRemoteEvents: () async {
              cloudCalls++;
              return null;
            },
            remoteDeletionRecords: () {
              cloudCalls++;
              return const [];
            },
            backupMigratedEvents: () async => cloudCalls++,
            beforeCommit: beforeCommit,
          );

      final interrupted = linked(
        beforeCommit: () => throw StateError('injected interruption'),
      );
      addTearDown(interrupted.dispose);
      await expectLater(
        interrupted.migrateIfNeeded(),
        throwsA(isA<TodoMigrationException>()),
      );
      final observer = sqlite3.open(databaseFile.path);
      try {
        expect(_userVersion(observer), 13);
        expect(
          observer.select(
            "SELECT 1 FROM sqlite_master WHERE name = 'sync_remote_event_files'",
          ),
          isEmpty,
        );
      } finally {
        observer.close();
      }

      final retry = linked();
      addTearDown(retry.dispose);
      expect((await retry.migrateIfNeeded()).migrated, isTrue);
      expect(cloudCalls, 0);
      final migrated = sqlite3.open(databaseFile.path);
      try {
        expect(_userVersion(migrated), AppDatabase.currentSchemaVersion);
        expect(
          migrated.select(
            'SELECT sync_status FROM event_records WHERE id = ?',
            ['synced'],
          ).single['sync_status'],
          'synced',
        );
      } finally {
        migrated.close();
      }
      expect((await retry.migrateIfNeeded()).migrated, isFalse);

      final reopened = AppDatabase.forTesting(NativeDatabase(databaseFile));
      addTearDown(reopened.close);
      final repository = DriftEventRepository(reopened);
      await repository.cacheRemoteEventFile('file', 'md5-a', '{"a":1}');
      expect(
        await repository.cachedRemoteEventFile('file', 'md5-a'),
        '{"a":1}',
      );
      expect(await repository.cachedRemoteEventFile('file', 'md5-b'), isNull);
      await repository.clearAll();
      expect(await repository.cachedRemoteEventFile('file', 'md5-a'), isNull);
    },
  );

  for (final byMigrationService in [true, false]) {
    test('schema 15 gains the series bases and keeps every event as it is, '
        '${byMigrationService ? 'migration service' : 'Drift upgrade'} '
        '(#1578)', () async {
      final database = AppDatabase.forTesting(NativeDatabase(databaseFile));
      final before = _event(id: 'kept').copyWith(
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      );
      await DriftEventRepository(database).save(before);
      await database.close();
      final raw = sqlite3.open(databaseFile.path);
      try {
        raw.execute('DROP TABLE sync_series_bases');
        raw.execute('DROP TABLE sync_contested_splits');
        raw.execute('PRAGMA user_version = 15');
      } finally {
        raw.close();
      }
      if (byMigrationService) {
        var cloudCalls = 0;
        final service = TodoDatabaseMigrationService(
          databaseFile: () async => databaseFile,
          hasLinkedGoogleAccount: () => true,
          loadRemoteEvents: () async {
            cloudCalls++;
            return null;
          },
          backupMigratedEvents: () async => cloudCalls++,
        );
        addTearDown(service.dispose);
        expect((await service.migrateIfNeeded()).migrated, isTrue);
        expect(cloudCalls, 0);
        final migrated = sqlite3.open(databaseFile.path);
        try {
          expect(_userVersion(migrated), AppDatabase.currentSchemaVersion);
        } finally {
          migrated.close();
        }
      }
      final upgraded = AppDatabase.forTesting(NativeDatabase(databaseFile));
      addTearDown(upgraded.close);
      final repository = DriftEventRepository(upgraded);
      final kept = (await repository.findById('kept'))!;
      expect(eventVersionValues(kept), eventVersionValues(before));
      expect(kept.syncStatus, 'synced');
      await repository.addMissingSeriesBases('a@example.com');
      expect(
        await repository.seriesBases(['kept'], 'a@example.com'),
        hasLength(1),
      );
      expect(
        await repository.contestedSplits(['kept'], 'a@example.com'),
        isEmpty,
      );
    });
  }

  test('Drift upgrade from schema 13 creates the Drive file cache', () async {
    final database = AppDatabase.forTesting(NativeDatabase(databaseFile));
    await DriftEventRepository(database).save(_event(id: 'kept'));
    await database.close();
    final raw = sqlite3.open(databaseFile.path);
    try {
      raw.execute('DROP TABLE sync_remote_event_files');
      raw.execute('PRAGMA user_version = 13');
    } finally {
      raw.close();
    }
    final upgraded = AppDatabase.forTesting(NativeDatabase(databaseFile));
    addTearDown(upgraded.close);
    final repository = DriftEventRepository(upgraded);
    expect((await repository.findById('kept'))?.syncStatus, 'synced');
    await repository.cacheRemoteEventFile('file', 'md5', '{}');
    expect(await repository.cachedRemoteEventFile('file', 'md5'), '{}');
  });

  test(
    'migrates existing events to incomplete Todo items with a snapshot',
    () async {
      await _createSchemaSixDatabase(databaseFile, [_event(id: 'local')]);
      var backupCalls = 0;
      final service = TodoDatabaseMigrationService(
        databaseFile: () async => databaseFile,
        hasLinkedGoogleAccount: () => false,
        loadRemoteEvents: () async => null,
        backupMigratedEvents: () async => backupCalls += 1,
      );
      addTearDown(service.dispose);

      final result = await service.migrateIfNeeded();

      expect(result.migrated, isTrue);
      expect(result.backupPending, isFalse);
      expect(result.snapshotPath, isNotNull);
      expect(await File(result.snapshotPath!).exists(), isTrue);
      expect(backupCalls, 0);
      final raw = sqlite3.open(databaseFile.path);
      addTearDown(raw.close);
      expect(_userVersion(raw), AppDatabase.currentSchemaVersion);
      expect(_hasColumn(raw, 'completed'), isTrue);
      final row = raw.select(
        'SELECT completed, sync_status FROM event_records WHERE id = ?',
        ['local'],
      ).single;
      expect(row['completed'], 0);
      expect(row['sync_status'], 'pending');
    },
  );

  test(
    'merges a newer remote event before migration and backs it up',
    () async {
      final local = _event(id: 'shared', syncStatus: 'synced');
      await _createSchemaSixDatabase(databaseFile, [local]);
      var backupCalls = 0;
      final remote = local.copyWith(
        title: '원격 최신 일정',
        updatedAt: local.updatedAt.add(const Duration(hours: 1)),
        completed: true,
        syncStatus: 'synced',
      );
      final service = TodoDatabaseMigrationService(
        databaseFile: () async => databaseFile,
        hasLinkedGoogleAccount: () => true,
        loadRemoteEvents: () async => [remote],
        backupMigratedEvents: () async => backupCalls += 1,
      );
      addTearDown(service.dispose);

      final result = await service.migrateIfNeeded();

      expect(result.backupPending, isFalse);
      expect(backupCalls, 1);
      final raw = sqlite3.open(databaseFile.path);
      addTearDown(raw.close);
      final row = raw.select(
        'SELECT title, completed, sync_status FROM event_records WHERE id = ?',
        ['shared'],
      ).single;
      expect(row['title'], '원격 최신 일정');
      expect(row['completed'], 1);
      expect(row['sync_status'], 'pending');
    },
  );

  test(
    'migration carries compact remote deletions without resurrecting rows',
    () async {
      final local = _event(id: 'deleted-remotely', syncStatus: 'pending');
      await _createSchemaSixDatabase(databaseFile, [local]);
      final deletion = EventDeletion(
        id: local.id,
        deletedAt: local.updatedAt.add(const Duration(days: 1)),
        pending: false,
      );
      final service = TodoDatabaseMigrationService(
        databaseFile: () async => databaseFile,
        hasLinkedGoogleAccount: () => true,
        loadRemoteEvents: () async => [],
        remoteDeletionRecords: () => [deletion],
        backupMigratedEvents: () async {},
      );
      addTearDown(service.dispose);
      final result = await service.migrateIfNeeded();
      expect(result.migrated, isTrue);
      final raw = sqlite3.open(databaseFile.path);
      addTearDown(raw.close);
      expect(raw.select('SELECT * FROM event_records'), isEmpty);
      expect(
        raw.select('SELECT id FROM sync_event_deletions').single['id'],
        local.id,
      );
      final snapshot = sqlite3.open(result.snapshotPath!);
      addTearDown(snapshot.close);
      expect(
        snapshot.select('SELECT id FROM event_records').single['id'],
        local.id,
      );
    },
  );

  test('migration keeps a local edit made after the remote deletion', () async {
    final local = _event(id: 'edited-later', syncStatus: 'synced');
    await _createSchemaSixDatabase(databaseFile, [local]);
    final service = TodoDatabaseMigrationService(
      databaseFile: () async => databaseFile,
      hasLinkedGoogleAccount: () => true,
      loadRemoteEvents: () async => [],
      remoteDeletionRecords: () => [
        EventDeletion(
          id: local.id,
          deletedAt: local.updatedAt.subtract(const Duration(days: 1)),
          pending: false,
        ),
      ],
      backupMigratedEvents: () async {},
    );
    addTearDown(service.dispose);
    expect((await service.migrateIfNeeded()).migrated, isTrue);
    final raw = sqlite3.open(databaseFile.path);
    addTearDown(raw.close);
    final row = raw.select('SELECT id, sync_status FROM event_records').single;
    expect(row['id'], local.id);
    expect(row['sync_status'], 'pending');
  });

  test(
    'migration uses the normal deterministic rule for equal timestamps',
    () async {
      final local = _event(id: 'tie').copyWith(title: 'A');
      final remote = local.copyWith(title: 'Z');
      expect(compareEventVersions(remote, local), greaterThan(0));
      await _createSchemaSixDatabase(databaseFile, [local]);
      final service = TodoDatabaseMigrationService(
        databaseFile: () async => databaseFile,
        hasLinkedGoogleAccount: () => true,
        loadRemoteEvents: () async => [remote],
        backupMigratedEvents: () async {},
      );
      addTearDown(service.dispose);
      await service.migrateIfNeeded();
      final raw = sqlite3.open(databaseFile.path);
      addTearDown(raw.close);
      expect(
        raw.select('SELECT title FROM event_records').single['title'],
        'Z',
      );
    },
  );

  test(
    'legacy remote merge keeps detailed recurrence and anchor day on insert and update',
    () async {
      final local = _event(id: 'shared');
      await _createSchemaSixDatabase(databaseFile, [
        local,
      ], dropRecurrenceColumns: true);
      final start = DateTime(2026, 1, 15, 9);
      final base = _event(id: 'remote-new').copyWith(
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        updatedAt: local.updatedAt.add(const Duration(hours: 1)),
      );
      final inserted = base.copyWith(
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.monthly,
          count: 4,
          anchorDay: 15,
          byMonthDay: const [15, 28],
          excludedDates: [DateTime(2026, 1, 28)],
        ),
      );
      final updated = base.copyWith(
        id: 'shared',
        title: '원격 반복',
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.yearly,
          until: DateTime(2029, 12, 31),
          anchorDay: 31,
          byDay: const ['TU', '-1FR'],
          byMonth: const [3, 9],
          bySetPos: const [-1],
          rawRule: 'FREQ=YEARLY;BYMONTH=3,9;BYDAY=TU,-1FR;BYSETPOS=-1',
          excludedDates: [DateTime(2027, 3, 26)],
        ),
      );
      final remote = [inserted, updated];
      final service = TodoDatabaseMigrationService(
        databaseFile: () async => databaseFile,
        hasLinkedGoogleAccount: () => true,
        loadRemoteEvents: () async => remote,
        backupMigratedEvents: () async {},
      );
      addTearDown(service.dispose);
      expect((await service.migrateIfNeeded()).migrated, isTrue);

      final normalFile = File('${directory.path}/normal.sqlite');
      final normalDatabase = AppDatabase.forTesting(NativeDatabase(normalFile));
      addTearDown(normalDatabase.close);
      final normal = DriftEventRepository(normalDatabase);
      for (final event in remote) {
        await normal.save(event);
      }
      final migratedDatabase = AppDatabase.forTesting(
        NativeDatabase(databaseFile),
      );
      addTearDown(migratedDatabase.close);
      final migrated = DriftEventRepository(migratedDatabase);

      for (final event in remote) {
        final stored = (await migrated.findById(event.id))!.recurrence;
        final expected = (await normal.findById(event.id))!.recurrence;
        expect(stored.anchorDay, event.recurrence.anchorDay);
        expect(stored.detailsJson, event.recurrence.detailsJson);
        expect(stored.byDay, event.recurrence.byDay);
        expect(stored.byMonthDay, event.recurrence.byMonthDay);
        expect(stored.byMonth, event.recurrence.byMonth);
        expect(stored.bySetPos, event.recurrence.bySetPos);
        expect(stored.rawRule, event.recurrence.rawRule);
        expect(stored.excludedDates, event.recurrence.excludedDates);
        expect(stored.count, expected.count);
        expect(stored.until, expected.until);
        expect(stored.anchorDay, expected.anchorDay);
        expect(stored.detailsJson, expected.detailsJson);
      }
      List<String> occurrences(List<CalendarEvent> events) =>
          [for (final event in events) '${event.id}@${event.startAt}']..sort();
      final rangeStart = DateTime(2026);
      final rangeEnd = DateTime(2030);
      final migratedOccurrences = occurrences(
        await migrated.eventsInRange(rangeStart, rangeEnd),
      );
      expect(
        migratedOccurrences,
        occurrences(await normal.eventsInRange(rangeStart, rangeEnd)),
      );
      expect(
        migratedOccurrences.where((id) => id.startsWith('remote-new@')),
        hasLength(3),
      );
    },
  );

  test('newer remote changes replace older pending local changes', () async {
    final local = _event(id: 'pending-local', syncStatus: 'pending');
    await _createSchemaSixDatabase(databaseFile, [local]);
    final remote = local.copyWith(
      title: '원격 일정',
      updatedAt: local.updatedAt.add(const Duration(days: 1)),
      completed: true,
      syncStatus: 'synced',
    );
    final service = TodoDatabaseMigrationService(
      databaseFile: () async => databaseFile,
      hasLinkedGoogleAccount: () => true,
      loadRemoteEvents: () async => [remote],
      backupMigratedEvents: () async {},
    );
    addTearDown(service.dispose);

    await service.migrateIfNeeded();

    final raw = sqlite3.open(databaseFile.path);
    addTearDown(raw.close);
    final row = raw.select(
      'SELECT title, completed FROM event_records WHERE id = ?',
      ['pending-local'],
    ).single;
    expect(row['title'], remote.title);
    expect(row['completed'], 1);
  });

  test(
    'blocks startup and preserves the original when remote restore fails',
    () async {
      await _createSchemaSixDatabase(databaseFile, [_event(id: 'preserved')]);
      final service = TodoDatabaseMigrationService(
        databaseFile: () async => databaseFile,
        hasLinkedGoogleAccount: () => true,
        loadRemoteEvents: () async => null,
        backupMigratedEvents: () async {},
      );
      addTearDown(service.dispose);

      await expectLater(
        service.migrateIfNeeded(),
        throwsA(
          isA<TodoMigrationException>().having(
            (error) => error.stage,
            'stage',
            TodoMigrationStage.restoring,
          ),
        ),
      );

      final raw = sqlite3.open(databaseFile.path);
      addTearDown(raw.close);
      expect(_userVersion(raw), 6);
      expect(_hasColumn(raw, 'completed'), isFalse);
      expect(
        raw.select('SELECT title FROM event_records WHERE id = ?', [
          'preserved',
        ]).single['title'],
        '기존 일정',
      );
    },
  );

  test(
    'keeps migrated rows pending when immediate cloud backup fails',
    () async {
      await _createSchemaSixDatabase(databaseFile, [
        _event(id: 'backup-retry', syncStatus: 'synced'),
      ]);
      final service = TodoDatabaseMigrationService(
        databaseFile: () async => databaseFile,
        hasLinkedGoogleAccount: () => true,
        loadRemoteEvents: () async => const [],
        backupMigratedEvents: () async => throw StateError('offline'),
      );
      addTearDown(service.dispose);

      final result = await service.migrateIfNeeded();

      expect(result.migrated, isTrue);
      expect(result.backupPending, isTrue);
      final raw = sqlite3.open(databaseFile.path);
      addTearDown(raw.close);
      expect(
        raw.select('SELECT sync_status FROM event_records WHERE id = ?', [
          'backup-retry',
        ]).single['sync_status'],
        'pending',
      );
    },
  );
}

Future<void> _createSchemaSixDatabase(
  File file,
  List<CalendarEvent> events, {
  bool dropRecurrenceColumns = false,
}) async {
  final database = AppDatabase.forTesting(NativeDatabase(file));
  final repository = DriftEventRepository(database);
  for (final event in events) {
    await repository.save(event);
  }
  await database.close();

  final raw = sqlite3.open(file.path);
  try {
    raw.execute('ALTER TABLE event_records DROP COLUMN completed');
    if (dropRecurrenceColumns) {
      // Schema 6 predates the anchor-day and detail columns.
      raw.execute(
        'ALTER TABLE event_records DROP COLUMN recurrence_anchor_day',
      );
      raw.execute('ALTER TABLE event_records DROP COLUMN recurrence_details');
    }
    raw.execute('PRAGMA user_version = 6');
  } finally {
    raw.close();
  }
}

CalendarEvent _event({required String id, String syncStatus = 'synced'}) {
  final now = DateTime(2026, 8, 21, 9);
  return CalendarEvent(
    id: id,
    title: '기존 일정',
    startAt: now,
    endAt: now.add(const Duration(hours: 1)),
    allDay: false,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: now,
    updatedAt: now,
    syncStatus: syncStatus,
  );
}

int _userVersion(Database database) {
  return database.select('PRAGMA user_version').single.values.single as int;
}

bool _hasColumn(Database database, String column) {
  return database
      .select('PRAGMA table_info(event_records)')
      .any((row) => row['name'] == column);
}

List<Map<String, Object?>> _storedRows(
  Database database,
  String table, {
  List<String> omit = const [],
}) => [
  for (final row in database.select('SELECT * FROM $table ORDER BY id'))
    Map<String, Object?>.from(row)..removeWhere((key, _) => omit.contains(key)),
];
