import 'dart:convert';

import 'package:daily/core/calendar/event_display_filter.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/sync/sync_version.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

// #1534: Siri writes `category` as an id. The app must read the same category.
void main() {
  const imported = EventCategory(
    id: 'import_0123456789abcdef',
    label: '가족 캘린더',
    colorValue: 0xff112233,
  );
  const academic = EventCategory(
    id: 'academic_korea-sejong',
    label: '학사일정',
    colorValue: 0xff445566,
  );
  const custom = EventCategory(
    id: 'custom_42',
    label: '동아리',
    colorValue: 0xff778899,
  );
  const renamedBasic = EventCategory(
    id: 'basic',
    label: '내 일정',
    colorValue: 0xff2563eb,
  );
  const all = [imported, academic, custom, renamedBasic];
  final day = DateTime(2026, 12, 25);

  late AppDatabase database;
  late DriftEventRepository repository;
  late List<EventCategory> saved;
  setUp(() {
    saved = all;
    database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    repository = DriftEventRepository(database, savedCategories: () => saved);
  });

  CalendarEvent event(String id, EventCategory category) => CalendarEvent(
    id: id,
    title: id,
    startAt: DateTime(2026, 12, 25, 9),
    endAt: DateTime(2026, 12, 25, 10),
    allDay: false,
    category: category,
    colorValue: category.colorValue,
    createdAt: day,
    updatedAt: day,
    deviceId: 'siri',
  );

  /// The row as Siri leaves it: only the id, with or without the identity.
  Future<void> siriRow(EventCategory category, {bool identity = false}) async {
    await repository.save(event(category.id, category));
    await database.customStatement(
      'UPDATE event_records SET category = ?, sync_timestamp_details = ? '
      'WHERE id = ?',
      [
        category.id,
        identity ? jsonEncode({'categoryIdentity': category.toJson()}) : null,
        category.id,
      ],
    );
  }

  /// The category an older version read, and saved back after an upload.
  EventCategory misread(EventCategory category) => EventCategory(
    id: EventCategory.misreadId(category.id),
    label: category.id,
    colorValue: category.colorValue,
  );

  void expectCategory(CalendarEvent event, EventCategory category) {
    expect(
      (event.category.id, event.category.label, event.colorValue),
      (category.id, category.label, category.colorValue),
    );
  }

  for (final identity in [true, false]) {
    test('a Siri row ${identity ? 'with' : 'without'} its category identity '
        'keeps the id and name, also after an upload and completion', () async {
      for (final category in all) {
        await siriRow(category, identity: identity);
        expectCategory((await repository.findById(category.id))!, category);
      }
      for (final read in [
        await repository.pendingSyncEvents(),
        await repository.allEventsForSync(),
        await repository.eventsInRange(day, day.add(const Duration(days: 1))),
      ]) {
        expect(read, isNotEmpty);
        for (final event in read) {
          expectCategory(event, all.singleWhere((c) => c.id == event.id));
        }
      }
      for (final event in await repository.allEventsForSync()) {
        await repository.save(
          event.copyWith(completed: true, syncStatus: 'synced'),
        );
        expectCategory(
          (await repository.findById(event.id))!,
          all.singleWhere((c) => c.id == event.id),
        );
      }
    });
  }

  test('the calendar hides the event with its category and finds it by '
      'the category name', () async {
    await siriRow(imported);
    final events = await repository.eventsInRange(
      day,
      day.add(const Duration(days: 1)),
    );
    final settings = AppSettings(categories: all);
    expect(filterVisibleCalendarEvents(events, settings, '가족'), hasLength(1));
    expect(
      filterVisibleCalendarEvents(
        events,
        settings.copyWith(hiddenCategoryIds: [imported.id]),
        '',
      ),
      isEmpty,
    );
  });

  test(
    'a misread event returns to its category only when that exists',
    () async {
      await repository.save(event('misread', misread(imported)));
      expectCategory((await repository.findById('misread'))!, imported);
      // Sync still compares what is stored, so an unchanged event stays settled.
      expect(
        canonicalSyncJson(
          eventVersionValues((await repository.allEventsForSync()).single),
        ),
        canonicalSyncJson(
          eventVersionValues(event('misread', misread(imported))),
        ),
      );
      saved = const [custom, renamedBasic];
      expectCategory(
        (await repository.findById('misread'))!,
        misread(imported),
      );
    },
  );

  test(
    'deleting or replacing a category includes its misread events',
    () async {
      await repository.save(event('misread', misread(imported)));
      // Another category that happens to have the same generated id.
      await repository.save(
        event('other', misread(imported).copyWith(label: '다른 분류')),
      );
      expect((await repository.eventsInCategory(imported)).map((e) => e.id), [
        'misread',
      ]);
      final moved = await repository.updateCategoryReferences(
        previous: imported,
        updated: custom,
        updatedAt: day.add(const Duration(hours: 1)),
      );
      expect(moved.map((e) => e.id), ['misread']);
      expectCategory((await repository.findById('misread'))!, custom);

      await repository.save(event('again', misread(academic)));
      final deleted = await repository.deleteEventsInCategory(
        academic,
        ids: {'again', 'other'},
        deletable: (_) => true,
        deletedAt: day.add(const Duration(hours: 2)),
      );
      expect(deleted.map((e) => e.id), ['again']);
    },
  );
}
