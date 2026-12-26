import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_deletion.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

/// #1339: uploading many events must not read every deletion record again for
/// each of them.
void main() {
  CalendarEvent event(int number) => CalendarEvent(
    id: 'event-$number',
    title: 'event $number',
    startAt: DateTime(2026, 12, 1, 9),
    endAt: DateTime(2026, 12, 1, 10),
    allDay: false,
    colorValue: 0xff2563eb,
    category: EventCategory.basic,
    recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
    createdAt: DateTime.utc(2026, 12),
    updatedAt: DateTime.utc(2026, 12),
    syncStatus: 'pending',
  );

  Future<({int created, int edited})> readsFor(int count) async {
    final reads = _DeletionReads();
    final drive = FakeAppDataDrive();
    final device = await SyncDevice.create(
      'phone',
      drive,
      executor: NativeDatabase.memory().interceptWith(reads),
    );
    await device.repository.mergeDeletionRecords([
      for (var i = 0; i < 5; i++)
        EventDeletion(id: 'gone-$i', deletedAt: DateTime.utc(2026, 11)),
    ]);
    await device.repository.saveAllAtomically([
      for (var i = 0; i < count; i++) event(i),
    ]);
    reads.all = 0;
    await device.service.syncPendingChangesNow();
    final created = reads.all;

    // A series that ends earlier also looks for its next occurrence.
    for (var i = 0; i < count; i++) {
      await device.endAfter('event-$i', DateTime(2026, 12, 15));
    }
    reads.all = 0;
    await device.service.syncPendingChangesNow();
    expect(await device.service.hasPendingChanges(), isFalse);
    expect(drive.names, {
      for (var i = 0; i < 5; i++) eventDriveFile('gone-$i'),
      for (var i = 0; i < count; i++) eventDriveFile('event-$i'),
    });
    return (created: created, edited: reads.all);
  }

  test('the number of full reads does not grow with the events', () async {
    final few = await readsFor(2);
    expect(few.created, greaterThan(0));
    expect(
      await readsFor(GoogleDriveSyncService.defaultDriveConcurrency * 3),
      few,
    );
  });

  test('records are found by ID, also for more IDs than one query', () async {
    final device = await SyncDevice.create('phone', FakeAppDataDrive());
    final repository = device.repository;
    await repository.mergeDeletionRecords([
      for (var i = 0; i < 150; i++)
        EventDeletion(
          id: 'gone-$i',
          deletedAt: DateTime.utc(2026, 11),
          pending: i.isEven,
        ),
    ]);
    Future<Set<String>> found(Set<String> ids, {bool pendingOnly = false}) =>
        repository
            .deletionRecords(ids: ids, pendingOnly: pendingOnly)
            .then((records) => {for (final record in records) record.id});

    expect(await found({}), isEmpty);
    expect(await found({'gone-1', 'gone-2', 'other'}), {'gone-1', 'gone-2'});
    expect(await found({'gone-1', 'gone-2'}, pendingOnly: true), {'gone-2'});
    final many = {for (var i = 0; i < 120; i++) 'gone-$i'};
    expect(await found(many), many);
    expect(await found(many, pendingOnly: true), hasLength(60));
  });
}

/// Counts the queries that return every deletion record.
class _DeletionReads extends QueryInterceptor {
  var all = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.contains('FROM sync_event_deletions') &&
        !statement.contains('WHERE')) {
      all++;
    }
    return super.runSelect(executor, statement, args);
  }
}
