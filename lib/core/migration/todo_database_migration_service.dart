import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../features/events/data/app_database.dart';
import '../../features/events/data/event_mapper.dart';
import '../../features/events/domain/alarm_triggers.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_deletion.dart';
import '../../features/events/domain/recurrence_rule.dart';
import '../sync/sync_version.dart';

enum TodoMigrationStage {
  checking,
  restoring,
  snapshotting,
  migrating,
  validating,
  backingUp,
  complete,
  failed,
}

class TodoMigrationProgress {
  const TodoMigrationProgress(this.stage, this.message);

  final TodoMigrationStage stage;
  final String message;
}

class TodoMigrationResult {
  const TodoMigrationResult({
    required this.migrated,
    required this.backupPending,
    this.snapshotPath,
  });

  final bool migrated;
  final bool backupPending;
  final String? snapshotPath;
}

enum TodoMigrationFailure {
  /// SQLite says the file is damaged; opening it again cannot help.
  damaged,

  /// Someone else is using the file right now.
  busy,
  other,
}

class TodoMigrationException implements Exception {
  const TodoMigrationException({
    required this.stage,
    required this.message,
    this.failure = TodoMigrationFailure.other,
    this.cause,
    this.snapshotPath,
  });

  final TodoMigrationStage stage;
  final String message;
  final TodoMigrationFailure failure;
  final Object? cause;
  final String? snapshotPath;

  @override
  String toString() => message;
}

/// Copies of the event database that stay on this device.
Directory databaseCopiesDirectory(File databaseFile) =>
    Directory(p.join(databaseFile.parent.path, 'Daily Migration Backups'));

/// Deletes every copy, for a logout, a reset or a withdrawal.
Future<void> deleteDatabaseCopies(File databaseFile) async {
  final directory = databaseCopiesDirectory(databaseFile);
  if (await directory.exists()) await directory.delete(recursive: true);
}

const _snapshotPrefix = 'daily-before-todo-';

/// How long the newest snapshot stays after an update that worked (#1332).
const _snapshotRetention = Duration(days: 30);

/// When [file] was made, from its name; null for a file of another kind.
DateTime? _snapshotTime(File file) {
  final match = RegExp(
    '^$_snapshotPrefix'
    r'(\d{4}-\d{2}-\d{2})T(\d{2})-(\d{2})-(\d{2}\S*Z)\.sqlite$',
  ).firstMatch(p.basename(file.path));
  return match == null
      ? null
      : DateTime.tryParse('${match[1]}T${match[2]}:${match[3]}:${match[4]}');
}

class TodoDatabaseMigrationService {
  TodoDatabaseMigrationService({
    required Future<File> Function() databaseFile,
    required bool Function() hasLinkedGoogleAccount,
    required Future<List<CalendarEvent>?> Function() loadRemoteEvents,
    required Future<void> Function() backupMigratedEvents,
    List<EventDeletion> Function()? remoteDeletionRecords,
    bool Function()? legacyShowOvernightOnFollowingDays,
    Future<void> Function()? onNoEvents,
    @visibleForTesting this.beforeCommit,
  }) : _databaseFile = databaseFile,
       _legacyShowOvernightOnFollowingDays =
           legacyShowOvernightOnFollowingDays ?? (() => true),
       _hasLinkedGoogleAccount = hasLinkedGoogleAccount,
       _loadRemoteEvents = loadRemoteEvents,
       _backupMigratedEvents = backupMigratedEvents,
       _remoteDeletionRecords = remoteDeletionRecords ?? (() => const []),
       _onNoEvents = onNoEvents ?? (() async {});

  final Future<File> Function() _databaseFile;
  final bool Function() _hasLinkedGoogleAccount;
  final Future<List<CalendarEvent>?> Function() _loadRemoteEvents;
  final Future<void> Function() _backupMigratedEvents;
  final List<EventDeletion> Function() _remoteDeletionRecords;

  /// Called when there is no event table yet: a first start, or a file that
  /// was lost. The Drive change cursor must be forgotten, or sync downloads
  /// only later changes and reports success with no events (#1537).
  final Future<void> Function() _onNoEvents;

  /// The removed app-wide following-day display value (#696, #791).
  final bool Function() _legacyShowOvernightOnFollowingDays;

