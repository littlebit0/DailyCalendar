import 'dart:io';

import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/migration/todo_database_migration_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' hide Database;

const _owner = 'a@example.com';

CalendarEvent _event(String id, {bool lms = false}) => CalendarEvent(
  id: id,
  title: id,
  startAt: DateTime(2026, 9, 17, 9),
  endAt: DateTime(2026, 9, 17, 10),
  allDay: false,
  colorValue: 0xff2563eb,
  category: EventCategory.basic,
  createdAt: DateTime.utc(2026, 9, 1),
  updatedAt: DateTime.utc(2026, 9, 1),
  syncStatus: 'pending',
  lms: !lms
      ? null
      : LmsEventMetadata(
          schoolId: 'school',
          ownerId: _owner,
          lmsUserId: 'user',
          courseId: 'course',
          courseTitle: '강좌',
          activityType: 'assignment',
          activityId: id,
          sourceUrl: 'https://lms.example.com/mod/assign/view.php?id=1',
        ),
);

/// #1549: one event whose stored LMS details cannot be read.
void main() {
  final from = DateTime(2026, 9, 14), to = DateTime(2026, 9, 21);

  for (final damaged in ['x', '{}', '[1', '{"byDay":3}']) {
    test(
      '"$damaged" hides only its own event and the update finishes',
      () async {
        final directory = await Directory.systemTemp.createTemp('daily-lms-');
        addTearDown(() => directory.delete(recursive: true));
        final file = File('${directory.path}/daily.sqlite');
        final database = AppDatabase.forTesting(NativeDatabase(file));
        final events = DriftEventRepository(database);
        await events.saveAllAtomically([
          _event('mine'),
          _event('lms:good', lms: true),
          _event('lms:damaged', lms: true),
        ]);
        await database.customStatement(
          'UPDATE event_records SET lms_metadata = ? WHERE id = ?',
          [damaged, 'lms:damaged'],
        );

        Future<void> readable(DriftEventRepository events) async {
          for (final read in [
            await events.eventsInRange(from, to),
            await events.watchEventsInRange(from, to).first,
            await events.allEventsForSync(),
            await events.pendingSyncEvents(),
          ]) {
            expect(read, hasLength(3));
            expect(
              {
                for (final event in read)
                  if (event.isVisibleToOwner(_owner)) event.id,
              },
              {'mine', 'lms:good'},
            );
          }
        }

        await readable(events);
        await database.close();

        final raw = sqlite3.open(file.path);
        raw.execute(
          'PRAGMA user_version = ${AppDatabase.currentSchemaVersion - 1}',
        );
        raw.close();
        final service = TodoDatabaseMigrationService(
          databaseFile: () async => file,
          hasLinkedGoogleAccount: () => false,
          loadRemoteEvents: () async => [],
          backupMigratedEvents: () async {},
        );
        addTearDown(service.dispose);
        expect((await service.migrateIfNeeded()).migrated, isTrue);

        final updated = AppDatabase.forTesting(NativeDatabase(file));
        addTearDown(updated.close);
        final repository = DriftEventRepository(updated);
        await readable(repository);
        await repository.delete('lms:damaged');
        expect((await repository.findById('lms:damaged'))!.isDeleted, isTrue);
      },
    );
  }
}
