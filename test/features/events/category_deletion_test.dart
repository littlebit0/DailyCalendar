import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const study = EventCategory(
    id: 'custom_study',
    label: '공부',
    colorValue: 0xff335577,
  );
  late AppDatabase db;
  late DriftEventRepository repository;
  late _Notifications notifications;
  late _Alarms alarms;
  late _Sync sync;
  late EventCommandService commands;
  late SettingsRepository settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'student@example.com'),
    );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = DriftEventRepository(db);
    notifications = _Notifications();
    alarms = _Alarms();
    sync = _Sync();
    commands = EventCommandService(
      repository: repository,
      settingsRepository: settings,
      notificationService: notifications,
      alarmService: alarms,
      syncService: sync,
    );
  });
  tearDown(() => db.close());

  CalendarEvent event(
    String id, {
    EventCategory category = study,
    RecurrenceRule recurrence = const RecurrenceRule(),
    LmsEventMetadata? lms,
  }) => CalendarEvent(
    id: id,
    title: id,
    allDay: false,
    startAt: DateTime.utc(2026, 12, 24, 1),
    endAt: DateTime.utc(2026, 12, 24, 2),
    category: category,
    colorValue: category.colorValue,
    reminderMinutesBeforeList: const [10],
    recurrence: recurrence,
    lms: lms,
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 1),
    deviceId: 'test',
    syncStatus: 'synced',
  );

  final lms = LmsEventMetadata(
    schoolId: 'smu',
    ownerId: 'student@example.com',
    lmsUserId: '42',
    courseId: '1',
    courseTitle: 'Course',
    activityType: 'quiz',
    activityId: '2',
    sourceUrl: 'https://ecampus.smu.ac.kr/mod/quiz/view.php?id=2',
  );

  Future<void> seedMixed() async {
    await repository.save(event('single'));
    await repository.save(
      event(
        'series',
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      ),
    );
    // Holiday and timetable rows are display-only and never stored, so a
    // stored protected row is an LMS event.
    await repository.save(event('lms', lms: lms));
    await repository.save(event('lms2', lms: lms));
    await repository.save(event('other', category: EventCategory.basic));
  }

  test('counts each row once and separates protected events', () async {
    await seedMixed();
    final counts = await commands.categoryEventCounts(study);
    expect(counts.total, 4);
    expect(counts.protected, 2);
    expect(
      (await commands.categoryEventCounts(
        const EventCategory(id: 'custom_empty', label: '빈', colorValue: 0),
      )).total,
      0,
    );
  });

  test('delete tombstones editable events, keeps protected ones and moves '
      'them, and uploads per-event files', () async {
    await seedMixed();

    await commands.deleteCategoryEvents(
      study,
      protectedTarget: EventCategory.basic,
    );

    for (final id in ['single', 'series']) {
      final stored = (await repository.findById(id))!;
      expect(stored.isDeleted, isTrue, reason: id);
      expect(stored.syncStatus, 'pending_delete', reason: id);
    }
    // The whole repeating series is one tombstone, not per occurrence.
    expect(
      (await repository.findById('series'))!.recurrence.frequency,
      RecurrenceFrequency.weekly,
    );
    for (final id in ['lms', 'lms2']) {
      final stored = (await repository.findById(id))!;
      expect(stored.isDeleted, isFalse, reason: id);
      expect(stored.category.id, EventCategory.basic.id, reason: id);
    }
    expect((await repository.findById('other'))!.isDeleted, isFalse);
    expect(sync.deletedIds, unorderedEquals(['single', 'series']));
    expect(sync.upsertedIds, unorderedEquals(['lms', 'lms2']));
    expect(notifications.cancelledIds, containsAll(['single', 'series']));
    expect(alarms.cancelledIds, containsAll(['single', 'series']));
  });

  test('delete without a target leaves protected events untouched', () async {
    await seedMixed();

    await commands.deleteCategoryEvents(study);

    expect((await repository.findById('lms'))!.category.id, study.id);
    expect((await repository.findById('lms2'))!.category.id, study.id);
    expect(sync.upsertedIds, isEmpty);
    expect(sync.deletedIds, unorderedEquals(['single', 'series']));
  });

  test('a failed delete leaves every event as it was', () async {
    await seedMixed();
    final failing = EventCommandService(
      repository: _FailingSaveAll(db),
      settingsRepository: SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      ),
      notificationService: notifications,
      alarmService: alarms,
      syncService: sync,
    );

    await expectLater(
      failing.deleteCategoryEvents(study, protectedTarget: EventCategory.basic),
      throwsStateError,
    );

    for (final id in ['single', 'series', 'lms', 'lms2']) {
      final stored = (await repository.findById(id))!;
      expect(stored.isDeleted, isFalse, reason: id);
      expect(stored.category.id, study.id, reason: id);
    }
    expect(sync.deletedIds, isEmpty);
  });

  test('legacy rows that stored the label are deleted too', () async {
    await repository.save(event('legacy'));
    await db.customStatement(
      'UPDATE event_records SET category = ?, sync_timestamp_details = NULL',
      ['공부'],
    );
    const labelled = EventCategory(
      id: 'custom_study',
      label: '공부',
      colorValue: 0,
    );
    // The legacy row maps to the label's hashed id, not custom_study.
    expect(
      (await repository.findById('legacy'))!.category.id,
      EventCategory.fromStored('공부').id,
    );
    expect((await commands.categoryEventCounts(labelled)).total, 1);

    await commands.deleteCategoryEvents(labelled);

    expect((await repository.findById('legacy'))!.isDeleted, isTrue);
  });
  test('a row a merge moved away meanwhile is not deleted', () async {
    await seedMixed();
    final merging = EventCommandService(
      repository: _MergeBeforeDelete(db, () async {
        final moved = (await repository.findById('single'))!;
        await repository.save(moved.copyWith(category: EventCategory.basic));
      }),
      settingsRepository: settings,
      notificationService: notifications,
      alarmService: alarms,
      syncService: sync,
    );

    await merging.deleteCategoryEvents(study);

    final moved = (await repository.findById('single'))!;
    expect(moved.isDeleted, isFalse);
    expect(moved.category.id, EventCategory.basic.id);
    expect((await repository.findById('series'))!.isDeleted, isTrue);
    expect(sync.deletedIds, ['series']);
  });

  test('a same-named category keeps its events and legacy rows', () async {
    final other = EventCategory.custom(label: '공부', colorValue: 0xff00ff00);
    final renamedBasic = EventCategory.basic.copyWith(label: '공부');
    final before = settings.load();
    await settings.save(
      before.copyWith(
        categories: [
          for (final c in before.categories)
            c.id == EventCategory.basic.id ? renamedBasic : c,
          other,
        ],
      ),
      changedFrom: before,
    );
    await repository.save(event('mine', category: renamedBasic));
    await repository.save(event('theirs', category: other));
    await repository.save(event('legacy', category: other));
    await db.customStatement(
      'UPDATE event_records SET category = ?, sync_timestamp_details = NULL '
      "WHERE id = 'legacy'",
      ['공부'],
    );

    expect((await commands.categoryEventCounts(renamedBasic)).total, 1);
    await commands.deleteCategoryEvents(renamedBasic);

    expect((await repository.findById('mine'))!.isDeleted, isTrue);
    expect((await repository.findById('theirs'))!.isDeleted, isFalse);
    expect((await repository.findById('legacy'))!.isDeleted, isFalse);
  });
  test('a category named after another id leaves that one alone', () async {
    final named = EventCategory.custom(label: 'basic', colorValue: 0xff00ff00);
    final before = settings.load();
    await settings.save(
      before.copyWith(categories: [...before.categories, named]),
      changedFrom: before,
    );
    await repository.save(event('basic-event', category: EventCategory.basic));
    await repository.save(event('named-event', category: named));

    expect((await commands.categoryEventCounts(named)).total, 1);
    await commands.deleteCategoryEvents(named);

    expect((await repository.findById('named-event'))!.isDeleted, isTrue);
    expect((await repository.findById('basic-event'))!.isDeleted, isFalse);
  });
}