  final progress = ValueNotifier<TodoMigrationProgress>(
    const TodoMigrationProgress(TodoMigrationStage.checking, '업데이트를 확인하고 있어요'),
  );

  Future<TodoMigrationResult>? _running;

  /// A Siri change followed up without a screen asks for this next to the
  /// startup screen (#1477); both wait for the same run.
  Future<TodoMigrationResult> migrateIfNeeded() =>
      _running ??= _migrate().whenComplete(() => _running = null);

  Future<TodoMigrationResult> _migrate() async {
    File? workingFile;
    String? snapshotPath;
    Database? lockedOriginal;
    var stage = TodoMigrationStage.checking;
    try {
      _report(stage, '업데이트를 확인하고 있어요');
      final databaseFile = await _databaseFile();
      await _recoverInterruptedReplacement(databaseFile);
      if (!await databaseFile.exists()) {
        await _onNoEvents();
        return const TodoMigrationResult(migrated: false, backupPending: false);
      }

      final schema = AppDatabase.forMigration(NativeDatabase.memory());
      late final List<Map<String, Object?>> expectedColumns;
      try {
        expectedColumns =
            (await schema
                    .customSelect('PRAGMA table_info(event_records)')
                    .get())
                .map((row) => row.data)
                .toList();
      } finally {
        await schema.close();
      }
      final original = sqlite3.open(databaseFile.path);
      late final int originalVersion;
      late Map<String, CalendarEvent> localStates;
      try {
        originalVersion = _userVersion(original);
        if (originalVersion > AppDatabase.currentSchemaVersion) {
          return const TodoMigrationResult(
            migrated: false,
            backupPending: false,
          );
        }
        if (!_hasEventTable(original)) {
          await _onNoEvents();
          return const TodoMigrationResult(
            migrated: false,
            backupPending: false,
          );
        }
        if (originalVersion == AppDatabase.currentSchemaVersion &&
            _hasCurrentSchema(original, expectedColumns)) {
          _readEveryEvent(original, expectedColumns);
          await _pruneSnapshots(databaseFile, maxAge: _snapshotRetention);
          return const TodoMigrationResult(
            migrated: false,
            backupPending: false,
          );
        }
        localStates = _readLocalStates(original);
      } finally {
        original.close();
      }

      // Schema 8 already has Todo completion, exact sync timestamps and compact
      // deletions. Schemas 9-13 and 15 only add nullable or defaulted columns (LMS
      // metadata, the recurrence anchor day, recurrence details, alarm timing,
      // alarm time lists, the per-event following-day display) and schemas 14
      // and 16 only add device-local tables (the Drive file cache, the series
      // bases): they must not repeat the old cloud migration or turn every
      // unchanged event into an upload.
      //
      // Every schema after 8 is additive by default, so raising
      // AppDatabase.currentSchemaVersion needs no edit here. A future schema
      // that is not additive (existing rows must be re-uploaded or restored
      // from Drive) must be listed in [requiresLegacyCloudMigrationFrom]
      // with a test for the versions below it.
      final requiresLegacyCloudMigration = requiresLegacyCloudMigrationFrom(
        originalVersion,
      );
      List<CalendarEvent>? remoteEvents = const <CalendarEvent>[];
      if (requiresLegacyCloudMigration) {
        stage = TodoMigrationStage.restoring;
        _report(stage, '최신 백업을 복원하고 있어요.');
        remoteEvents = _hasLinkedGoogleAccount()
            ? await _loadRemoteEvents()
            : const <CalendarEvent>[];
        if (_hasLinkedGoogleAccount() && remoteEvents == null) {
          throw const TodoMigrationException(
            stage: TodoMigrationStage.restoring,
            message: 'Google Drive의 복원 정보를 확인하지 못했어요. 연결을 확인하고 다시 시도해 주세요.',
          );
        }
      }

      final deletions =
          requiresLegacyCloudMigration && _hasLinkedGoogleAccount()
          ? _remoteDeletionRecords()
          : const <EventDeletion>[];
      final removedIds = <String>{};

      // Reserve the original SQLite writer slot only after network work.
      // Keep its inode and WAL in place so independent writers cannot commit
      // to an unlinked old file. Readers can continue; writers retry or fail busy.
      lockedOriginal = sqlite3.open(databaseFile.path);
      lockedOriginal.execute('PRAGMA busy_timeout = 1000');
      lockedOriginal.execute('BEGIN IMMEDIATE');
      localStates = _readLocalStates(lockedOriginal);
      final remoteWinners = _remoteWinners(
        localStates,
        remoteEvents ?? const <CalendarEvent>[],
      );
      stage = TodoMigrationStage.snapshotting;
      _report(stage, '안전하게 보관할 사본을 만들고 있어요.');
      final migrationDirectory = databaseCopiesDirectory(databaseFile);
      await migrationDirectory.create(recursive: true);
      final snapshotFile = File(
        p.join(
          migrationDirectory.path,
          '$_snapshotPrefix${_fileStamp()}.sqlite',
        ),
      );
      try {
        await _createConsistentSnapshot(databaseFile, snapshotFile);
      } on Object {
        // Half a copy must not pass for the newest one.
        if (await snapshotFile.exists()) await snapshotFile.delete();
        rethrow;
      }
      snapshotPath = snapshotFile.path;

      workingFile = File('${databaseFile.path}.todo-migration');
      if (await workingFile.exists()) {
        await workingFile.delete();
      }
      await snapshotFile.copy(workingFile.path);

      stage = TodoMigrationStage.migrating;
      _report(stage, '일정을 새 버전에 맞게 바꾸고 있어요.');
      // Use the same schema implementation as normal Drift upgrades. All work
      // is confined to the snapshot copy, including already-mislabeled v9 DBs.
      final driftWorking = AppDatabase.forMigration(
        NativeDatabase(workingFile),
        legacyShowOvernightOnFollowingDays:
            _legacyShowOvernightOnFollowingDays(),
      );
      try {
        await driftWorking
            .customSelect('SELECT 1 FROM event_records LIMIT 1')
            .get();
        await driftWorking.repairCurrentEventSchema(
          rebuild: originalVersion >= 9,
        );
      } finally {
        await driftWorking.close();
      }
      final working = sqlite3.open(workingFile.path);
      try {
        working.execute('BEGIN IMMEDIATE');
        try {
          for (final event in remoteWinners) {
            _upsertRemoteWinner(working, event);
          }
          working.execute(AppDatabase.createDeletionTable);
          working.execute(AppDatabase.createRemoteEventFileTable);
          working.execute(AppDatabase.createSeriesBaseTable);
          working.execute(AppDatabase.createContestedSplitTable);
          if (!_hasColumn(working, 'sync_event_deletions', 'lms_owner_id')) {
            working.execute(
              'ALTER TABLE sync_event_deletions ADD COLUMN lms_owner_id TEXT',
            );
          }
          for (final deletion in deletions) {
            final candidates = working.select(
              'SELECT * FROM event_records WHERE id = ?',
              [deletion.id],
            );
            final local = candidates.isEmpty
                ? null
                : _readEventRow(candidates.single);
            if (local != null && local.lms?.ownerId != deletion.lmsOwnerId) {
              continue;
            }
            if (deletion.id.startsWith('lms:') && deletion.lmsOwnerId == null) {
              continue;
            }
            if (candidates.isEmpty ||
                !eventChangedAt(
                  _readEventRow(candidates.single),
                ).isAfter(deletion.deletedAt)) {
              working.execute('DELETE FROM event_records WHERE id = ?', [
                deletion.id,
              ]);
              removedIds.add(deletion.id);
            }
            working.execute(
              'INSERT OR REPLACE INTO sync_event_deletions (id, deleted_at, pending, lms_owner_id) VALUES (?, ?, 0, ?)',
              [
                deletion.id,
                deletion.deletedAt.toUtc().toIso8601String(),
                deletion.lmsOwnerId,
              ],
            );
          }
          if (requiresLegacyCloudMigration) {
            // Only the legacy Todo conversion requires every event to upload.
            working.execute("UPDATE event_records SET sync_status = 'pending'");
          }
          working.execute(
            'PRAGMA user_version = ${AppDatabase.currentSchemaVersion}',
          );
          working.execute('COMMIT');
        } on Object {
          working.execute('ROLLBACK');
          rethrow;
        }

        stage = TodoMigrationStage.validating;
        _report(stage, '업데이트 결과를 확인하고 있어요.');
        _validateMigratedDatabase(
          working,
          expectedColumns: expectedColumns,
          localIds: localStates.keys.where((id) => !removedIds.contains(id)),
          remoteIds:
              remoteEvents
                  ?.map((event) => event.id)
                  .where((id) => !removedIds.contains(id)) ??
              const [],
          remoteWinners: remoteWinners.where(
            (event) => !removedIds.contains(event.id),
          ),
        );
      } finally {
        working.close();
      }

      _publishMigratedDatabase(lockedOriginal, workingFile);
      beforeCommit?.call();
      lockedOriginal.execute('COMMIT');
      lockedOriginal.close();
      lockedOriginal = null;

      var backupPending = false;
      if (requiresLegacyCloudMigration && _hasLinkedGoogleAccount()) {
        stage = TodoMigrationStage.backingUp;
        _report(stage, '업데이트한 일정을 백업하고 있어요.');
        try {
          await _backupMigratedEvents();
        } on Object {
          // Every row remains pending, so lifecycle sync can retry safely.
          backupPending = true;
        }
      }

      _report(TodoMigrationStage.complete, '업데이트를 마쳤어요.');
      return TodoMigrationResult(
        migrated: true,
        backupPending: backupPending,
        snapshotPath: snapshotPath,
      );
    } on TodoMigrationException {
      _report(TodoMigrationStage.failed, '업데이트를 완료하지 못했어요.');
      rethrow;
    } on Object catch (error) {
      _report(TodoMigrationStage.failed, '업데이트를 완료하지 못했어요.');
      final failure = switch (error) {
        SqliteException(resultCode: SqlError.SQLITE_CORRUPT) ||
        SqliteException(
          resultCode: SqlError.SQLITE_NOTADB,
        ) => TodoMigrationFailure.damaged,
        SqliteException(resultCode: SqlError.SQLITE_BUSY) ||
        SqliteException(
          resultCode: SqlError.SQLITE_LOCKED,
        ) => TodoMigrationFailure.busy,
        _ => TodoMigrationFailure.other,
      };
      throw TodoMigrationException(
        stage: stage,
        failure: failure,
        message: switch (failure) {
          TodoMigrationFailure.damaged => '시간표, 잊모기, 설정은 그대로 있어요. 앱을 지우지 마세요.',
          TodoMigrationFailure.busy => '다른 작업이 일정을 쓰고 있어요. 잠시 뒤 다시 시도해 주세요.',
          TodoMigrationFailure.other => '데이터를 업데이트하지 못했어요. 기존 데이터는 그대로예요.',
        },
        cause: error,
        snapshotPath: snapshotPath,
      );
    } finally {
      if (lockedOriginal != null) {
        try {
          if (!lockedOriginal.autocommit) lockedOriginal.execute('ROLLBACK');
        } finally {
          lockedOriginal.close();
        }
      }
      if (workingFile != null && await workingFile.exists()) {
        await workingFile.delete();
      }
      // The snapshot of this run is complete here, whether or not the update
      // worked: a retry must not leave one more copy each time.
      if (snapshotPath != null) {
        await _pruneSnapshots(await _databaseFile(), keep: snapshotPath);
      }
    }
  }

