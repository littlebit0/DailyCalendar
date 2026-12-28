import 'dart:convert';

import 'package:drift/drift.dart';

import 'app_database.dart';
import 'event_mapper.dart';
import 'recurrence_expander.dart';
import '../domain/alarm_triggers.dart';
import '../domain/calendar_event.dart';
import '../domain/event_category.dart';
import '../domain/event_repository.dart';
import '../domain/event_schedule.dart';
import '../domain/event_deletion.dart';
import '../../../core/sync/sync_version.dart';
import '../../../core/lms/lms_models.dart';

class DriftEventRepository
    implements
        EventRepository,
        SeriesBaseStore,
        WidgetEventSource,
        EventSyncMaintenance,
        RemoteEventFileCache,
        EventTransactions,
        OutsideWriteListener,
        CategoryValueStore,
        CategoryEventStore {
  DriftEventRepository(
    this._database, {
    RecurrenceExpander? expander,
    this.savedCategories,
  }) : _expander = expander ?? RecurrenceExpander();

  final AppDatabase _database;
  final RecurrenceExpander _expander;

  /// The categories in the settings, for rows that hold only a category id.
  final List<EventCategory> Function()? savedCategories;

  /// Reads rows for the app's screens. Asks for the saved categories at most
  /// once, and only when a row needs them.
  List<CalendarEvent> _shown(List<EventRecord> rows) =>
      _read(rows, repairMisread: true);

  List<CalendarEvent> _read(
    List<EventRecord> rows, {
    bool repairMisread = false,
  }) {
    final load = savedCategories;
    List<EventCategory>? loaded;
    return [
      for (final row in rows)
        row.toDomain(
          savedCategories: load == null ? null : () => loaded ??= load(),
          repairMisread: repairMisread,
        ),
    ];
  }

  @override
  Future<T> inTransaction<T>(Future<T> Function() action) =>
      _database.transaction(action);

  @override
  void eventsWrittenOutside() =>
      _database.markTablesUpdated([_database.eventRecords]);

  /// All-day rows saved in another time zone lie up to 26 hours off their date
  /// here. Reading more is safe: the expander decides on the real dates.
  static Expression<bool> _allDayNear(
    $EventRecordsTable table,
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    const margin = Duration(days: 2);
    return table.allDay.equals(true) &
        table.startAt.isSmallerThanValue(rangeEnd.add(margin)) &
        table.endAt.isBiggerThanValue(rangeStart.subtract(margin));
  }

  /// Whether two reads of a row show the same event: an upload changes only the
  /// sync status, which no screen shows.
  static bool _showsSame(EventRecord a, EventRecord b) =>
      a == b.copyWith(syncStatus: a.syncStatus);

  /// [EventCategory] compares ids only; its name comes from the settings.
  static bool _sameCategory(EventCategory a, EventCategory b) =>
      a.id == b.id &&
      a.label == b.label &&
      a.colorValue == b.colorValue &&
      a.locked == b.locked;

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    final query = _database.select(_database.eventRecords)
      ..where(
        (table) =>
            table.deletedAt.isNull() &
            (table.recurrenceFrequency.equals('none').not() |
                (table.startAt.isSmallerThanValue(rangeEnd) &
                    (table.endAt.isBiggerThanValue(rangeStart) |
                        (table.lmsMetadata.isNotNull() &
                            table.endAt.equalsExp(table.startAt) &
                            table.startAt.isBiggerOrEqualValue(rangeStart)))) |
                _allDayNear(table, rangeStart, rangeEnd)),
      )
      ..orderBy([(table) => OrderingTerm.asc(table.startAt)]);

    // A row that shows the same keeps its events: the calendar draws again only
    // what holds another event.
    var shown = <String, (EventRecord, CalendarEvent, List<CalendarEvent>)>{};
    return query.watch().map((records) {
      final read = _shown(records);
      final next =
          <String, (EventRecord, CalendarEvent, List<CalendarEvent>)>{};
      for (final (index, row) in records.indexed) {
        final event = read[index];
        final before = shown[row.id];
        next[row.id] =
            before != null &&
                _showsSame(before.$1, row) &&
                _sameCategory(before.$2.category, event.category)
            ? before
            : (
                row,
                event,
                _expander.expand(event, rangeStart, rangeEnd).toList(),
              );
      }
      shown = next;
      return [for (final (_, _, events) in next.values) ...events]
        ..sort((a, b) => a.startAt.compareTo(b.startAt));
    });
  }

  @override
  Future<List<CalendarEvent>> eventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) async {
    final rows =
        await (_database.select(_database.eventRecords)
              ..where(
                (table) =>
                    table.deletedAt.isNull() &
                    (table.recurrenceFrequency.equals('none').not() |
                        (table.startAt.isSmallerThanValue(rangeEnd) &
                            (table.endAt.isBiggerThanValue(rangeStart) |
                                (table.lmsMetadata.isNotNull() &
                                    table.endAt.equalsExp(table.startAt) &
                                    table.startAt.isBiggerOrEqualValue(
                                      rangeStart,
                                    )))) |
                        _allDayNear(table, rangeStart, rangeEnd)),
              )
              ..orderBy([(table) => OrderingTerm.asc(table.startAt)]))
            .get();
    final events =
        _shown(rows)
            .expand((event) => _expander.expand(event, rangeStart, rangeEnd))
            .toList()
          ..sort((a, b) => a.startAt.compareTo(b.startAt));
    return events;
  }

  @override
  Future<List<CalendarEvent>> search(String query) async {
    final normalized = query.trim();
    if (normalized.isEmpty) {
      return const [];
    }

    final rows =
        await (_database.select(_database.eventRecords)
              ..where(
                (table) =>
                    table.deletedAt.isNull() &
                    (table.title.contains(normalized) |
                        table.memo.contains(normalized) |
                        table.location.contains(normalized) |
                        table.url.contains(normalized) |
                        table.weather.contains(normalized) |
                        table.category.contains(normalized) |
                        table.lmsMetadata.contains(normalized)),
              )
              ..orderBy([(table) => OrderingTerm.desc(table.startAt)]))
            .get();

    // LMS metadata is JSON: of it, only the school's full course name counts.
    final lower = normalized.toLowerCase();
    bool has(String? value) =>
        value != null && value.toLowerCase().contains(lower);
    return _shown([
      for (final record in rows)
        if (has(record.title) ||
            has(record.memo) ||
            has(record.location) ||
            has(record.url) ||
            has(record.weather) ||
            has(record.category) ||
            has(record.toDomain().lms?.courseTitle))
          record,
    ])..sort((a, b) => b.startAt.compareTo(a.startAt));
  }

  @override
  Future<CalendarEvent?> findById(String id) async {
    final row = await (_database.select(
      _database.eventRecords,
    )..where((table) => table.id.equals(id))).getSingleOrNull();
    return row == null ? null : _shown([row]).single;
  }

  @override
  Future<List<CalendarEvent>> pendingSyncEvents() async {
    final rows = await (_database.select(
      _database.eventRecords,
    )..where((table) => table.syncStatus.equals('synced').not())).get();

    return _read(rows);
  }

  @override
  Future<List<CalendarEvent>> allEventsForSync() async {
    final rows = await (_database.select(
      _database.eventRecords,
    )..orderBy([(table) => OrderingTerm.asc(table.updatedAt)])).get();

    return _read(rows);
  }

  @override
  Future<void> save(CalendarEvent event) {
    final normalized = event.normalizeAllDayBounds();
    return _database
        .into(_database.eventRecords)
        .insertOnConflictUpdate(_companion(normalized));
  }

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {
    final normalized = events
        .map((event) => event.normalizeAllDayBounds())
        .toList(growable: false);
    if (normalized.isEmpty) {
      return;
    }
    await _database.transaction(() async {
      for (final event in normalized) {
        await _database
            .into(_database.eventRecords)
            .insertOnConflictUpdate(_companion(event));
      }
    });
  }

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) {
    // Materialize once: callers may supply a single-use iterable.
    final incoming = remoteEvents.toList();
    if (incoming.isEmpty) return Future.value(const <EventRestoreMutation>[]);
    final ids = incoming.map((event) => event.id).toSet().toList();
    return _database.transaction(() async {
      final localById = <String, CalendarEvent>{};
      // Stay below SQLite's conservative 999-variable limit.
      const batchSize = 500;
      for (var offset = 0; offset < ids.length; offset += batchSize) {
        final end = offset + batchSize < ids.length
            ? offset + batchSize
            : ids.length;
        final rows = await (_database.select(
          _database.eventRecords,
        )..where((table) => table.id.isIn(ids.sublist(offset, end)))).get();
        for (final row in rows) {
          localById[row.id] = _read([row]).single;
        }
      }
      final mutations = <EventRestoreMutation>[];
      for (final remote in incoming) {
        final normalizedRemote = remote.normalizeAllDayBounds();
        final previous = localById[normalizedRemote.id];
        final current = resolve(
          previous,
          normalizedRemote,
        ).normalizeAllDayBounds();
        if (!identical(previous, current)) {
          await _database
              .into(_database.eventRecords)
              .insertOnConflictUpdate(_companion(current));
          localById[current.id] = current;
          mutations.add(
            EventRestoreMutation(previous: previous, current: current),
          );
        }
      }
      return mutations;
    });
  }

  @override
  Future<List<EventRestoreMutation>> mergeUndeletedEventsAtomically(
    Iterable<CalendarEvent> events, {
    required RestoredEventResolver resolve,
    required Set<String> skipped,
  }) {
    final incoming = events.toList();
    if (incoming.isEmpty) return Future.value(const <EventRestoreMutation>[]);
    return _database.transaction(() async {
      final removed = <String>{};
      for (final event in incoming) {
        final recorded = await _database
            .customSelect(
              'SELECT 1 FROM sync_event_deletions WHERE id = ? LIMIT 1',
              variables: [Variable.withString(event.id)],
            )
            .getSingleOrNull();
        if (recorded == null) continue;
        final row = await (_database.select(
          _database.eventRecords,
        )..where((table) => table.id.equals(event.id))).getSingleOrNull();
        if (row == null) removed.add(event.id);
      }
      skipped.addAll(removed);
      // Joins this transaction, so no deletion can land between the check
      // and the write.
      return mergeRestoredEventsAtomically(
        incoming.where((event) => !removed.contains(event.id)),
        resolve: resolve,
      );
    });
  }

  @override
  Future<List<CalendarEvent>> widgetEvents() async {
    final rows =
        await (_database.select(_database.eventRecords)
              ..where(
                (table) =>
                    table.deletedAt.isNull() &
                    (table.showDday.equals(true) |
                        table.lmsMetadata.isNotNull()),
              )
              ..orderBy([(table) => OrderingTerm.asc(table.updatedAt)]))
            .get();

    return rows.map((record) => record.toDomain()).toList();
  }

  @override
  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    // Legacy rows stored the display label instead of the category ID.
    final previousStoredValues = {
      previous.id,
      if (matchLegacyLabel) previous.label,
      if (EventCategory.isImportedId(previous.id))
        EventCategory.misreadId(previous.id),
    }.where((value) => value.trim().isNotEmpty).toList();
    if (previousStoredValues.isEmpty) {
      return const [];
    }

    final affectedRows = _inCategory(
      previous,
      await (_database.select(_database.eventRecords)..where(
            (table) =>
                table.deletedAt.isNull() &
                table.category.isIn(previousStoredValues),
          ))
          .get(),
    );
    if (affectedRows.isEmpty) {
      return const [];
    }

    beforeWrite?.call();

    final affected = affectedRows
        .map((record) {
          final event = record.toDomain();
          return event.copyWith(
            category: updated,
            colorValue: updated.colorValue,
            updatedAt: nextEventChange(event, updatedAt),
            syncStatus: 'pending',
            holiday: updated.id == EventCategory.holiday.id,
          );
        })
        .toList(growable: false);

    await _database.batch((batch) {
      for (final event in affected) {
        final normalized = event.normalizeAllDayBounds();
        batch.update(
          _database.eventRecords,
          EventRecordsCompanion(
            category: Value(_storedCategoryValue(normalized)),
            colorValue: Value(normalized.colorValue),
            updatedAt: Value(normalized.updatedAt),
            syncTimestampDetails: Value(encodeSyncTimestamps(normalized)),
            syncStatus: const Value('pending'),
          ),
          where: (table) => table.id.equals(normalized.id),
        );
      }
    });
    return affected;
  }

  /// Drops rows that hold the misread id of [category] for another reason.
  List<EventRecord> _inCategory(
    EventCategory category,
    List<EventRecord> rows,
  ) => [
    for (final row in rows)
      if (!EventCategory.isImportedId(category.id) ||
          row.category != EventCategory.misreadId(category.id) ||
          row.toDomain().category.label == category.id)
        row,
  ];

  List<String> _storedCategoryValues(
    EventCategory category,
    bool matchLegacyLabel,
  ) => {
    category.id,
    if (matchLegacyLabel) category.label,
    if (EventCategory.isImportedId(category.id))
      EventCategory.misreadId(category.id),
  }.where((value) => value.trim().isNotEmpty).toList();

  @override
  Stream<Set<String>> watchCategoryValues() {
    final category = _database.eventRecords.category;
    return (_database.selectOnly(_database.eventRecords, distinct: true)
          ..addColumns([category])
          ..where(_database.eventRecords.deletedAt.isNull()))
        .watch()
        .map((rows) => {for (final row in rows) ?row.read(category)});
  }

  @override
  Future<List<CalendarEvent>> eventsInCategory(
    EventCategory category, {
    bool matchLegacyLabel = true,
  }) async {
    final values = _storedCategoryValues(category, matchLegacyLabel);
    if (values.isEmpty) return const [];
    final rows =
        await (_database.select(_database.eventRecords)..where(
              (table) => table.deletedAt.isNull() & table.category.isIn(values),
            ))
            .get();
    return _shown(_inCategory(category, rows));
  }

  @override
  Future<List<CalendarEvent>> deleteEventsInCategory(
    EventCategory category, {
    required Set<String> ids,
    required bool Function(CalendarEvent event) deletable,
    required DateTime deletedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) {
    final values = _storedCategoryValues(category, matchLegacyLabel);
    if (values.isEmpty || ids.isEmpty) return Future.value(const []);
    return _database.transaction(() async {
      final rows =
          await (_database.select(_database.eventRecords)..where(
                (table) =>
                    table.id.isIn(ids) &
                    table.deletedAt.isNull() &
                    table.category.isIn(values),
              ))
              .get();
      final deleted = [
        for (final row in _inCategory(category, rows))
          if (deletable(row.toDomain()))
            row.toDomain().copyWith(
              deletedAt: deletedAt,
              syncStatus: 'pending_delete',
            ),
      ];
      beforeWrite?.call();
      for (final event in deleted) {
        await save(event);
      }
      return deleted;
    });
  }

  @override
  Future<void> markSynced(String eventId) {
    return (_database.update(_database.eventRecords)
          ..where((table) => table.id.equals(eventId)))
        .write(const EventRecordsCompanion(syncStatus: Value('synced')));
  }

  @override
  Future<void> delete(String eventId, {void Function()? beforeWrite}) =>
      _database.transaction(() async {
        final event = await findById(eventId);
        beforeWrite?.call();
        if (event != null) {
          await save(
            event.copyWith(
              deletedAt: DateTime.now().toUtc(),
              syncStatus: 'pending_delete',
            ),
          );
        }
      });

  @override
  Future<void> hardDelete(String eventId) => _database.transaction(() async {
    await _database.customStatement(
      'DELETE FROM sync_series_bases WHERE id = ?',
      [eventId],
    );
    await _database.customStatement(
      'DELETE FROM sync_contested_splits WHERE series_id = ?',
      [eventId],
    );
    await (_database.delete(
      _database.eventRecords,
    )..where((table) => table.id.equals(eventId))).go();
  });

  @override
  Future<void> clearAll() {
    return _database.transaction(() async {
      await _database.customStatement('DELETE FROM sync_event_deletions');
      await _database.customStatement('DELETE FROM sync_remote_event_files');
      await _database.customStatement('DELETE FROM sync_series_bases');
      await _database.customStatement('DELETE FROM sync_contested_splits');
      await _database.delete(_database.eventRecords).go();
    });
  }

  @override
  Future<List<EventDeletion>> deletionRecords({
    bool pendingOnly = false,
    Set<String>? ids,
  }) async {
    // A backup asks for one event at a time, a restore for all of them.
    final few = ids != null && ids.length <= 100;
    final conditions = [
      if (pendingOnly) 'pending = 1',
      if (few) 'id IN (${List.filled(ids.length, '?').join(', ')})',
    ];
    final rows = await _database
        .customSelect(
          'SELECT id, deleted_at, pending, lms_owner_id FROM sync_event_deletions'
          '${conditions.isEmpty ? '' : ' WHERE ${conditions.join(' AND ')}'}',
          variables: [
            if (few)
              for (final id in ids) Variable.withString(id),
          ],
        )
        .get();
    return rows
        .where((row) => ids == null || ids.contains(row.read<String>('id')))
        .map(
          (row) => EventDeletion(
            id: row.read<String>('id'),
            deletedAt: DateTime.parse(row.read<String>('deleted_at')).toUtc(),
            pending: row.read<int>('pending') != 0,
            lmsOwnerId: row.readNullable<String>('lms_owner_id'),
          ),
        )
        .toList();
  }

  @override
  Future<List<EventRestoreMutation>> mergeSyncRecords(
    List<CalendarEvent> events,
    List<EventDeletion> deletions, {
    required RestoredEventResolver resolve,
  }) => _database.transaction(() async {
    await mergeDeletionRecords(deletions);
    final markers = {
      for (final record in await deletionRecords(
        ids: {
          for (final event in events) event.id,
          for (final deletion in deletions) deletion.id,
        },
      ))
        record.id: record,
    };
    for (final deletion in deletions) {
      final local = await findById(deletion.id);
      if (local != null &&
          local.lms?.ownerId == deletion.lmsOwnerId &&
          eventChangedAt(local).isAfter(deletion.deletedAt)) {
        await save(local.copyWith(syncStatus: 'pending'));
      }
      if (markers[deletion.id]?.deletedAt.isAfter(deletion.deletedAt) ??
          false) {
        await _queueDeletionRepair(deletion.id);
      }
    }
    for (final event in events) {
      final marker = markers[event.id];
      if (marker != null &&
          marker.lmsOwnerId == event.lms?.ownerId &&
          !eventChangedAt(event).isAfter(marker.deletedAt)) {
        await _queueDeletionRepair(event.id);
      }
    }
    return mergeRestoredEventsAtomically(
      events.where((event) {
        final marker = markers[event.id];
        return marker == null ||
            marker.lmsOwnerId != event.lms?.ownerId ||
            eventChangedAt(event).isAfter(marker.deletedAt);
      }),
      resolve: resolve,
    );
  });

  Future<void> _queueDeletionRepair(String id) => _database.customStatement(
    'UPDATE sync_event_deletions SET pending = 1 WHERE id = ?',
    [id],
  );

  @override
  Future<void> mergeDeletionRecords(
    Iterable<EventDeletion> records,
  ) => _database.transaction(() async {
    for (final deletion in records) {
      final current = await findById(deletion.id);
      final old = await _database
          .customSelect(
            'SELECT deleted_at, lms_owner_id FROM sync_event_deletions WHERE id = ?',
            variables: [Variable.withString(deletion.id)],
          )
          .getSingleOrNull();
      final oldOwner = old?.readNullable<String>('lms_owner_id');
      final knownOwner = current?.lms?.ownerId ?? oldOwner;
      // Older clients can lose extension fields. Keep the known owner rather
      // than turning a scoped deletion into an account-independent marker.
      final owner = deletion.lmsOwnerId == null
          ? knownOwner
          : normalizeLmsOwner(deletion.lmsOwnerId!);
      if (knownOwner != null && owner != knownOwner) continue;
      if (current != null && current.lms == null && owner != null) continue;
      if (deletion.id.startsWith('lms:') && owner == null) continue;
      final oldDate = old == null
          ? null
          : DateTime.parse(old.read<String>('deleted_at'));
      if (oldDate == null ||
          oldDate.isBefore(deletion.deletedAt) ||
          oldDate.isAtSameMomentAs(deletion.deletedAt) && oldOwner != owner) {
        await _database.customStatement(
          'INSERT OR REPLACE INTO sync_event_deletions (id, deleted_at, pending, lms_owner_id) VALUES (?, ?, ?, ?)',
          [
            deletion.id,
            deletion.deletedAt.toUtc().toIso8601String(),
            deletion.pending ? 1 : 0,
            owner,
          ],
        );
      } else if (deletion.pending &&
          oldDate.isAtSameMomentAs(deletion.deletedAt)) {
        await _queueDeletionRepair(deletion.id);
      }
      final effectiveDate =
          oldDate != null && oldDate.isAfter(deletion.deletedAt)
          ? oldDate
          : deletion.deletedAt;
      if (current != null && !eventChangedAt(current).isAfter(effectiveDate)) {
        await hardDelete(current.id);
      }
    }
  });

  @override
  Future<void> compactDeletedEvents(DateTime now) =>
      _database.transaction(() async {
        final rows = await (_database.select(
          _database.eventRecords,
        )..where((table) => table.deletedAt.isNotNull())).get();
        for (final row in rows) {
          final event = row.toDomain();
          try {
            if (!canCompactDeletedEvent(event, now)) continue;
          } on Object {
            // Cleanup only: an end that cannot be worked out keeps the full
            // tombstone and must not stop the uploads that follow.
            continue;
          }
          await mergeDeletionRecords([
            EventDeletion(
              id: event.id,
              deletedAt: eventChangedAt(event),
              lmsOwnerId: event.lms?.ownerId,
            ),
          ]);
        }
      });

  @override
  Future<String?> cachedRemoteEventFile(
    String fileId,
    String md5Checksum,
  ) async {
    final row = await _database
        .customSelect(
          'SELECT body FROM sync_remote_event_files '
          'WHERE file_id = ? AND md5_checksum = ?',
          variables: [
            Variable.withString(fileId),
            Variable.withString(md5Checksum),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('body');
  }

  @override
  Future<void> cacheRemoteEventFile(
    String fileId,
    String md5Checksum,
    String body,
  ) => _database.customStatement(
    'INSERT OR REPLACE INTO sync_remote_event_files '
    '(file_id, md5_checksum, body) VALUES (?, ?, ?)',
    [fileId, md5Checksum, body],
  );

  @override
  Future<T> atomically<T>(Future<T> Function() action) =>
      _database.transaction(action);

  @override
  Future<Map<String, SeriesBase>> seriesBases(
    Iterable<String> ids,
    String account,
  ) async {
    final wanted = ids.toSet();
    // A backup asks for one event at a time, a restore for all of them.
    final few = wanted.length <= 100;
    final rows = await _database
        .customSelect(
          'SELECT id, changed_at, schedule FROM sync_series_bases '
          'WHERE account = ?'
          '${few ? ' AND id IN (${List.filled(wanted.length, '?').join(', ')})' : ''}',
          variables: [
            Variable.withString(account),
            if (few)
              for (final id in wanted) Variable.withString(id),
          ],
        )
        .get();
    final bases = <String, SeriesBase>{};
    for (final row in rows) {
      final id = row.read<String>('id');
      if (!wanted.contains(id)) continue;
      final changedAt = DateTime.tryParse(row.read<String>('changed_at'));
      EventSchedule? schedule;
      try {
        schedule = EventSchedule.tryFromJson(
          jsonDecode(row.read<String>('schedule')),
        );
      } on FormatException {
        // Without a base the versions merge as before.
      }
      if (changedAt != null && schedule != null) {
        bases[id] = (schedule: schedule, changedAt: changedAt);
      }
    }
    return bases;
  }

  @override
  Future<void> saveSeriesBases(
    Iterable<CalendarEvent> events,
    String account,
  ) => _database.transaction(() async {
    for (final event in events) {
      if (event.isDeleted || !event.recurrence.isRepeating) {
        await _database.customStatement(
          'DELETE FROM sync_series_bases WHERE id = ?',
          [event.id],
        );
        continue;
      }
      final stored = event.normalizeAllDayBounds();
      await _database.customStatement(
        'INSERT OR REPLACE INTO sync_series_bases '
        '(id, account, changed_at, schedule) VALUES (?, ?, ?, ?)',
        [
          stored.id,
          account,
          eventChangedAt(stored).toIso8601String(),
          jsonEncode(EventSchedule.of(stored).toJson()),
        ],
      );
    }
  });

  @override
  Future<void> addMissingSeriesBases(String account) =>
      _database.transaction(() async {
        final rows = await _database
            .customSelect(
              'SELECT id FROM event_records '
              "WHERE sync_status = 'synced' AND deleted_at IS NULL "
              "AND recurrence_frequency != 'none' "
              'AND id NOT IN (SELECT id FROM sync_series_bases '
              'WHERE account = ?)',
              variables: [Variable.withString(account)],
            )
            .get();
        for (final row in rows) {
          final event = await findById(row.read<String>('id'));
          if (event != null) await saveSeriesBases([event], account);
        }
      });

  @override
  Future<List<ContestedSplit>> contestedSplits(String account) async {
    final rows = await _database
        .customSelect(
          'SELECT * FROM sync_contested_splits WHERE account = ?',
          variables: [Variable.withString(account)],
        )
        .get();
    SeriesBase? version(QueryRow row, String side) {
      final schedule = EventSchedule.tryFromJson(
        jsonDecode(row.read<String>(side)),
      );
      final changedAt = DateTime.tryParse(row.read<String>('${side}_at'));
      return schedule == null || changedAt == null
          ? null
          : (schedule: schedule, changedAt: changedAt);
    }

    final splits = <ContestedSplit>[];
    for (final row in rows) {
      final ended = version(row, 'ended');
      final open = version(row, 'open');
      if (ended == null || open == null) continue;
      splits.add((
        seriesId: row.read<String>('series_id'),
        detachedId: row.read<String>('detached_id'),
        createdAt: DateTime.tryParse(
          row.readNullable<String>('created_at') ?? '',
        ),
        ended: ended,
        open: open,
      ));
    }
    return splits;
  }

  @override
  Future<void> saveContestedSplit(ContestedSplit split, String account) =>
      _database.customStatement(
        'INSERT OR REPLACE INTO sync_contested_splits '
        '(detached_id, series_id, account, created_at, '
        'ended, ended_at, open, open_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [
          split.detachedId,
          split.seriesId,
          account,
          split.createdAt?.toUtc().toIso8601String(),
          jsonEncode(split.ended.schedule.toJson()),
          split.ended.changedAt.toUtc().toIso8601String(),
          jsonEncode(split.open.schedule.toJson()),
          split.open.changedAt.toUtc().toIso8601String(),
        ],
      );

  @override
  Future<void> removeContestedSplit(String detachedId) =>
      _database.customStatement(
        'DELETE FROM sync_contested_splits WHERE detached_id = ?',
        [detachedId],
      );

  @override
  Future<void> requeueDeletions() =>
      _database.customStatement('UPDATE sync_event_deletions SET pending = 1');

  @override
  Future<void> markDeletionSynced(
    EventDeletion deletion,
  ) => _database.customStatement(
    'UPDATE sync_event_deletions SET pending = 0 WHERE id = ? AND deleted_at = ? AND lms_owner_id IS ?',
    [
      deletion.id,
      deletion.deletedAt.toUtc().toIso8601String(),
      deletion.lmsOwnerId == null
          ? null
          : normalizeLmsOwner(deletion.lmsOwnerId!),
    ],
  );

  // Persist the stable ID. The existing precision extension retains the label
  // for standalone reads; legacy label rows remain readable without migration.
  String _storedCategoryValue(CalendarEvent event) => event.category.id;

  EventRecordsCompanion _companion(CalendarEvent event) {
    return EventRecordsCompanion(
      id: Value(event.id),
      title: Value(event.title),
      memo: Value(event.memo),
      location: Value(event.location),
      url: Value(event.url),
      weather: Value(event.weather),
      lmsMetadata: Value(
        event.lms == null ? null : jsonEncode(event.lms!.toJson()),
      ),
      startAt: Value(event.startAt),
      endAt: Value(event.endAt),
      allDay: Value(event.allDay),
      category: Value(_storedCategoryValue(event)),
      colorValue: Value(event.colorValue),
      reminderMinutesBefore: Value(event.reminderMinutesBefore),
      reminderMinutesBeforeList: Value(
        jsonEncode(event.reminderMinutesBeforeList),
      ),
      recurrenceFrequency: Value(event.recurrence.frequency.name),
      recurrenceInterval: Value(event.recurrence.interval),
      recurrenceUntil: Value(event.recurrence.until),
      recurrenceCount: Value(event.recurrence.count),
      recurrenceAnchorDay: Value(event.recurrence.anchorDay),
      recurrenceDetails: Value(event.recurrence.detailsJson),
      recurrenceExcludedDates: Value(
        jsonEncode(
          event.recurrence.excludedDates
              .map((date) => DateTime(date.year, date.month, date.day))
              .map((date) => date.toIso8601String())
              .toList(),
        ),
      ),
      createdAt: Value(event.createdAt),
      updatedAt: Value(event.updatedAt),
      deletedAt: Value(event.deletedAt),
      syncTimestampDetails: Value(encodeSyncTimestamps(event)),
      deviceId: Value(event.deviceId),
      syncStatus: Value(event.syncStatus),
      showDday: Value(event.showDday),
      completed: Value(event.completed),
      alarmEnabled: Value(event.alarmEnabled),
      allDayAlarmMinutes: Value(event.allDayAlarmMinutes),
      alarmMinutesBefore: Value(event.alarmMinutesBefore),
      alarmCustomAt: Value(event.alarmCustomAt),
      alarmMinutesBeforeList: Value(
        event.hasMultipleAlarmTimes
            ? jsonEncode(event.alarmMinutesBeforeList)
            : null,
      ),
      alarmCustomAtList: Value(
        event.hasMultipleAlarmTimes
            ? jsonEncode(encodeAlarmCustomList(event.alarmCustomAtList))
            : null,
      ),
      showOvernightOnFollowingDays: Value(event.showOvernightOnFollowingDays),
    );
  }
}