class _FailingSaveAll extends DriftEventRepository {
  _FailingSaveAll(super.database);

  @override
  Future<List<CalendarEvent>> deleteEventsInCategory(
    EventCategory category, {
    required Set<String> ids,
    required bool Function(CalendarEvent event) deletable,
    required DateTime deletedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) => super.deleteEventsInCategory(
    category,
    ids: ids,
    deletable: deletable,
    deletedAt: deletedAt,
    matchLegacyLabel: matchLegacyLabel,
    beforeWrite: () => throw StateError('disk full'),
  );
}

/// Stands in for a Drive merge that lands between the snapshot and the write.
class _MergeBeforeDelete extends DriftEventRepository {
  _MergeBeforeDelete(super.database, this.merge);

  final Future<void> Function() merge;

  @override
  Future<List<CalendarEvent>> deleteEventsInCategory(
    EventCategory category, {
    required Set<String> ids,
    required bool Function(CalendarEvent event) deletable,
    required DateTime deletedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    await merge();
    return super.deleteEventsInCategory(
      category,
      ids: ids,
      deletable: deletable,
      deletedAt: deletedAt,
      beforeWrite: beforeWrite,
      matchLegacyLabel: matchLegacyLabel,
    );
  }
}

class _Sync implements SyncService {
  final upsertedIds = <String>[];
  final deletedIds = <String>[];

  @override
  Future<void> start() async {}
  @override
  Future<void> queueEventDelete(String id) async => deletedIds.add(id);
  @override
  Future<void> queueEventUpsert(CalendarEvent event) async =>
      upsertedIds.add(event.id);
  @override
  Future<void> queueSettingsBackup() async {}
}

class _Alarms implements AlarmService {
  final cancelledIds = <String>[];

  @override
  Future<AlarmAuthorizationState> authorizationState() async =>
      AlarmAuthorizationState.authorized;
  @override
  Future<void> cancelAllEventAlarms() async {}
  @override
  Future<void> cancelEventAlarm(String eventId) async =>
      cancelledIds.add(eventId);
  @override
  Future<AlarmAuthorizationState> requestAuthorization({
    bool openSettings = false,
  }) async => AlarmAuthorizationState.authorized;
  @override
  Future<void> scheduleEventAlarm(CalendarEvent event) async {}
}

class _Notifications implements NotificationService {
  final cancelledIds = <String>[];

  @override
  Future<void> initialize() async {}
  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {}
  @override
  Future<void> cancelEventReminder(
    String id, {
    List<int> reminderMinutesBeforeList = const [],
  }) async => cancelledIds.add(id);
  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}
  @override
  Future<void> cancelMorningBriefing() async {}
  @override
  Future<int> pendingNotificationCount() async => 0;
  @override
  Future<String> permissionSummary() async => 'test';
}