  /// Keeps one snapshot, [keep] or the newest, and drops that one too once it
  /// is older than [maxAge]. A failure is retried on the next start.
  Future<void> _pruneSnapshots(
    File databaseFile, {
    String? keep,
    Duration? maxAge,
  }) async {
    try {
      final directory = databaseCopiesDirectory(databaseFile);
      if (!await directory.exists()) return;
      final snapshots = [
        await for (final entry in directory.list())
          if (entry is File && _snapshotTime(entry) != null)
            (file: entry, madeAt: _snapshotTime(entry)!),
      ]..sort((a, b) => b.madeAt.compareTo(a.madeAt));
      if (snapshots.isEmpty) return;
      final newest = snapshots.first;
      final expired =
          maxAge != null &&
          DateTime.now().toUtc().difference(newest.madeAt) > maxAge;
      final kept = expired ? null : keep ?? newest.file.path;
      for (final snapshot in snapshots) {
        if (snapshot.file.path != kept) await snapshot.file.delete();
      }
    } on Object {
      // Never stops the app from starting.
    }
  }

  /// Puts a damaged event file away under another name, so that the next
  /// [migrateIfNeeded] starts with a new one. Only after the user agreed.
  /// Nothing is deleted; [deleteDatabaseCopies] removes the kept file.
  Future<void> startNewDatabase() async {
    // First: a new file next to the old cursor would stay empty.
    await _onNoEvents();
    final databaseFile = await _databaseFile();
    final directory = databaseCopiesDirectory(databaseFile);
    await directory.create(recursive: true);
    final kept = p.join(directory.path, 'daily-damaged-${_fileStamp()}.sqlite');
    // The main file goes last: cut off before that, the next start finds it
    // damaged and asks again.
    for (final suffix in ['-journal', '-wal', '-shm', '']) {
      final file = File('${databaseFile.path}$suffix');
      if (await file.exists()) await file.rename('$kept$suffix');
    }
  }

