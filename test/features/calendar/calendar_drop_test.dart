import 'dart:async';

import 'package:daily/core/calendar/calendar_event_ordering.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/calendar/presentation/calendar_drop_handler.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Events extends Fake implements EventRepository {
  _Events(Iterable<CalendarEvent> events)
    : stored = {for (final event in events) event.id: event};

  final Map<String, CalendarEvent> stored;
  int writes = 0;

  @override
  Future<List<CalendarEvent>> allEventsForSync() async =>
      stored.values.toList();

  @override
  Future<List<CalendarEvent>> eventsInRange(DateTime start, DateTime end) =>
      allEventsForSync();

  @override
  Future<CalendarEvent?> findById(String id) async => stored[id];

  @override
  Future<void> save(CalendarEvent event) async {
    writes++;
    stored[event.id] = event;
  }

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async {
    writes++;
    return [
      for (final incoming in remoteEvents)
        EventRestoreMutation(
          previous: stored[incoming.id],
          current: stored[incoming.id] = resolve(stored[incoming.id], incoming),
        ),
    ];
  }
}

class _Notifications extends Fake implements NotificationService {
  int failures = 0;
  final scheduled = <String>{};

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {
    if (failures > 0) {
      failures--;
      throw StateError('notification service unavailable');
    }
    scheduled.add(event.id);
  }

  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {}
}

class _Sync extends Fake implements SyncService {
  @override
  Future<void> queueEventUpsert(CalendarEvent event) async {}

  @override
  Future<void> queueSettingsBackup() async {}
}

/// Covers what a drop does after the event moved (#1546).
void main() {
  CalendarEvent event(
    String id,
    DateTime start, {
    RecurrenceRule recurrence = const RecurrenceRule(),
  }) => CalendarEvent(
    id: id,
    title: id,
    startAt: start,
    endAt: start.add(const Duration(hours: 1)),
    allDay: false,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: DateTime(2026, 7),
    updatedAt: DateTime(2026, 7),
    recurrence: recurrence,
  );

  Future<
    ({
      BuildContext context,
      WidgetRef ref,
      _Events events,
      _Notifications notifications,
      SettingsRepository settings,
    })
  >
  pumpHost(
    WidgetTester tester,
    List<CalendarEvent> stored, {
    AppSettings Function(AppSettings settings)? change,
    ValueListenable<String?>? requiredUpdate,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    if (change != null) await settings.save(change(settings.load()));
    final events = _Events(stored);
    final notifications = _Notifications();
    late BuildContext hostContext;
    late WidgetRef hostRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          eventRepositoryProvider.overrideWithValue(events),
          syncServiceProvider.overrideWithValue(_Sync()),
          eventCommandServiceProvider.overrideWithValue(
            EventCommandService(
              repository: events,
              settingsRepository: settings,
              notificationService: notifications,
              syncService: _Sync(),
            ),
          ),
          if (requiredUpdate != null)
            requiredUpdateVersionProvider.overrideWithValue(requiredUpdate),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                hostContext = context;
                hostRef = ref;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    return (
      context: hostContext,
      ref: hostRef,
      events: events,
      notifications: notifications,
      settings: settings,
    );
  }

  testWidgets('moving the whole series also moves its end and excluded days', (
    tester,
  ) async {
    // Mondays from 2026-07-06; the second one was removed.
    final series = event(
      'weekly',
      DateTime(2026, 7, 6, 9),
      recurrence: RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        until: DateTime(2026, 8, 31),
        excludedDates: [DateTime(2026, 7, 13)],
      ),
    );
    final host = await pumpHost(tester, [series]);
    final occurrence = series.copyWith(
      occurrenceId: 'weekly@2026-07-20T09:00:00.000',
      startAt: DateTime(2026, 7, 20, 9),
      endAt: DateTime(2026, 7, 20, 10),
    );
    unawaited(
      debugDropCalendarEventOnDate(
        host.context,
        host.ref,
        occurrence,
        DateTime(2026, 7, 22),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('전체 반복'));
    await tester.pumpAndSettle();

    final moved = host.events.stored['weekly']!;
    expect(moved.startAt, DateTime(2026, 7, 8, 9));
    expect(moved.recurrence.until, DateTime(2026, 9, 2));
    expect(moved.recurrence.excludedDates, [DateTime(2026, 7, 15)]);
  });

  testWidgets('a drop is inserted into the order the user made for that day', (
    tester,
  ) async {
    final day = DateTime(2026, 7, 21);
    final a = event('a', DateTime(2026, 7, 21, 9));
    final b = event('b', DateTime(2026, 7, 21, 10));
    final c = event('c', DateTime(2026, 7, 21, 11));
    final dropped = event('dropped', DateTime(2026, 7, 20, 9));
    final host = await pumpHost(
      tester,
      [a, b, c, dropped],
      change: (settings) => settings.copyWith(
        calendarManualEventOrders: {
          calendarDateKey(day): CalendarManualEventOrder(
            eventKeys: [c, a, b].map(calendarEventOrderKey).toList(),
            updatedAt: DateTime(2026, 7),
            deviceId: 'device',
          ),
        },
      ),
    );
    await debugDropCalendarEventOnDate(
      host.context,
      host.ref,
      dropped,
      day,
      targetIndex: 1,
    );
    await tester.pumpAndSettle();
    expect(
      host.settings
          .load()
          .calendarManualEventOrders[calendarDateKey(day)]!
          .eventKeys,
      [
        for (final id in ['c', 'dropped', 'a', 'b'])
          calendarEventOrderKey(host.events.stored[id]!),
      ],
    );
  });

  for (final scope in ['이 일정만', '이 일정과 이후 일정']) {
    testWidgets('a failed reminder after moving "$scope" is retried later', (
      tester,
    ) async {
      final series = event(
        'weekly',
        DateTime(2026, 7, 6, 9),
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      );
      final host = await pumpHost(tester, [series]);
      host.notifications.failures = 2;
      final occurrence = series.copyWith(
        occurrenceId: 'weekly@2026-07-20T09:00:00.000',
        startAt: DateTime(2026, 7, 20, 9),
        endAt: DateTime(2026, 7, 20, 10),
      );
      unawaited(
        debugDropCalendarEventOnDate(
          host.context,
          host.ref,
          occurrence,
          DateTime(2026, 7, 22),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(scope));
      await tester.pumpAndSettle();

      // The move itself is stored.
      final moved = host.events.stored.values.singleWhere(
        (stored) => stored.id != series.id,
      );
      expect(moved.startAt, DateTime(2026, 7, 22, 9));
      // The failed reminders stay queued until a retry schedules them.
      expect(host.notifications.scheduled, isEmpty);
      await host.ref.read(eventCommandServiceProvider).retryPendingFollowUps();
      expect(host.notifications.scheduled, {series.id, moved.id});
    });
  }

  testWidgets('an update found while a plain date drop loads stops the save', (
    tester,
  ) async {
    final plain = event('plain', DateTime(2026, 7, 20, 9));
    final required = ValueNotifier<String?>(null);
    addTearDown(required.dispose);
    final host = await pumpHost(tester, [plain], requiredUpdate: required);
    final drop = debugDropCalendarEventOnDate(
      host.context,
      host.ref,
      plain,
      DateTime(2026, 7, 22),
    );
    // The drop is now reading the day's events.
    required.value = '4.1.0';
    await tester.pumpAndSettle();
    await drop;
    expect(host.events.writes, 0);
    expect(find.text('업데이트가 필요해요'), findsOneWidget);
  });
}
