import 'dart:async';
import 'dart:convert';

import 'package:daily/core/academic/academic_calendar_service.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/academic/academic_source.dart';
import 'package:daily/core/academic/academic_source_registry.dart';
import 'package:daily/core/academic/academic_store.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_deletion.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/settings/presentation/academic_calendar_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/native.dart';

AcademicEvent remote({
  String id = '766720',
  String title = '수강신청 정정',
  int day = 1,
  int end = 8,
}) => AcademicEvent(
  sourceId: id,
  title: title,
  start: DateTime(2026, 9, day),
  end: DateTime(2026, 9, end),
  url:
      'https://www.smu.ac.kr/ko/life/academicCalendar.do?mode=view&articleNo=$id&boardNo=85',
);

class Source implements AcademicSource {
  @override
  String get id => 'smu';
  @override
  String get name => '상명대학교';
  @override
  Uri get website =>
      Uri.parse('https://www.smu.ac.kr/ko/life/academicCalendar.do');
  List<AcademicEvent> events = [remote()];
  int requests = 0;
  final years = <int>[];
  Future<List<AcademicEvent>> Function()? answer;
  @override
  Future<List<AcademicEvent>> fetch(int year) async {
    requests++;
    years.add(year);
    return answer == null ? events : await answer!();
  }

  @override
  void close() {}
}

class SupplementedSource extends Source implements SupplementedAcademicSource {
  @override
  bool supplementMissing = false;
}

class Repository implements EventRepository, EventSyncMaintenance {
  final events = <String, CalendarEvent>{};
  final ledger = <EventDeletion>[];
  @override
  Future<List<EventRestoreMutation>> mergeUndeletedEventsAtomically(
    Iterable<CalendarEvent> events, {
    required RestoredEventResolver resolve,
    required Set<String> skipped,
  }) {
    final removed = {
      for (final event in events)
        if (!this.events.containsKey(event.id) &&
            ledger.any((record) => record.id == event.id))
          event.id,
    };
    skipped.addAll(removed);
    return mergeRestoredEventsAtomically(
      events.where((event) => !removed.contains(event.id)),
      resolve: resolve,
    );
  }

  @override
  Future<void> requeueDeletions() async {}