  String _fileStamp() =>
      DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');

  /// Damage in the middle of the file shows only when its rows are read, and
  /// the calendar would fail on it later.
  void _readEveryEvent(Database database, List<Map<String, Object?>> columns) {
    final read = [
      for (final column in columns) 'total(length("${column['name']}"))',
    ].join(', ');
    database
      ..select('SELECT $read FROM event_records')
      ..select('SELECT total(length(id)) FROM sync_event_deletions');
  }

  void dispose() => progress.dispose();

  void _report(TodoMigrationStage stage, String message) {
    progress.value = TodoMigrationProgress(stage, message);
  }

  int _userVersion(Database database) {
    return database.select('PRAGMA user_version').single.values.single as int;
  }

  bool _hasEventTable(Database database) {
    return database
        .select(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' "
          "AND name = 'event_records' LIMIT 1",
        )
        .isNotEmpty;
  }

  bool _hasColumn(Database database, String table, String column) {
    return database
        .select('PRAGMA table_info($table)')
        .any((row) => row['name'] == column);
  }

  bool _hasCurrentSchema(
    Database database,
    List<Map<String, Object?>> expected,
  ) {
    final actual = {
      for (final row in database.select('PRAGMA table_info(event_records)'))
        row['name']: row,
    };
    for (final column in expected) {
      final stored = actual[column['name']];
      if (stored == null) return false;
      for (final key in ['type', 'notnull', 'dflt_value', 'pk']) {
        if (stored[key] != column[key]) return false;
      }
    }
    final tableSql =
        (database
                    .select(
                      "SELECT sql FROM sqlite_master WHERE name='event_records'",
                    )
                    .single['sql']
                as String)
            .toLowerCase()
            .replaceAll(RegExp(r'[\s"`]'), '');
    for (final name in ['all_day', 'show_dday', 'completed', 'alarm_enabled']) {
      if (!tableSql.contains('check(${name}in(0,1))')) return false;
    }
    return _hasColumn(database, 'sync_event_deletions', 'lms_owner_id') &&
        _hasColumn(database, 'sync_remote_event_files', 'body') &&
        _hasColumn(database, 'sync_series_bases', 'schedule') &&
        _hasColumn(database, 'sync_contested_splits', 'open');
  }

