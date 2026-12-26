import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/notifications/reminder_delivery_plan.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoSync implements SyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// #1500: D-day reminders of a repeating event follow its next occurrence.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const yearly = RecurrenceRule(frequency: RecurrenceFrequency.yearly);
  const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
  const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
  const monthly = RecurrenceRule(frequency: RecurrenceFrequency.monthly);
  const offsets = [-7, -3, -1, 0];

  CalendarEvent event(DateTime start, RecurrenceRule rule) => CalendarEvent(
    id: 'event',
    title: '생일',
    startAt: start,
    endAt: DateTime(start.year, start.month, start.day + 1),
    allDay: true,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: DateTime(2020),
    updatedAt: DateTime(2020),
    showDday: true,
    recurrence: rule,
  );

  group('plan', () {
    /// `month-day` of the reminders sent for [offsets], seen from [now].
    Map<int, String> plan(
      CalendarEvent event,
      DateTime now, {
      List<int> of = offsets,
    }) => {
      for (final offset in of)
        if (nextRecurringDdayReminder(
              event: event,
              offset: offset,
              at: (o) => wallClockOnDay(o.startAt, offset, 9, 0),
              now: now,
            )
            case final reminder?)
          offset:
              '${reminder.at.month}-${reminder.at.day}'
              '@${reminder.occurrence.startAt.month}-'
              '${reminder.occurrence.startAt.day}',
    };

    final now = DateTime(2027, 5, 10, 12);

    test('a yearly event past its first year', () {
      expect(plan(event(DateTime(2024, 5, 30), yearly), now), {
        -7: '5-23@5-30',
        -3: '5-27@5-30',
        -1: '5-29@5-30',
        0: '5-30@5-30',
      });
    });

    test('a reminder already sent moves on to the next occurrence', () {
      expect(plan(event(DateTime(2027, 1, 12), monthly), now), {
        -7: '6-5@6-12',
        -3: '6-9@6-12',
        -1: '5-11@5-12',
        0: '5-12@5-12',
      });
    });

    test('only offsets shorter than the repeat', () {
      final start = DateTime(2027, 5, 3);
      Iterable<int> kept(RecurrenceRule rule, [DateTime? from]) =>
          plan(event(from ?? start, rule), now).keys;

      expect(kept(daily), [0]);
      expect(kept(daily.copyWith(interval: 2)), [-1, 0]);
      expect(kept(weekly), [-3, -1, 0]);
      expect(kept(weekly.copyWith(interval: 2)), offsets);
      expect(kept(monthly), offsets);
      // Also before the first occurrence, and with an excluded one before.
      expect(kept(daily, DateTime(2027, 6, 1)), [0]);
      expect(kept(weekly, DateTime(2027, 6, 1)), [-3, -1, 0]);
      expect(kept(weekly.copyWith(excludedDates: [DateTime(2027, 5, 17)])), [
        -3,
        -1,
        0,
      ]);
    });

    test('weekdays use the distance between the actual dates', () {
      // Monday and Thursday: three days, then four.
      expect(
        plan(
          event(
            DateTime(2027, 5, 3),
            weekly.copyWith(byDay: const ['MO', 'TH']),
          ),
          now,
        ),
        {-3: '5-14@5-17', -1: '5-12@5-13', 0: '5-13@5-13'},
      );
      // Weekdays only: just Monday has a free day before it.
      expect(
        plan(
          event(
            DateTime(2027, 5, 3),
            daily.copyWith(byDay: const ['MO', 'TU', 'WE', 'TH', 'FR']),
          ),
          now,
        ),
        {-1: '5-16@5-17', 0: '5-11@5-11'},
      );
    });

    test('a weekly event of some months counts the gap between seasons', () {
      // Every Monday of March and April; the last one was 2027-04-26.
      final seasonal = event(
        DateTime(2026, 3, 2),
        weekly.copyWith(byMonth: const [3, 4]),
      );
      expect(plan(seasonal, now, of: const [-30, -7, -3]), {
        -30: '2-5@3-6',
        -7: '2-28@3-6',
        -3: '3-3@3-6',
      });
      // Within a season they are a week apart.
      expect(plan(seasonal, DateTime(2027, 3, 1, 12), of: const [-7, -3]), {
        -7: '2-28@3-6',
        -3: '3-5@3-8',
      });
    });

    test('a too close repeat does not hide a later one that is far enough', () {
      // January and February 1 of every third year: February comes 31 days
      // after January, the next January almost three years later.
      final reminder = nextRecurringDdayReminder(
        event: event(
          DateTime(2025),
          yearly.copyWith(interval: 3, byMonth: const [1, 2]),
        ),
        offset: -60,
        at: (o) => wallClockOnDay(o.startAt, -60, 9, 0),
        now: DateTime(2024, 11, 15),
      );
      expect(reminder?.occurrence.startAt, DateTime(2028));
      expect(reminder?.at, DateTime(2027, 11, 2, 9));
    });

    test('a reminder after the day stops at the following repeat', () {
      final start = DateTime(2027, 5, 3);
      expect(plan(event(start, daily), now, of: [1]), isEmpty);
      expect(plan(event(start, weekly), now, of: [1, 7]), {1: '5-11@5-10'});
      expect(plan(event(start, weekly.copyWith(count: 2)), now, of: [1]), {
        1: '5-11@5-10',
      });
    });

    test('until, count and a single repeat', () {
      final start = DateTime(2027, 5, 20);
      expect(
        plan(event(start, weekly.copyWith(until: DateTime(2027, 5, 1))), now),
        isEmpty,
      );
      expect(
        plan(event(DateTime(2027, 4, 1), daily.copyWith(count: 3)), now),
        isEmpty,
      );
      expect(plan(event(start, monthly.copyWith(count: 1)), now).keys, offsets);
    });

    test('an occurrence years away', () {
      expect(
        plan(
          event(DateTime(2026, 5, 30), yearly.copyWith(interval: 5)),
          now,
        ).keys,
        offsets,
      );
    });
  });

  group('service', () {
    late SettingsRepository settings;
    late DriftEventRepository repository;
    late LocalNotificationService service;
    late EventCommandService commands;
    final pending = <int, (String, DateTime)>{};
    final today = DateTime.now();
    DateTime day(int offset) =>
        DateTime(today.year, today.month, today.day + offset);

    /// `offset` → day of every pending D-day reminder.
    Map<String, DateTime> ddays() => {
      for (final (payload, at) in pending.values)
        if (payload.contains(':dday:')) payload: at,
    };
    Map<String, DateTime> expected(String id, DateTime start) => {
      for (final offset in offsets)
        '$id:dday:$offset': DateTime(
          start.year,
          start.month,
          start.day + offset,
          settings.load().allDayReminderHour,
          settings.load().allDayReminderMinute,
        ),
    };
    DateTime nextYear(DateTime start) =>
        DateTime(start.year + 1, start.month, start.day);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      repository = DriftEventRepository(database);
      pending.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('daily/native_notifications');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'initialize') return true;
        final args = call.arguments as Map;
        if (call.method == 'schedule') {
          pending[args['id'] as int] = (
            args['payload'] as String,
            DateTime.fromMillisecondsSinceEpoch(
              args['scheduledAtMillis'] as int,
            ),
          );
        }
        if (call.method == 'cancel' || call.method == 'cancelPending') {
          pending.remove(args['id']);
        }
        return null;
      });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      service = LocalNotificationService(
        settingsRepository: settings,
        eventRepository: repository,
        pendingRequestLimit: 64,
      );
      commands = EventCommandService(
        repository: repository,
        settingsRepository: settings,
        notificationService: service,
        syncService: _NoSync(),
      );
    });

    Future<CalendarEvent> firstOccurrence(DateTime start) async =>
        (await repository.eventsInRange(
          start,
          DateTime(start.year, start.month, start.day + 1),
        )).singleWhere((item) => item.id == 'event');

    test('completing the first occurrence moves on to the next', () async {
      final start = day(20);
      await commands.save(event(start, yearly));
      expect(ddays(), expected('event', start));
      await commands.setCompleted(await firstOccurrence(start), true);
      expect(ddays(), expected('event', nextYear(start)));
    });

    test('deleting only the first occurrence moves on to the next', () async {
      final start = day(20);
      await commands.save(event(start, yearly));
      final stored = (await repository.findById('event'))!;
      await commands.save(
        stored.copyWith(
          recurrence: stored.recurrence.copyWith(excludedDates: [start]),
        ),
      );
      expect(ddays(), expected('event', nextYear(start)));
    });

    test('moving only the first occurrence leaves no old date', () async {
      final start = day(20);
      await commands.save(event(start, yearly));
      final moved = await commands.moveRecurringOccurrence(
        occurrence: await firstOccurrence(start),
        targetStart: day(25),
        scope: RecurringMoveScope.onlyThis,
      );
      expect(ddays(), {
        ...expected('event', nextYear(start)),
        ...expected(moved.event.id, day(25)),
      });
    });

    test('rescheduling after an occurrence passed uses the next', () async {
      final start = DateTime(today.year, today.month, today.day - 5);
      final series = event(start, yearly);
      await repository.save(series);
      await service.scheduleEventReminder(series);
      expect(ddays(), expected('event', nextYear(start)));
    });

    test('a repeat that became too frequent drops the old request', () async {
      final series = event(day(20), yearly);
      await repository.save(series);
      await service.scheduleEventReminder(series);
      final often = series.copyWith(recurrence: weekly);
      await repository.save(often);
      await service.scheduleEventReminder(often);
      expect(ddays().keys, isNot(contains('event:dday:-7')));
      expect(ddays(), hasLength(3));
    });

    test('a widget completion can find the reminders it cancels', () async {
      final start = day(20);
      await commands.save(event(start, yearly));
      expect(settings.pendingNotificationTargets(DateTime.now()).keys, [
        'event@${start.toIso8601String()}',
      ]);
    });

    test('a single event is unchanged', () async {
      final single = event(day(2), const RecurrenceRule());
      await repository.save(single);
      await service.scheduleEventReminder(single);
      expect(
        ddays(),
        expected('event', day(2))
          ..removeWhere((_, at) => !at.isAfter(DateTime.now())),
      );
      expect(settings.pendingNotificationTargets(DateTime.now()).keys, [
        'event',
      ]);
    });
  });
}