  @override
  Future<List<EventDeletion>> deletionRecords({
    bool pendingOnly = false,
    Set<String>? ids,
  }) async => ledger;
  Set<String> fail = {};
  bool failCategoryUpdate = false;
  @override
  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    if (failCategoryUpdate) throw StateError('category write failed');
    final affected = [
      for (final event in events.values)
        if (!event.isDeleted &&
            (event.category.id == previous.id ||
                (matchLegacyLabel && event.category.label == previous.label)))
          event.copyWith(
            category: updated,
            colorValue: updated.colorValue,
            updatedAt: updatedAt,
            syncStatus: 'pending',
          ),
    ];
    for (final event in affected) {
      events[event.id] = event;
    }
    return affected;
  }

  @override
  Future<CalendarEvent?> findById(String id) async => events[id];
  @override
  Future<void> save(CalendarEvent event) async {
    if (fail.contains(event.id)) throw StateError('disk failure');
    events[event.id] = event;
  }

  /// Runs just before a merge reads its rows, like an editor save that
  /// finished while the import was still preparing.
  void Function()? beforeMerge;
  void Function()? afterDelete;
  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async {
    beforeMerge?.call();
    final mutations = <EventRestoreMutation>[];
    for (final remote in remoteEvents.toList()) {
      final previous = events[remote.id];
      final current = resolve(previous, remote.normalizeAllDayBounds());
      if (identical(previous, current)) continue;
      if (fail.contains(current.id)) throw StateError('disk failure');
      events[current.id] = current;
      mutations.add(EventRestoreMutation(previous: previous, current: current));
    }
    return mutations;
  }

  @override
  Future<void> delete(String id, {void Function()? beforeWrite}) async {
    events[id] = events[id]!.copyWith(deletedAt: DateTime(2026, 9, 16));
    afterDelete?.call();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Notifications implements NotificationService {
  /// Fails the next reminder cancellation, after the row was tombstoned.
  bool failNextCancel = false;
  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {}
  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {
    if (failNextCancel) {
      failNextCancel = false;
      throw StateError('reminder cancel failed');
    }
    cancelled.add(eventId);
  }

  final cancelled = <String>[];
  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Store whose writes can be made to fail like a full or locked device.
class FailingStore extends AcademicStore {
  FailingStore(super.preferences);
  bool failSave = false;
  @override
  Future<void> save(
    Map<String, AcademicSubscription> subscriptions,
    int expectedGeneration,
  ) {
    if (failSave) throw StateError('Academic settings write failed');
    return super.save(subscriptions, expectedGeneration);
  }
}

class Sync implements SyncService {
  final uploaded = <String>[];
  final deleted = <String>[];
  int settingsBackups = 0;
  Object? settingsBackupError;
  @override
  Future<void> queueSettingsBackup() async {
    settingsBackups++;
    if (settingsBackupError != null) throw settingsBackupError!;
  }

  @override
  Future<void> queueEventUpsert(CalendarEvent event) async {
    uploaded.add(event.id);
  }

  @override
  Future<void> queueEventDelete(String eventId) async {
    deleted.add(eventId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsRepository settings;
  late Source source;
  late Repository repository;
  late Sync sync;
  late AcademicCalendarService service;
  late DateTime now;
  late EventCommandService commands;
  late Notifications notifications;
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'academicProfile.v1': jsonEncode(
        const AcademicProfile(
          universityId: 'academyinfo:0000117',
          universityName: '상명대학교',
          schoolKind: 'fourYear',
          campus: '서울캠퍼스',
        ).toJson(),
      ),
    });
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    source = Source();
    repository = Repository();
    sync = Sync();
    now = DateTime(2026, 9, 16);
    notifications = Notifications();
    commands = EventCommandService(
      repository: repository,
      settingsRepository: settings,
      notificationService: notifications,
      syncService: sync,
    );
    service = AcademicCalendarService(
      sources: [source],
      store: settings.academicStore,
      settings: settings,
      repository: repository,
      commands: commands,
      sync: sync,
      now: () => now,
    );
  });
  tearDown(() => service.dispose());
  Future<void> importAll() async {
    final preview = await service.preview(source, 2026);
    await service.importSelection(
      preview,
      preview.events.map((e) => e.sourceId).toSet(),
    );
  }

  group('a school year imported ahead of time (#1469)', () {
    Future<void> importYear(int year) async {
      final preview = await service.preview(source, year);
      await service.importSelection(
        preview,
        preview.events.map((e) => e.sourceId).toSet(),
      );
      source.years.clear();
    }

    Future<List<int>> refreshOn(List<DateTime> days) async {
      for (final day in days) {
        now = day;
        await service.refreshIfDue();
      }
      return source.years;
    }

    test('keeps next year until it has passed, then follows', () async {
      now = DateTime(2026, 12, 20);
      await importYear(2027);
      expect(
        await refreshOn([
          DateTime(2026, 12, 21),
          DateTime(2027, 1, 2),
          DateTime(2028, 1, 2),
          DateTime(2029, 1, 2),
        ]),
        [2027, 2027, 2028, 2029],
      );
    });

    test('pinned by an older version follows once that year passed', () async {
      now = DateTime(2026, 12, 20);
      await importYear(2027);
      service.subscriptions['smu']!.followCurrentYear = false;
      expect(await refreshOn([DateTime(2027, 12, 31), DateTime(2028, 1, 1)]), [
        2027,
        2028,
      ]);
      expect(settings.academicStore.load()['smu']!.followCurrentYear, isTrue);
    });

    test('a past year chosen on purpose stays', () async {
      await importYear(2025);
      expect(await refreshOn([DateTime(2026, 9, 17), DateTime(2027, 1, 2)]), [
        2025,
        2025,
      ]);
    });

    test('a failed refresh in the new year keeps the events', () async {
      now = DateTime(2026, 12, 20);
      await importYear(2027);
      final before = Map.of(repository.events);
      source.answer = () async => throw const FormatException('unpublished');
      expect(await refreshOn([DateTime(2028, 1, 2)]), [2028]);
      expect(repository.events, before);
      expect(service.subscriptions['smu']!.failed, isTrue);
    });
  });

  test('a required update found during an import writes no event', () async {
    var blocked = false;
    final local = AcademicCalendarService(
      sources: [source],
      store: settings.academicStore,
      settings: settings,
      repository: repository,
      commands: commands,
      sync: sync,
      now: () => now,
      blocked: () => blocked,
    );
    addTearDown(local.dispose);
    final preview = await local.preview(source, 2026);
    blocked = true;
    await expectLater(
      local.importSelection(
        preview,
        preview.events.map((e) => e.sourceId).toSet(),
      ),
      throwsStateError,
    );
    expect(repository.events, isEmpty);
    expect(local.unavailable, isFalse);
  });

  test('a failed import is stored as failed', () async {
    sync.settingsBackupError = StateError('backup queue unavailable');
    final preview = await service.preview(source, 2026);
    await expectLater(
      service.importSelection(
        preview,
        preview.events.map((e) => e.sourceId).toSet(),
      ),
      throwsStateError,
    );
    expect(service.subscriptions['smu']!.failed, isTrue);
    expect(settings.academicStore.load()['smu']!.failed, isTrue);
  });

  test('rows saved before a required update keep their baselines', () async {
    var blocked = false;
    var merges = 0;
    repository.beforeMerge = () {
      if (++merges == 2) blocked = true;
    };
    final local = AcademicCalendarService(
      sources: [source],
      store: settings.academicStore,
      settings: settings,
      repository: repository,
      commands: commands,
      sync: sync,
      now: () => now,
      blocked: () => blocked,
    );
    addTearDown(local.dispose);
    source.events = [
      remote(id: 'first', title: '첫 일정', day: 1, end: 2),
      remote(id: 'second', title: '둘째 일정', day: 3, end: 4),
    ];
    final preview = await local.preview(source, 2026);
    await local.importSelection(
      preview,
      preview.events.map((e) => e.sourceId).toSet(),
    );
    expect(repository.events.values.map((e) => e.title), ['첫 일정']);
    expect(local.result?.failed, 1);

    // After the update the school corrects the saved row: it follows the
    // school instead of reading as a user edit, and nothing is duplicated.
    blocked = false;
    repository.beforeMerge = null;
    source.events = [
      remote(id: 'first', title: '첫 일정 정정', day: 5, end: 6),
      remote(id: 'second', title: '둘째 일정', day: 3, end: 4),
    ];
    await local.refresh('smu');
    expect(repository.events.values.map((e) => e.title).toSet(), {
      '첫 일정 정정',
      '둘째 일정',
    });
    expect(repository.events, hasLength(2));
  });

  test('deletions finished before a required update stay recorded', () async {
    source.events = [
      remote(id: 'first', title: '첫 일정', day: 1, end: 2),
      remote(id: 'second', title: '둘째 일정', day: 3, end: 4),
    ];
    await importAll();
    var blocked = false;
    repository.afterDelete = () => blocked = true;
    final local = AcademicCalendarService(
      sources: [source],
      store: settings.academicStore,
      settings: settings,
      repository: repository,
      commands: EventCommandService(
        repository: repository,
        settingsRepository: settings,
        notificationService: Notifications(),
        syncService: sync,
        blocked: () => blocked,
      ),
      sync: sync,
      now: () => now,
      blocked: () => blocked,
    );
    addTearDown(local.dispose);
    await expectLater(local.removeImported('smu'), throwsStateError);
    expect(repository.events.values.where((e) => e.isDeleted), hasLength(1));
    expect(settings.academicStore.load()['smu']!.pendingRemovals, hasLength(1));
  });

  test(
    'initial color persists on import and existing color wins on refresh',
    () async {
      final preview = await service.preview(source, 2026);
      await service.importSelection(preview, {
        '766720',
      }, colorValue: 0xff123456);
      expect(repository.events.values.single.colorValue, 0xff123456);
      expect(settings.load().categories.last.colorValue, 0xff123456);
      expect(sync.settingsBackups, 1);
      await service.importSelection(preview, {
        '766720',
      }, colorValue: 0xffabcdef);
      await service.refresh('smu');
      expect(settings.load().categories.last.colorValue, 0xff123456);
      expect(repository.events.values.single.colorValue, 0xff123456);
    },
  );

  test(
    'repeated color changes update events, settings and sync without duplicating categories',
    () async {
      await importAll();
      final id = repository.events.keys.single;
      repository.events[id] = repository.events[id]!.copyWith(
        completed: true,
        memo: 'keep',
      );
      final before = settings.load();
      await settings.save(
        before.copyWith(
          showLunarDates: false,
          hiddenCategoryIds: [AcademicCalendarService.categoryId('smu')],
        ),
        changedFrom: before,
      );
      final original = repository.events[id]!;
      for (final color in [0xff10b981, 0xffab1267, 0xff2563eb]) {
        await service.setCategoryColor('smu', color);
        final event = repository.events[id]!;
        expect(event.colorValue, color);
        expect(event.category.colorValue, color);
        expect(event.completed, isTrue);
        expect(event.memo, 'keep');
        expect(event.startAt, original.startAt);
        expect(event.endAt, original.endAt);
        expect(settings.load().categories.last.colorValue, color);
      }
      expect(settings.load().categories, hasLength(before.categories.length));
      expect(settings.load().hiddenCategoryIds, [
        AcademicCalendarService.categoryId('smu'),
      ]);
      expect(settings.load().showLunarDates, isFalse);
      expect(sync.uploaded.where((event) => event == id), hasLength(4));
      expect(sync.settingsBackups, 4);
    },
  );

  test(
    'failed color propagation reports failure and allows same-color retry',
    () async {
      await importAll();
      repository.failCategoryUpdate = true;
      await expectLater(
        service.setCategoryColor('smu', 0xff123456),
        throwsStateError,
      );
      expect(service.unavailable, isTrue);
      // The setting rolls back with the unchanged event rows.
      expect(
        settings
            .load()
            .categories
            .singleWhere(
              (c) => c.id == AcademicCalendarService.categoryId('smu'),
            )
            .colorValue,
        isNot(0xff123456),
      );
      repository.failCategoryUpdate = false;
      await service.setCategoryColor('smu', 0xff123456);
      expect(service.unavailable, isFalse);
      expect(repository.events.values.single.colorValue, 0xff123456);
    },
  );

  test(
    'refresh keeps an edit or deletion saved while the import ran',
    () async {
      await importAll();
      final id = repository.events.keys.single;
      source.events = [remote(day: 3, end: 10)];

      repository.beforeMerge = () {
        repository.events[id] = repository.events[id]!.copyWith(
          memo: 'saved during refresh',
          completed: true,
        );
        repository.beforeMerge = null;
      };
      await service.refresh('smu');
      var event = repository.events[id]!;
      expect(event.memo, 'saved during refresh');
      expect(event.completed, isTrue);
      expect(event.startAt, DateTime(2026, 9, 3), reason: 'source fix applies');

      source.events = [remote(day: 5, end: 12)];
      repository.beforeMerge = () {
        repository.events[id] = repository.events[id]!.copyWith(
          title: 'my title',
        );
        repository.beforeMerge = null;
      };
      await service.refresh('smu');
      event = repository.events[id]!;
      expect(event.title, 'my title');
      expect(event.startAt, DateTime(2026, 9, 3), reason: 'user edit wins');

      repository.beforeMerge = () {
        repository.events[id] = repository.events[id]!.copyWith(
          deletedAt: DateTime(2026, 9, 17),
        );
        repository.beforeMerge = null;
      };
      source.events = [remote(day: 7, end: 14)];
      await service.refresh('smu');
      expect(repository.events[id]!.isDeleted, isTrue);
    },
  );

  test(
    'a shifted same-title feed never moves personal state to another date',
    () async {
      AcademicEvent term(String id, int month) => AcademicEvent(
        sourceId: id,
        title: '수강신청',
        start: DateTime(2026, month, 1),
        end: DateTime(2026, month, 8),
        url: 'https://example.test/$id',
      );
      source.events = [term('t:0', 3), term('t:1', 9)];
      await importAll();
      final september = repository.events.values.singleWhere(
        (event) => event.startAt.month == 9,
      );
      repository.events[september.id] = september.copyWith(
        memo: 'september memo',
        completed: true,
      );
      // June is inserted before September, shifting September to t:2.
      source.events = [term('t:0', 3), term('t:1', 6), term('t:2', 9)];
      await service.refresh('smu');
      final kept = repository.events[september.id]!;
      expect(kept.startAt.month, 9);
      expect(kept.memo, 'september memo');
      expect(kept.completed, isTrue);
    },
  );

  test(
    'changing a missing category cannot create a subscription or import events',
    () async {
      await expectLater(
        service.setCategoryColor('smu', 0xff123456),
        throwsStateError,
      );
      expect(service.subscriptions, isEmpty);
      expect(repository.events, isEmpty);
      expect(settings.load().categories, hasLength(2));
    },
  );

  test(
    'SQLite category colors survive reads and refresh while unrelated events stay intact',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = DriftEventRepository(db);
      var widgetRefreshes = 0;
      final realService = AcademicCalendarService(
        sources: [source],
        store: settings.academicStore,
        settings: settings,
        repository: repo,
        sync: sync,
        commands: EventCommandService(
          repository: repo,
          settingsRepository: settings,
          notificationService: Notifications(),
          syncService: sync,
          onEventsChanged: () async {
            widgetRefreshes++;
          },
        ),
      );
      addTearDown(realService.dispose);
      final preview = await realService.preview(source, 2026);
      await realService.importSelection(preview, {
        '766720',
      }, colorValue: 0xff123456);
      final id = remote().dailyId('smu');
      final imported = (await repo.findById(id))!;
      await repo.save(imported.copyWith(completed: true, memo: 'private note'));
      await repo.save(
        imported.copyWith(
          id: 'personal',
          category: EventCategory.basic,
          colorValue: 0xfffedcba,
        ),
      );
      for (final color in [0xffab1234, 0xff104872]) {
        await realService.setCategoryColor('smu', color);
        await realService.refresh('smu');
        final event = (await repo.findById(id))!;
        expect(event.colorValue, color);
        expect(event.category.colorValue, color);
        expect(event.completed, isTrue);
        expect(event.memo, 'private note');
        expect(event.startAt, imported.startAt);
        expect((await repo.findById('personal'))!.colorValue, 0xfffedcba);
      }
      expect(widgetRefreshes, greaterThanOrEqualTo(3));
      expect(sync.uploaded.where((e) => e == id), hasLength(3));
    },
  );

  test(
    'academic color change leaves same-named legacy personal rows alone',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = DriftEventRepository(db);
      final commands = EventCommandService(
        repository: repo,
        settingsRepository: settings,
        notificationService: Notifications(),
        syncService: sync,
      );
      final realService = AcademicCalendarService(
        sources: [source],
        store: settings.academicStore,
        settings: settings,
        repository: repo,
        sync: sync,
        commands: commands,
      );
      addTearDown(realService.dispose);
      final preview = await realService.preview(source, 2026);
      await realService.importSelection(preview, {
        '766720',
      }, colorValue: 0xff123456);
      final id = remote().dailyId('smu');
      final imported = (await repo.findById(id))!;
      const personal = EventCategory(
        id: 'personal-smu',
        label: '상명대학교',
        colorValue: 0xfffedcba,
      );
      expect(personal.label, imported.category.label);
      await repo.save(
        imported.copyWith(
          id: 'legacy-personal',
          category: personal,
          colorValue: personal.colorValue,
        ),
      );
      await repo.markSynced('legacy-personal');
      // Old rows stored the display label instead of the category ID.
      await db.customStatement(
        'UPDATE event_records SET category = ? WHERE id = ?',
        [personal.label, 'legacy-personal'],
      );
      final before = (await repo.findById('legacy-personal'))!;
      sync.uploaded.clear();

      await realService.setCategoryColor('smu', 0xffab1234);

      expect((await repo.findById(id))!.colorValue, 0xffab1234);
      final after = (await repo.findById('legacy-personal'))!;
      expect(after.category.id, before.category.id);
      expect(after.category.id, isNot(imported.category.id));
      expect(after.colorValue, personal.colorValue);
      expect(after.syncStatus, before.syncStatus);
      expect(sync.uploaded, [id]);

      // The general category editor still migrates legacy label rows.
      final recolored = personal.copyWith(colorValue: 0xff00ff00);
      await commands.updateCategoryUsage(
        previous: personal,
        updated: recolored,
      );
      final migrated = (await repo.findById('legacy-personal'))!;
      expect(migrated.category.id, personal.id);
      expect(migrated.colorValue, 0xff00ff00);
      expect(migrated.syncStatus, 'pending');
    },
  );

  test(
    'preview is read-only; import creates named category and queues v2 event uploads',
    () async {
      final preview = await service.preview(source, 2026);
      expect(repository.events, isEmpty);
      expect(service.subscriptions, isEmpty);
      await service.importSelection(preview, {'766720'});
      expect(repository.events, hasLength(1));
      final event = repository.events.values.single;
      expect(event.category.label, '상명대학교');
      expect(event.allDay, isTrue);
      expect(event.endAt, DateTime(2026, 9, 8));
      expect(sync.uploaded, [event.id]);
      expect(service.result!.added, 1);
    },
  );
  test(
    're-import and refresh are idempotent; source date/title changes update same ID',
    () async {
      await importAll();
      await importAll();
      await service.refresh('smu');
      expect(repository.events, hasLength(1));
      expect(sync.uploaded, hasLength(1));
      final before = repository.events.values.single;
      source.events = [remote(title: '변경됨', day: 3)];
      await service.refresh('smu');
      final after = repository.events[before.id]!;
      expect(after.title, '변경됨');
      expect(after.startAt.day, 3);
      expect(after.createdAt, before.createdAt);
      expect(service.result!.updated, 1);
    },
  );
  test(
    'completion, notes, alarms, category colors survive source updates',
    () async {
      await importAll();
      final before = repository.events.values.single;
      repository.events[before.id] = before.copyWith(
        completed: true,
        memo: 'my notes',
        colorValue: 0xff884422,
        alarmEnabled: true,
        reminderMinutesBeforeList: [10],
      );
      source.events = [remote(day: 2)];
      await service.refresh('smu');
      final after = repository.events[before.id]!;
      expect(after.completed, isTrue);
      expect(after.memo, 'my notes');
      expect(after.colorValue, 0xff884422);
      expect(after.alarmEnabled, isTrue);
      expect(after.reminderMinutesBeforeList, [10]);
      expect(after.startAt.day, 2);
    },
  );
  test(
    'user-controlled date/title and tombstones are never overwritten or resurrected',
    () async {
      await importAll();
      final id = repository.events.keys.single;
      repository.events[id] = repository.events[id]!.copyWith(title: 'mine');
      source.events = [remote(day: 2)];
      await service.refresh('smu');
      expect(repository.events[id]!.title, 'mine');
      expect(repository.events[id]!.startAt.day, 1);
      expect(service.result!.preserved, 1);
      await repository.delete(id);
      await importAll();
      expect(repository.events[id]!.isDeleted, isTrue);
      expect(repository.events, hasLength(1));
    },
  );
  test(
    'another device without baselines adopts matching records but preserves differences',
    () async {
      await importAll();
      final id = repository.events.keys.single;
      await settings.academicStore.clear();
      source.events = [remote(day: 4)];
      await importAll();
      expect(repository.events[id]!.startAt.day, 1);
      expect(service.result!.preserved, 1);
    },
  );
  test(
    'failed source and missing source records preserve events and last success',
    () async {
      await importAll();
      final last = service.subscriptions['smu']!.lastSuccess;
      now = now.add(const Duration(days: 2));
      source.answer = () => Future.error(StateError('offline'));
      await service.refreshIfDue();
      expect(repository.events, hasLength(1));
      expect(service.subscriptions['smu']!.failed, isTrue);
      expect(service.subscriptions['smu']!.lastSuccess, last);
      source.answer = null;
      source.events = [remote(id: 'new', title: '신규 일정')];
      await service.refresh('smu');
      expect(repository.events, hasLength(2));
    },
  );
  test(
    'automatic checks throttle success and failure, and follow year rollover',
    () async {
      await service.refreshIfDue();
      expect(source.requests, 0);
      await importAll();
      final first = source.requests;
      await service.refreshIfDue();
      expect(source.requests, first);
      now = now.add(const Duration(days: 1));
      await service.refreshIfDue();
      expect(source.requests, first + 1);
      now = DateTime(2027, 1, 1);
      await service.refreshIfDue();
      expect(source.years.last, 2027);
      source.answer = () => Future.error(StateError('offline'));
      now = now.add(const Duration(days: 1));
      await service.refreshIfDue();
      final failed = source.requests;
      await service.refreshIfDue();
      expect(source.requests, failed);
    },
  );
  test(
    'automatic checks run once per local date, not per 24 hours, and ignore future stamps',
    () async {
      now = DateTime(2026, 9, 16, 10);
      await importAll();
      final first = source.requests;
      // The next date at an earlier hour is under 24 hours later (as across DST).
      now = DateTime(2026, 9, 17, 9, 30);
      await service.refreshIfDue();
      expect(source.requests, first + 1);
      await service.refreshIfDue();
      expect(source.requests, first + 1);
      // A clock correction leaves the last attempt in the future.
      now = DateTime(2026, 9, 16, 8);
      await service.refreshIfDue();
      expect(source.requests, first + 2);
    },
  );
  test(
    'occurrence IDs do not depend on feed order for equal title and start',
    () {
      final a = (
        title: '보강',
        start: DateTime(2026, 9, 1),
        last: DateTime(2026, 9, 2),
      );
      final b = (
        title: '보강',
        start: DateTime(2026, 9, 1),
        last: DateTime(2026, 9, 4),
      );
      Map<String, DateTime> ids(List<AcademicCalendarRecord> records) => {
        for (final event in academicCalendarEvents(records, 2026, 'u'))
          event.sourceId: event.end,
      };
      expect(ids([a, b]), ids([b, a]));
    },
  );
  test(
    'deselected schedules stay excluded and new source records are imported',
    () async {
      source.events = [remote(), remote(id: '2')];
      final preview = await service.preview(source, 2026);
      await service.importSelection(preview, {'766720'});
      source.events = [...source.events, remote(id: '3')];
      await service.refresh('smu');
      expect(repository.events, hasLength(2));
      expect(
        repository.events.containsKey(remote(id: '2').dailyId('smu')),
        isFalse,
      );
    },
  );
  test(
    'partial write failure keeps pending provenance and retries only failed event',
    () async {
      source.events = [remote(), remote(id: '2')];
      repository.fail = {remote().dailyId('smu')};
      await importAll();
      expect(service.result!.failed, 1);
      expect(service.subscriptions['smu']!.lastSuccess, isNull);
      expect(service.subscriptions['smu']!.managedIds, hasLength(2));
      repository.fail.clear();
      await service.refresh('smu');
      expect(repository.events, hasLength(2));
      expect(sync.uploaded, hasLength(2));
    },
  );
  test(
    'disconnect preserves events; explicit removal deletes only managed IDs',
    () async {
      await importAll();
      final imported = repository.events.values.single;
      repository.events['personal'] = imported.copyWith(
        id: 'personal',
        title: 'Personal',
      );
      await service.setEnabled('smu', false);
      now = now.add(const Duration(days: 2));
      final count = source.requests;
      await service.refreshIfDue();
      expect(source.requests, count);
      expect(repository.events[imported.id]!.isDeleted, isFalse);
      await service.removeImported('smu');
      expect(repository.events[imported.id]!.isDeleted, isTrue);
      expect(repository.events['personal']!.isDeleted, isFalse);
      expect(sync.deleted, [imported.id]);
    },
  );
  test('compacted deletion of an imported event is not re-imported', () async {
    await importAll();
    final id = remote().dailyId('smu');
    final uploads = sync.uploaded.where((e) => e == id).length;
    // Sync compaction removes the deleted row and keeps only its record.
    repository.events.remove(id);
    now = now.add(const Duration(days: 2));
    await service.refreshIfDue();
    expect(repository.events.containsKey(id), isFalse);
    expect(sync.uploaded.where((e) => e == id), hasLength(uploads));
    expect(service.result!.preserved, 1);
    expect(service.subscriptions['smu']!.failed, isFalse);
  });
  test(
    'deletion record synced from another device blocks first import',
    () async {
      final id = remote().dailyId('smu');
      repository.ledger.add(
        EventDeletion(
          id: id,
          deletedAt: DateTime.utc(2026, 9, 10),
          pending: false,
        ),
      );
      await importAll();
      expect(repository.events, isEmpty);
      expect(service.result!.preserved, 1);
    },
  );
  test('account switch cancels in-flight fetch and stale preview', () async {
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'a@example.com'),
    );
    final preview = await service.preview(source, 2026);
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'b@example.com'),
    );
    await expectLater(
      service.importSelection(preview, {'766720'}),
      throwsStateError,
    );
    expect(repository.events, isEmpty);
    final pending = Completer<List<AcademicEvent>>();
    source.answer = () => pending.future;
    final operation = service.preview(source, 2026);
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'c@example.com'),
    );
    pending.complete([remote()]);
    await expectLater(operation, throwsStateError);
    expect(repository.events, isEmpty);
  });
  test(
    'automatic refresh only runs subscriptions of the current account',
    () async {
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'A@example.com'),
      );
      await importAll();
      expect(service.subscriptions['smu']!.owner, 'a@example.com');
      final requests = source.requests;
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'b@example.com'),
      );
      now = now.add(const Duration(days: 2));
      await service.refreshIfDue();
      expect(source.requests, requests);
      await expectLater(service.refresh('smu'), throwsStateError);
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'a@example.com'),
      );
      await service.refreshIfDue();
      expect(source.requests, requests + 1);
    },
  );
  test('ownerless legacy subscription waits for an explicit refresh', () async {
    await importAll();
    // Saved by a version that did not record owners.
    service.subscriptions['smu']!.owner = null;
    final requests = source.requests;
    now = now.add(const Duration(days: 2));
    await service.refreshIfDue();
    expect(source.requests, requests);
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'a@example.com'),
    );
    await service.refreshIfDue();
    expect(source.requests, requests);
    await service.refresh('smu');
    expect(service.subscriptions['smu']!.owner, 'a@example.com');
    expect(source.requests, requests + 1);
  });
  test('signed-out import refreshes only while signed out', () async {
    await importAll();
    expect(
      service.subscriptions['smu']!.owner,
      AcademicCalendarService.localOwner,
    );
    final requests = source.requests;
    now = now.add(const Duration(days: 2));
    await service.refreshIfDue();
    expect(source.requests, requests + 1);
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'a@example.com'),
    );
    now = now.add(const Duration(days: 2));
    await service.refreshIfDue();
    expect(source.requests, requests + 1);
  });
  test('another account cannot import over or remove a subscription', () async {
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'a@example.com'),
    );
    await importAll();
    final id = remote().dailyId('smu');
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'b@example.com'),
    );
    expect(service.canManage('smu'), isFalse);
    final preview = await service.preview(source, 2026);
    await expectLater(
      service.importSelection(preview, {'766720'}),
      throwsStateError,
    );
    await expectLater(service.removeImported('smu'), throwsStateError);
    await expectLater(service.setEnabled('smu', false), throwsStateError);
    expect(repository.events[id]!.isDeleted, isFalse);
    expect(service.subscriptions['smu']!.owner, 'a@example.com');
    expect(service.subscriptions['smu']!.enabled, isTrue);
  });
  test(
    'color rollback keeps a category edit made during propagation',
    () async {
      await importAll();
      final academic = AcademicCalendarService.categoryId('smu');
      final original = settings
          .load()
          .categories
          .singleWhere((c) => c.id == academic)
          .colorValue;
      repository.failCategoryUpdate = true;
      final operation = service.setCategoryColor('smu', 0xff123456);
      final before = settings.load();
      final edit = settings.save(
        before.copyWith(
          categories: [
            ...before.categories,
            EventCategory(id: 'custom', label: '개인', colorValue: 0xff000001),
          ],
        ),
        changedFrom: before,
      );
      await expectLater(operation, throwsStateError);
      await edit;
      final categories = settings.load().categories;
      expect(categories.map((c) => c.id), contains('custom'));
      expect(
        categories.singleWhere((c) => c.id == academic).colorValue,
        original,
      );
    },
  );
  test('new academic category joins the latest category list', () async {
    final before = settings.load();
    final custom = EventCategory(
      id: 'custom',
      label: '개인',
      colorValue: 0xff000001,
    );
    // A category edit queued before the import's category insert completes.
    final edit = settings.save(
      before.copyWith(categories: [...before.categories, custom]),
      changedFrom: before,
    );
    await importAll();
    await edit;
    final ids = settings.load().categories.map((c) => c.id);
    expect(ids, contains('custom'));
    expect(ids, contains(AcademicCalendarService.categoryId('smu')));
  });
  test(
    'SQLite import skips a compacted deletion inside the write transaction',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = DriftEventRepository(db);
      final id = remote().dailyId('smu');
      await repo.mergeDeletionRecords([
        EventDeletion(id: id, deletedAt: DateTime.utc(2026, 9, 10)),
      ]);
      final realService = AcademicCalendarService(
        sources: [source],
        store: settings.academicStore,
        settings: settings,
        repository: repo,
        sync: sync,
        commands: EventCommandService(
          repository: repo,
          settingsRepository: settings,
          notificationService: Notifications(),
          syncService: sync,
        ),
      );
      addTearDown(realService.dispose);
      final preview = await realService.preview(source, 2026);
      await realService.importSelection(preview, {'766720'});
      expect(await repo.findById(id), isNull);
      expect(realService.result!.preserved, 1);
      expect(realService.result!.failed, 0);
      expect(sync.uploaded, isNot(contains(id)));
    },
  );
  test('another account cannot recolor a subscription', () async {
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'a@example.com'),
    );
    await importAll();
    final id = AcademicCalendarService.categoryId('smu');
    final color = settings
        .load()
        .categories
        .singleWhere((c) => c.id == id)
        .colorValue;
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'b@example.com'),
    );
    await expectLater(
      service.setCategoryColor('smu', 0xff123456),
      throwsStateError,
    );
    expect(
      settings.load().categories.singleWhere((c) => c.id == id).colorValue,
      color,
    );
    expect(repository.events.values.single.colorValue, color);
  });
  test('failed subscription writes leave memory equal to storage', () async {
    final store = FailingStore(await SharedPreferences.getInstance());
    final failing = AcademicCalendarService(
      sources: [source],
      store: store,
      settings: settings,
      repository: repository,
      commands: commands,
      sync: sync,
      now: () => now,
    );
    addTearDown(failing.dispose);
    store.failSave = true;
    final preview = await failing.preview(source, 2026);
    await expectLater(
      failing.importSelection(preview, {'766720'}),
      throwsStateError,
    );
    expect(failing.subscriptions, isEmpty);
    store.failSave = false;
    await failing.importSelection(await failing.preview(source, 2026), {
      '766720',
    });
    final id = remote().dailyId('smu');
    store.failSave = true;
    await expectLater(failing.setEnabled('smu', false), throwsStateError);
    expect(failing.subscriptions['smu']!.enabled, isTrue);
    await expectLater(failing.removeImported('smu'), throwsStateError);
    expect(failing.subscriptions['smu']!.enabled, isTrue);
    expect(failing.subscriptions['smu']!.pendingRemovals, isEmpty);
    expect(repository.events[id]!.isDeleted, isFalse);
  });
  test('removal whose follow-up failed is completed on retry', () async {
    await importAll();
    final id = remote().dailyId('smu');
    notifications.failNextCancel = true;
    // The tombstone is final; the failed reminder cancel is journaled.
    await service.removeImported('smu');
    expect(repository.events[id]!.isDeleted, isTrue);
    expect(service.subscriptions['smu']!.pendingRemovals, isEmpty);
    expect(settings.academicStore.load()['smu']!.pendingRemovals, isEmpty);
    expect(notifications.cancelled, isNot(contains(id)));
    expect(settings.pendingEventFollowUps().keys, contains(id));
    expect(await commands.retryPendingFollowUps(), isTrue);
    expect(notifications.cancelled, contains(id));
    expect(settings.pendingEventFollowUps(), isEmpty);
  });
  test(
    'a same-title event inserted earlier neither drops nor duplicates',
    () async {
      AcademicEvent at(String id, int month) => AcademicEvent(
        sourceId: id,
        title: '보강',
        start: DateTime(2026, month, 2),
        end: DateTime(2026, month, 3),
        url: 'https://example.invalid',
      );
      // Occurrence-numbered IDs: t:0 March, t:1 September.
      source.events = [at('t:0', 3), at('t:1', 9)];
      await importAll();
      final september = at('t:1', 9).dailyId('smu');
      expect(repository.events, hasLength(2));
      // A June occurrence shifts September to t:2.
      source.events = [at('t:0', 3), at('t:1', 6), at('t:2', 9)];
      await service.refresh('smu');
      List<DateTime> starts() =>
          repository.events.values.map((e) => e.startAt).toList()..sort();
      expect(starts(), [
        DateTime(2026, 3, 2),
        DateTime(2026, 6, 2),
        DateTime(2026, 9, 2),
      ]);
      // September keeps its original row and personal state.
      expect(repository.events[september]!.startAt, DateTime(2026, 9, 2));
      await service.refresh('smu');
      expect(repository.events, hasLength(3));
      final june = repository.events.values
          .singleWhere((e) => e.startAt == DateTime(2026, 6, 2))
          .id;
      // The inserted occurrence is later corrected: same row, no duplicate.
      source.events = [
        at('t:0', 3),
        AcademicEvent(
          sourceId: 't:1',
          title: '보강',
          start: DateTime(2026, 6, 5),
          end: DateTime(2026, 6, 6),
          url: 'https://example.invalid',
        ),
        at('t:2', 9),
      ];
      await service.refresh('smu');
      expect(repository.events, hasLength(3));
      expect(repository.events[june]!.startAt, DateTime(2026, 6, 5));
      expect(repository.events[september]!.startAt, DateTime(2026, 9, 2));
    },
  );
  test('an exclusion follows its event when occurrence IDs shift', () async {
    AcademicEvent at(String id, int month, [int day = 2]) => AcademicEvent(
      sourceId: id,
      title: '보강',
      start: DateTime(2026, month, day),
      end: DateTime(2026, month, day + 1),
      url: 'https://example.invalid',
    );
    source.events = [at('t:0', 3), at('t:1', 9)];
    final preview = await service.preview(source, 2026);
    // The user leaves September out.
    await service.importSelection(preview, {'t:0'});
    expect(repository.events, hasLength(1));
    // June is inserted, so September becomes t:2.
    source.events = [at('t:0', 3), at('t:1', 6), at('t:2', 9)];
    await service.refresh('smu');
    List<DateTime> starts() =>
        repository.events.values.map((e) => e.startAt).toList()..sort();
    expect(starts(), [DateTime(2026, 3, 2), DateTime(2026, 6, 2)]);
    expect(service.excludedSourceIds('smu', source.events), {'t:2'});
    // A later date correction of the excluded event keeps it excluded.
    source.events = [at('t:0', 3), at('t:1', 6), at('t:2', 9, 4)];
    await service.refresh('smu');
    expect(starts(), [DateTime(2026, 3, 2), DateTime(2026, 6, 2)]);
    // Re-importing from a new preview keeps the choice on September.
    final next = await service.preview(source, 2026);
    final selected = next.events
        .map((e) => e.sourceId)
        .toSet()
        .difference(service.excludedSourceIds('smu', next.events));
    await service.importSelection(next, selected);
    expect(starts(), [DateTime(2026, 3, 2), DateTime(2026, 6, 2)]);
  });
  test(
    'a later-excluded imported event keeps its row when IDs shift',
    () async {
      AcademicEvent at(String id, int month) => AcademicEvent(
        sourceId: id,
        title: '보강',
        start: DateTime(2026, month, 2),
        end: DateTime(2026, month, 3),
        url: 'https://example.invalid',
      );
      source.events = [at('t:0', 3), at('t:1', 9)];
      await importAll();
      final september = at('t:1', 9).dailyId('smu');
      repository.events[september] = repository.events[september]!.copyWith(
        memo: '9월 메모',
      );
      // September is excluded after it was imported; its row stays.
      await service.importSelection(await service.preview(source, 2026), {
        't:0',
      });
      // June is inserted, so September becomes t:2.
      source.events = [at('t:0', 3), at('t:1', 6), at('t:2', 9)];
      await service.refresh('smu');
      expect(repository.events[september]!.startAt, DateTime(2026, 9, 2));
      expect(repository.events[september]!.memo, '9월 메모');
      final june = repository.events.values.where(
        (e) => e.startAt == DateTime(2026, 6, 2),
      );
      expect(june, hasLength(1));
      expect(june.single.memo, isNot('9월 메모'));
      expect(repository.events, hasLength(3));
    },
  );
  test('IDs-only exclusions saved before snapshots still apply', () async {
    source.events = [remote(), remote(id: '2', title: '휴강')];
    await importAll();
    final subscription = service.subscriptions['smu']!;
    subscription.excluded = {'3'};
    subscription.excludedEvents = [];
    source.events = [...source.events, remote(id: '3', title: '보강')];
    await service.refresh('smu');
    expect(repository.events, hasLength(2));
  });
  test('a date correction still updates the same row', () async {
    await importAll();
    final id = remote().dailyId('smu');
    source.events = [remote(day: 3, end: 9)];
    await service.refresh('smu');
    expect(repository.events, hasLength(1));
    expect(repository.events[id]!.startAt, DateTime(2026, 9, 3));
  });
  group('a school correction under a date or title source ID', () {
    // Source IDs built from the published start date and title, as many
    // adapters do; a correction therefore changes the source ID.
    AcademicEvent dated(String title, int month, int day) => AcademicEvent(
      sourceId: '${DateTime(2026, month, day).toIso8601String()}:$title',
      title: title,
      start: DateTime(2026, month, day),
      end: DateTime(2026, month, day + 1),
      url: 'https://example.invalid',
    );
    List<DateTime> starts() =>
        repository.events.values.map((e) => e.startAt).toList()..sort();

    test('a date correction updates the imported row', () async {
      source.events = [dated('개강', 3, 2), dated('보강', 6, 2)];
      await importAll();
      final row = dated('개강', 3, 2).dailyId('smu');
      repository.events[row] = repository.events[row]!.copyWith(
        memo: '개강 메모',
        completed: true,
      );
      source.events = [dated('개강', 3, 3), dated('보강', 6, 2)];
      await service.refresh('smu');
      expect(starts(), [DateTime(2026, 3, 3), DateTime(2026, 6, 2)]);
      expect(repository.events[row]!.startAt, DateTime(2026, 3, 3));
      expect(repository.events[row]!.memo, '개강 메모');
      expect(repository.events[row]!.completed, isTrue);
      expect(service.result!.added, 0);
      // Later refreshes follow the corrected record on the same row.
      source.events = [dated('개강', 3, 4), dated('보강', 6, 2)];
      await service.refresh('smu');
      expect(starts(), [DateTime(2026, 3, 4), DateTime(2026, 6, 2)]);
    });

    test('a title correction updates the imported row', () async {
      source.events = [dated('2026-2학기 개강일', 8, 31)];
      await importAll();
      final row = repository.events.keys.single;
      source.events = [dated('2026-2학기 개강(개시)일', 8, 31)];
      await service.refresh('smu');
      expect(repository.events.keys, [row]);
      expect(repository.events[row]!.title, '2026-2학기 개강(개시)일');
      // An unrelated event on the same dates is a new event, not a rename.
      source.events = [dated('추석 연휴', 8, 31)];
      await service.refresh('smu');
      expect(repository.events, hasLength(2));
      expect(repository.events[row]!.title, '2026-2학기 개강(개시)일');
    });

    test('an excluded event stays excluded after its correction', () async {
      source.events = [dated('개강', 3, 2), dated('보강', 6, 2)];
      await service.importSelection(await service.preview(source, 2026), {
        dated('개강', 3, 2).sourceId,
      });
      source.events = [dated('개강', 3, 2), dated('보강', 6, 5)];
      await service.refresh('smu');
      expect(starts(), [DateTime(2026, 3, 2)]);
      expect(service.excludedSourceIds('smu', source.events), {
        dated('보강', 6, 5).sourceId,
      });
    });

    test('ambiguous corrections link nothing', () async {
      source.events = [dated('보강', 3, 2), dated('보강', 9, 2)];
      await importAll();
      final march = dated('보강', 3, 2).dailyId('smu');
      final september = dated('보강', 9, 2).dailyId('smu');
      repository.events[september] = repository.events[september]!.copyWith(
        memo: '9월 메모',
      );
      // Both same-title records change: either could be either.
      source.events = [dated('보강', 3, 4), dated('보강', 9, 4)];
      await service.refresh('smu');
      expect(repository.events[march]!.startAt, DateTime(2026, 3, 2));
      expect(repository.events[september]!.startAt, DateTime(2026, 9, 2));
      expect(repository.events[september]!.memo, '9월 메모');
      expect(repository.events, hasLength(4));
    });

    test('a vanished exclusion keeps a corrected event off an imported row '
        'and out of the exclusion', () async {
      source.events = [dated('보강', 3, 2), dated('보강', 9, 2)];
      await service.importSelection(await service.preview(source, 2026), {
        dated('보강', 3, 2).sourceId,
      });
      final march = dated('보강', 3, 2).dailyId('smu');
      // One record remains, but it may be either the imported or the
      // excluded one.
      source.events = [dated('보강', 6, 2)];
      await service.refresh('smu');
      expect(repository.events[march]!.startAt, DateTime(2026, 3, 2));
      expect(starts(), [DateTime(2026, 3, 2), DateTime(2026, 6, 2)]);
      expect(service.excludedSourceIds('smu', source.events), isEmpty);
    });

    test(
      'an event fitting a date and a title correction links neither',
      () async {
        source.events = [dated('개강일', 3, 2), dated('개강(개시)일', 3, 3)];
        await service.importSelection(await service.preview(source, 2026), {
          dated('개강일', 3, 2).sourceId,
        });
        final march = dated('개강일', 3, 2).dailyId('smu');
        repository.events[march] = repository.events[march]!.copyWith(
          memo: '개강 메모',
        );
        // The imported event moved to March 3, or the excluded one was
        // renamed: either reading fits, so neither row or exclusion moves.
        source.events = [dated('개강일', 3, 3)];
        await service.refresh('smu');
        expect(repository.events[march]!.startAt, DateTime(2026, 3, 2));
        expect(repository.events[march]!.memo, '개강 메모');
        expect(service.excludedSourceIds('smu', source.events), isEmpty);
      },
    );

    test('a corrected event keeps a user edit and a deletion', () async {
      source.events = [dated('개강', 3, 2), dated('보강', 6, 2)];
      await importAll();
      final edited = dated('개강', 3, 2).dailyId('smu');
      final deleted = dated('보강', 6, 2).dailyId('smu');
      repository.events[edited] = repository.events[edited]!.copyWith(
        title: '내가 고친 개강',
      );
      repository.events.remove(deleted);
      repository.ledger.add(
        EventDeletion(id: deleted, deletedAt: DateTime(2026, 9, 10)),
      );
      source.events = [dated('개강', 3, 3), dated('보강', 6, 5)];
      await service.refresh('smu');
      expect(repository.events.keys, [edited]);
      expect(repository.events[edited]!.title, '내가 고친 개강');
      expect(repository.events[edited]!.startAt, DateTime(2026, 3, 2));
    });
  });
  test('refresh metadata rolls back when its first save fails', () async {
    final store = FailingStore(await SharedPreferences.getInstance());
    final failing = AcademicCalendarService(
      sources: [source],
      store: store,
      settings: settings,
      repository: repository,
      commands: commands,
      sync: sync,
      now: () => now,
    );
    addTearDown(failing.dispose);
    await failing.importSelection(await failing.preview(source, 2026), {
      '766720',
    });
    // Saved by a version that did not record owners.
    failing.subscriptions['smu']!.owner = null;
    final attempt = failing.subscriptions['smu']!.lastAttempt;
    now = now.add(const Duration(days: 2));
    store.failSave = true;
    await expectLater(failing.refresh('smu'), throwsStateError);
    expect(failing.subscriptions['smu']!.owner, isNull);
    expect(failing.subscriptions['smu']!.lastAttempt, attempt);
  });
  test('reconnecting a signed-out subscription adopts the account', () async {
    await importAll();
    await service.setEnabled('smu', false);
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'a@example.com'),
    );
    await service.setEnabled('smu', true);
    expect(service.subscriptions['smu']!.owner, 'a@example.com');
    final requests = source.requests;
    now = now.add(const Duration(days: 2));
    await service.refreshIfDue();
    expect(source.requests, requests + 1);
  });
  test('color change is cancelled and rolled back on account switch', () async {
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'a@example.com'),
    );
    await importAll();
    final category = AcademicCalendarService.categoryId('smu');
    final color = settings
        .load()
        .categories
        .singleWhere((c) => c.id == category)
        .colorValue;
    final operation = service.setCategoryColor('smu', 0xff123456);
    // Queued before the colour change reaches the settings queue.
    final switched = settings.saveGoogleAccount(
      const GoogleAccount(email: 'b@example.com'),
    );
    await expectLater(operation, throwsStateError);
    await switched;
    expect(
      settings
          .load()
          .categories
          .singleWhere((c) => c.id == category)
          .colorValue,
      color,
    );
    expect(repository.events.values.single.colorValue, color);
  });
  test('showing or hiding keeps a concurrent hidden-category change', () async {
    final before = settings.load();
    final other = settings.save(
      before.copyWith(hiddenCategoryIds: [...before.hiddenCategoryIds, 'x']),
      changedFrom: before,
    );
    final hide = settings.setCategoryHidden('academic_smu', true);
    await other;
    await hide;
    expect(
      settings.load().hiddenCategoryIds,
      containsAll(['x', 'academic_smu']),
    );
  });
  test('reset invalidates in-flight source fetch and stale preview', () async {
    final preview = await service.preview(source, 2026);
    await settings.academicStore.clear();
    await expectLater(
      service.importSelection(preview, {'766720'}),
      throwsStateError,
    );
    expect(repository.events, isEmpty);
    final pending = Completer<List<AcademicEvent>>();
    source.answer = () => pending.future;
    final operation = service.preview(source, 2026);
    await settings.academicStore.clear();
    pending.complete([remote()]);
    await expectLater(operation, throwsStateError);
    expect(repository.events, isEmpty);
  });
  test(
    'settings persist exclusions/baselines and custom category edits',
    () async {
      await importAll();
      final before = settings.load();
      await settings.save(
        before.copyWith(
          categories: [
            for (final c in before.categories)
              c.id == 'academic_smu'
                  ? const EventCategory(
                      id: 'academic_smu',
                      label: 'My school',
                      colorValue: 0xff228844,
                    )
                  : c,
          ],
        ),
        changedFrom: before,
      );
      await service.refresh('smu');
      expect(settings.load().categories.last.label, 'My school');
      final loaded = settings.academicStore.load()['smu']!;
      expect(loaded.baselines, hasLength(1));
      expect(loaded.managedIds, hasLength(1));
    },
  );
  testWidgets(
    'compact settings preview/import in four locales and large text',
    (tester) async {
      for (final locale in [
        const Locale('ko'),
        const Locale('en'),
        const Locale('ja'),
        const Locale('zh', 'TW'),
      ]) {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              academicCalendarServiceProvider.overrideWithValue(service),
              academicSourceRegistrationsProvider.overrideWithValue([
                AcademicSourceRegistration(
                  id: 'smu',
                  institutionId: 'academyinfo:0000117',
                  campusIds: const {'academyinfo:0000117'},
                  create: () => source,
                ),
              ]),
            ],
            child: MaterialApp(
              locale: locale,
              supportedLocales: [locale],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
              home: const AcademicCalendarPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final color = locale.languageCode == 'ko' ? 0xff10b981 : 0xffec4899;
        final countBefore = repository.events.length;
        await tester.tap(find.byKey(const ValueKey('academic-color-smu')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('category-color-$color')));
        await tester.tap(find.text('적용'));
        await tester.pump();
        // The repository mutation queue was created outside the widget clock.
        for (var frame = 0; service.busy && frame < 20; frame++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(service.busy, isFalse);
        await tester.pumpAndSettle();
        expect(repository.events.length, countBefore);
        if (countBefore == 0) {
          expect(settings.load().categories, hasLength(2));
          expect(service.subscriptions, isEmpty);
        } else {
          expect(repository.events.values.single.colorValue, color);
        }
        await tester.tap(find.byKey(const ValueKey('academic-preview')));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('academic-event-766720')),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('수강신청 정정'), findsOneWidget);
        final button = find.byKey(const ValueKey('academic-import'));
        expect(button, findsOneWidget);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          final completed = Completer<void>();
          void onChange() {
            if (!service.busy && !completed.isCompleted) completed.complete();
          }

          service.addListener(onChange);
          try {
            await tester.tap(button);
            await completed.future;
          } finally {
            service.removeListener(onChange);
          }
        });
        await tester.pumpAndSettle();
        expect(repository.events, hasLength(1));
        expect(repository.events.values.single.colorValue, color);
        expect(settings.load().categories.last.colorValue, color);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
      await tester.binding.setSurfaceSize(null);
    },
  );

  test(
    'empty source response cannot clear existing data or mark success',
    () async {
      await importAll();
      source.events = [];
      final previous = service.subscriptions['smu']!.lastSuccess;
      now = now.add(const Duration(days: 2));
      await expectLater(service.refresh('smu'), throwsFormatException);
      expect(repository.events, hasLength(1));
      expect(service.subscriptions['smu']!.lastSuccess, previous);
      expect(service.subscriptions['smu']!.failed, isTrue);
    },
  );

  test(
    'busy lifecycle refresh does not start a duplicate source request',
    () async {
      await importAll();
      now = now.add(const Duration(days: 2));
      final pending = Completer<List<AcademicEvent>>();
      source.answer = () => pending.future;
      final first = service.refreshIfDue();
      await Future<void>.delayed(Duration.zero);
      final count = source.requests;
      await service.refreshIfDue();
      expect(source.requests, count);
      pending.complete([remote()]);
      await first;
    },
  );

  test(
    'corrupt provenance prevents import instead of silently resetting history',
    () async {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(AcademicStore.key, '{broken');
      final guarded = AcademicCalendarService(
        sources: [Source()],
        store: settings.academicStore,
        settings: settings,
        repository: repository,
        commands: commands,
        sync: sync,
      );
      expect(guarded.unavailable, isTrue);
      await expectLater(
        guarded.preview(guarded.sources.single, 2026),
        throwsStateError,
      );
      expect(repository.events, isEmpty);
      guarded.dispose();
    },
  );

  test(
    'reset during batch prepare prevents the queued save and upload',
    () async {
      await importAll();
      final event = repository.events.values.single.copyWith(title: 'stale');
      final generation = settings.academicStore.generation;
      final pending = Completer<CalendarEvent?>();
      final operation = commands.importBatch(
        [event],
        prepare: (_) => pending.future,
        isCurrent: () => generation == settings.academicStore.generation,
      );
      await settings.academicStore.clear();
      pending.complete(event);
      expect(await operation, isEmpty);
      expect(repository.events.values.single.title, isNot('stale'));
      expect(sync.uploaded, hasLength(1));
    },
  );

  test('a missing supplement keeps events imported from it', () async {
    final partial = SupplementedSource();
    final local = AcademicCalendarService(
      sources: [partial],
      store: settings.academicStore,
      settings: settings,
      repository: repository,
      commands: commands,
      sync: sync,
      now: () => now,
    );
    addTearDown(local.dispose);
    AcademicEvent winter(int year) => AcademicEvent(
      sourceId: 'winter-$year',
      title: '동계 계절학기',
      start: DateTime(year, 12, 22),
      end: DateTime(year + 1, 1, 15),
      url: 'https://example.com',
    );
    partial.events = [remote(), winter(2025)];
    final preview = await local.preview(partial, 2026);
    expect(preview.supplementMissing, isFalse);
    await local.importSelection(
      preview,
      preview.events.map((e) => e.sourceId).toSet(),
    );
    expect(local.result!.supplementMissing, isFalse);
    final before = {
      for (final event in repository.events.values) event.id: event.startAt,
    };

    partial
      ..events = [remote(), winter(2026)]
      ..supplementMissing = true;
    await local.refresh('smu');
    expect(local.result!.supplementMissing, isTrue);
    expect(local.result!.added, 1);
    expect(local.subscriptions['smu']!.failed, isFalse);
    for (final MapEntry(key: id, value: start) in before.entries) {
      expect(repository.events[id]!.startAt, start);
      expect(repository.events[id]!.isDeleted, isFalse);
    }
  });
}