  Map<String, CalendarEvent> _readLocalStates(Database database) => {
    for (final row in database.select('SELECT * FROM event_records'))
      row['id'] as String: _readEventRow(row),
  };

  CalendarEvent _readEventRow(Map<String, Object?> row) => EventRecord(
    id: row['id'] as String,
    title: row['title'] as String,
    memo: row['memo'] as String?,
    location: row['location'] as String?,
    url: row['url'] as String?,
    weather: row['weather'] as String?,
    lmsMetadata: row['lms_metadata'] as String?,
    startAt: _dateFromSql(row['start_at'])!,
    endAt: _dateFromSql(row['end_at'])!,
    allDay: row['all_day'] == 1,
    category: row['category'] as String? ?? 'basic',
    colorValue: row['color_value'] as int,
    reminderMinutesBefore: row['reminder_minutes_before'] as int?,
    reminderMinutesBeforeList:
        row['reminder_minutes_before_list'] as String? ??
        jsonEncode(
          row['reminder_minutes_before'] == null
              ? []
              : [row['reminder_minutes_before']],
        ),
    recurrenceFrequency: row['recurrence_frequency'] as String? ?? 'none',
    recurrenceInterval: row['recurrence_interval'] as int? ?? 1,
    recurrenceUntil: _dateFromSql(row['recurrence_until']),
    recurrenceCount: row['recurrence_count'] as int?,
    recurrenceAnchorDay: row['recurrence_anchor_day'] as int?,
    recurrenceDetails: row['recurrence_details'] as String?,
    recurrenceExcludedDates:
        row['recurrence_excluded_dates'] as String? ?? '[]',
    createdAt: _dateFromSql(row['created_at'])!,
    updatedAt: _dateFromSql(row['updated_at'])!,
    deletedAt: _dateFromSql(row['deleted_at']),
    syncTimestampDetails: row['sync_timestamp_details'] as String?,
    deviceId: row['device_id'] as String? ?? '',
    syncStatus: row['sync_status'] as String? ?? 'pending',
    showDday: row['show_dday'] == 1,
    completed: row['completed'] == 1,
    alarmEnabled: row['alarm_enabled'] == 1,
    allDayAlarmMinutes: row['all_day_alarm_minutes'] as int? ?? 540,
    alarmMinutesBefore: row['alarm_minutes_before'] as int? ?? 0,
    alarmCustomAt: _dateFromSql(row['alarm_custom_at']),
    alarmMinutesBeforeList: row['alarm_minutes_before_list'] as String?,
    alarmCustomAtList: row['alarm_custom_at_list'] as String?,
    // Absent before schema 14; seeded by the schema repair.
    showOvernightOnFollowingDays: row['show_overnight_on_following_days'] != 0,
  ).toDomain();

  List<CalendarEvent> _remoteWinners(
    Map<String, CalendarEvent> localStates,
    List<CalendarEvent> remoteEvents,
  ) => [
    for (final remote in remoteEvents)
      if (localStates[remote.id] == null ||
          compareEventVersions(remote, localStates[remote.id]!) > 0)
        if (localStates[remote.id]?.lms == null ||
            remote.lms == null ||
            localStates[remote.id]!.lms!.ownerId == remote.lms!.ownerId)
          remote.lms == null && localStates[remote.id]?.lms != null
              ? remote.copyWith(lms: localStates[remote.id]!.lms)
              : remote,
  ];

  Future<void> _createConsistentSnapshot(
    File sourceFile,
    File targetFile,
  ) async {
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    final source = sqlite3.open(sourceFile.path);
    final target = sqlite3.open(targetFile.path);
    try {
      await source.backup(target, nPage: -1).drain<void>();
    } finally {
      target.close();
      source.close();
    }
  }

  void _upsertRemoteWinner(Database database, CalendarEvent event) {
    final normalized = event.normalizeAllDayBounds();
    database.execute(
      '''
      INSERT INTO event_records (
        id, title, memo, location, url, weather, start_at, end_at, all_day,
        category, color_value, reminder_minutes_before,
        reminder_minutes_before_list, recurrence_frequency,
        recurrence_interval, recurrence_until, recurrence_count,
        recurrence_anchor_day, recurrence_details,
        recurrence_excluded_dates, created_at, updated_at, deleted_at,
        device_id, sync_status, show_dday, completed, alarm_enabled,
        all_day_alarm_minutes, alarm_minutes_before, alarm_custom_at,
        alarm_minutes_before_list, alarm_custom_at_list, lms_metadata,
        show_overnight_on_following_days
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        title = excluded.title,
        memo = excluded.memo,
        location = excluded.location,
        url = excluded.url,
        weather = excluded.weather,
        start_at = excluded.start_at,
        end_at = excluded.end_at,
        all_day = excluded.all_day,
        category = excluded.category,
        color_value = excluded.color_value,
        reminder_minutes_before = excluded.reminder_minutes_before,
        reminder_minutes_before_list = excluded.reminder_minutes_before_list,
        recurrence_frequency = excluded.recurrence_frequency,
        recurrence_interval = excluded.recurrence_interval,
        recurrence_until = excluded.recurrence_until,
        recurrence_count = excluded.recurrence_count,
        recurrence_anchor_day = excluded.recurrence_anchor_day,
        recurrence_details = excluded.recurrence_details,
        recurrence_excluded_dates = excluded.recurrence_excluded_dates,
        created_at = excluded.created_at,
        updated_at = excluded.updated_at,
        deleted_at = excluded.deleted_at,
        device_id = excluded.device_id,
        sync_status = excluded.sync_status,
        show_dday = excluded.show_dday,
        completed = excluded.completed,
        alarm_enabled = excluded.alarm_enabled,
        all_day_alarm_minutes = excluded.all_day_alarm_minutes,
        alarm_minutes_before = excluded.alarm_minutes_before,
        alarm_custom_at = excluded.alarm_custom_at,
        alarm_minutes_before_list = excluded.alarm_minutes_before_list,
        alarm_custom_at_list = excluded.alarm_custom_at_list,
        lms_metadata = excluded.lms_metadata,
        show_overnight_on_following_days =
          excluded.show_overnight_on_following_days
      ''',
      [
        normalized.id,
        normalized.title,
        normalized.memo,
        normalized.location,
        normalized.url,
        normalized.weather,
        _dateToSql(normalized.startAt),
        _dateToSql(normalized.endAt),
        normalized.allDay ? 1 : 0,
        _storedCategory(normalized),
        normalized.colorValue,
        normalized.reminderMinutesBefore,
        jsonEncode(normalized.reminderMinutesBeforeList),
        normalized.recurrence.frequency.name,
        normalized.recurrence.interval,
        normalized.recurrence.until == null
            ? null
            : _dateToSql(normalized.recurrence.until!),
        normalized.recurrence.count,
        normalized.recurrence.anchorDay,
        normalized.recurrence.detailsJson,
        _excludedDatesJson(normalized.recurrence),
        _dateToSql(normalized.createdAt),
        _dateToSql(normalized.updatedAt),
        normalized.deletedAt == null ? null : _dateToSql(normalized.deletedAt!),
        normalized.deviceId,
        'pending',
        normalized.showDday ? 1 : 0,
        normalized.completed ? 1 : 0,
        normalized.alarmEnabled ? 1 : 0,
        normalized.allDayAlarmMinutes,
        normalized.alarmMinutesBefore,
        normalized.alarmCustomAt == null
            ? null
            : _dateToSql(normalized.alarmCustomAt!),
        normalized.hasMultipleAlarmTimes
            ? jsonEncode(normalized.alarmMinutesBeforeList)
            : null,
        normalized.hasMultipleAlarmTimes
            ? jsonEncode(encodeAlarmCustomList(normalized.alarmCustomAtList))
            : null,
        normalized.lms == null ? null : jsonEncode(normalized.lms!.toJson()),
        normalized.showOvernightOnFollowingDays ? 1 : 0,
      ],
    );
    database.execute(
      'UPDATE event_records SET sync_timestamp_details = ? WHERE id = ?',
      [encodeSyncTimestamps(normalized), normalized.id],
    );
  }

  void _validateMigratedDatabase(
    Database database, {
    required List<Map<String, Object?>> expectedColumns,
    required Iterable<String> localIds,
    required Iterable<String> remoteIds,
    required Iterable<CalendarEvent> remoteWinners,
  }) {
    if (_userVersion(database) != AppDatabase.currentSchemaVersion ||
        !_hasCurrentSchema(database, expectedColumns) ||
        database.select('PRAGMA integrity_check').single.values.single !=
            'ok') {
      throw StateError('Todo schema validation failed.');
    }
    final expectedIds = {...localIds, ...remoteIds};
    final actualIds = database
        .select('SELECT id FROM event_records')
        .map((row) => row['id'] as String)
        .toSet();
    if (!actualIds.containsAll(expectedIds)) {
      throw StateError('Todo event integrity validation failed.');
    }
    final invalidCompletion = database.select(
      'SELECT id FROM event_records WHERE completed NOT IN (0, 1) LIMIT 1',
    );
    if (invalidCompletion.isNotEmpty) {
      throw StateError('Todo completion validation failed.');
    }
    // Stored remote winners must keep the exact rule the normal repository
    // would restore, or later occurrences silently change.
    for (final winner in remoteWinners) {
      final rows = database.select('SELECT * FROM event_records WHERE id = ?', [
        winner.id,
      ]);
      if (rows.isEmpty ||
          _recurrenceSignature(_readEventRow(rows.single).recurrence) !=
              _recurrenceSignature(winner.normalizeAllDayBounds().recurrence)) {
        throw StateError('Todo recurrence validation failed.');
      }
    }
  }

  String _recurrenceSignature(RecurrenceRule rule) => jsonEncode([
    rule.frequency.name,
    rule.interval,
    rule.until == null ? null : _dateToSql(rule.until!),
    rule.count,
    rule.anchorDay,
    rule.detailsJson,
    _excludedDatesJson(rule),
  ]);

  String _excludedDatesJson(RecurrenceRule rule) => jsonEncode(
    rule.excludedDates
        .map((date) => DateTime(date.year, date.month, date.day))
        .map((date) => date.toIso8601String())
        .toList(),
  );

  final void Function()? beforeCommit;

  Future<void> _recoverInterruptedReplacement(File databaseFile) async {
    final previous = File('${databaseFile.path}.before-todo-replace');
    if (!await previous.exists()) {
      if (!await databaseFile.exists() &&
          await File('${databaseFile.path}.todo-migration').exists()) {
        throw const TodoMigrationException(
          stage: TodoMigrationStage.checking,
          message: '중단된 데이터 업데이트를 확인해야 해요. 기존 파일은 그대로 두었어요.',
        );
      }
      return;
    }
    // Legacy replacements had no durable commit marker. If both candidates
    // exist, never guess which user's changes are newer or delete either one.
    if (await databaseFile.exists() ||
        await File('${databaseFile.path}-wal').exists() ||
        await File('${databaseFile.path}-shm').exists() ||
        await File('${databaseFile.path}-journal').exists() ||
        await File('${previous.path}-wal').exists() ||
        await File('${previous.path}-journal').exists()) {
      throw const TodoMigrationException(
        stage: TodoMigrationStage.checking,
        message: '중단된 데이터 업데이트를 확인해야 해요. 기존 파일은 그대로 두었어요.',
      );
    }
    final candidate = sqlite3.open(previous.path, mode: OpenMode.readOnly);
    try {
      if (!_hasEventTable(candidate) ||
          _userVersion(candidate) > AppDatabase.currentSchemaVersion ||
          candidate.select('PRAGMA integrity_check').single.values.single !=
              'ok') {
        throw StateError('Interrupted database is not a valid recovery source');
      }
      _readLocalStates(candidate); // Validate readable original event records.
    } finally {
      candidate.close();
    }
    await previous.rename(databaseFile.path);
  }

  void _publishMigratedDatabase(Database original, File workingFile) {
    // All DDL, rows, indexes and user_version commit together on the ORIGINAL
    // connection. SQLite rollback/WAL recovery handles interruption at any step.
    original.execute('ATTACH DATABASE ? AS migrated', [workingFile.path]);
    for (final table in [
      'event_records',
      'sync_event_deletions',
      'sync_remote_event_files',
      'sync_series_bases',
      'sync_contested_splits',
    ]) {
      final definitions = original.select(
        "SELECT type, sql FROM migrated.sqlite_master WHERE tbl_name = ? "
        "AND sql IS NOT NULL ORDER BY CASE type WHEN 'table' THEN 0 ELSE 1 END",
        [table],
      );
      final tableSql =
          definitions.singleWhere((row) => row['type'] == 'table')['sql']
              as String;
      original.execute('DROP TABLE IF EXISTS main.$table');
      original.execute(tableSql);
      original.execute('INSERT INTO main.$table SELECT * FROM migrated.$table');
      for (final definition in definitions.where(
        (row) => row['type'] != 'table',
      )) {
        original.execute(definition['sql'] as String);
      }
    }
    original.execute(
      'PRAGMA main.user_version = ${AppDatabase.currentSchemaVersion}',
    );
  }

  int _dateToSql(DateTime value) => value.millisecondsSinceEpoch ~/ 1000;

  DateTime? _dateFromSql(Object? value) {
    if (value is! int) return null;
    final milliseconds = value.abs() > 100000000000 ? value : value * 1000;
    return DateTime.fromMillisecondsSinceEpoch(milliseconds);
  }

  String _storedCategory(CalendarEvent event) {
    return event.category.id == 'basic' || event.category.id == 'holiday'
        ? event.category.id
        : event.category.label;
  }
}

/// Whether upgrading a database last written at [originalVersion] must run the
/// old cloud migration (restore from Drive, then mark every event for upload).
///
/// Schemas after 8 only added nullable or defaulted columns and device-local
/// tables. When a later schema changes that, raise the bound here: a
/// non-additive schema 17 makes this `originalVersion < 17`.
@visibleForTesting
bool requiresLegacyCloudMigrationFrom(int originalVersion) =>
    originalVersion < 8;
