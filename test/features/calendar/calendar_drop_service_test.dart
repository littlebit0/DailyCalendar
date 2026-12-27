import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/application/calendar_drop_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

/// The save of a drop without the calendar page (#1379).
void main() {
  final day = DateTime(2027, 3, 17);
  final target = DateTime(2027, 3, 19);
  const dayKey = '2027-03-17';
  const targetKey = '2027-03-19';
  DateTime at(DateTime date, int hour) =>
      DateTime(date.year, date.month, date.day, hour);

  late EventCommandHarness harness;
  late ProviderContainer container;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    harness = await EventCommandHarness.create();
    container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(harness.settings),
        eventRepositoryProvider.overrideWithValue(harness.repository),
        eventCommandServiceProvider.overrideWithValue(harness.commands),
        syncServiceProvider.overrideWithValue(harness.sync),
      ],
    );
    addTearDown(container.dispose);
  });

  CalendarManualEventOrder order(List<String> keys) => CalendarManualEventOrder(
    eventKeys: keys,
    updatedAt: DateTime(2027),
    deviceId: 'test',
  );

  Map<String, List<String>> savedOrders() => {
    for (final entry
        in harness.settings.load().calendarManualEventOrders.entries)
      entry.key: entry.value.eventKeys,
  };

  Future<AppSettings> storeOrders(Map<String, List<String>> orders) async {
    await harness.settings.updateLatest(
      (latest) => latest.copyWith(
        calendarManualEventOrders: {
          for (final entry in orders.entries) entry.key: order(entry.value),
        },
      ),
    );
    return harness.settings.load();
  }

  group('a recurring move', () {
    late CalendarEvent dragged;

    setUp(() async {
      await harness.repository.save(
        harnessEvent(
          'event',
          at(day, 9),
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.daily,
            count: 2,
          ),
        ),
      );
      dragged = await harness.occurrence('event', day);
    });

    Future<CalendarEvent?> move(
      RecurringDragScope scope, {
      bool blocked = false,
    }) => moveRecurringCalendarEvent(
      container,
      dragged,
      target,
      scope,
      blockedByUpdate: () => blocked,
    );

    test('of one occurrence leaves the others', () async {
      final moved = await move(RecurringDragScope.onlyThis);
      expect(moved!.startAt, at(target, 9));
      expect(moved.recurrence.isRepeating, isFalse);
      expect(await harness.titlesOn(day), isEmpty);
      expect(await harness.titlesOn(DateTime(2027, 3, 18)), ['event']);
      expect(await harness.titlesOn(target), ['event']);
    });

    test('of the whole series returns the moved occurrence', () async {
      final moved = await move(RecurringDragScope.all);
      expect(moved!.id, 'event');
      expect(moved.startAt, at(target, 9));
      expect(moved.endAt, at(target, 10));
      expect(await harness.titlesOn(day), isEmpty);
      expect(await harness.titlesOn(target), ['event']);
      expect(await harness.titlesOn(DateTime(2027, 3, 20)), ['event']);
    });

    test('blocked by a required update writes nothing', () async {
      expect(await move(RecurringDragScope.all, blocked: true), isNull);
      expect(await harness.titlesOn(day), ['event']);
      expect(harness.sync.upserts, isEmpty);
    });

    test('of a series that is gone reports it', () async {
      await harness.repository.hardDelete('event');
      await expectLater(
        move(RecurringDragScope.all),
        throwsA(isA<EventEditTargetGone>()),
      );
    });
  });

  group('the order after a drop', () {
    final event = harnessEvent('event', at(day, 9));
    final moved = harnessEvent('event', at(target, 9));
    final first = harnessEvent('first', at(target, 8));
    final last = harnessEvent('last', at(target, 12));

    test('takes the event out of one day and into the other', () async {
      final settings = await storeOrders({
        dayKey: ['other', 'event'],
      });
      await saveCalendarManualOrderAfterDrop(
        container,
        sourceDate: day,
        targetDate: target,
        targetIndex: 1,
        originalEvent: event,
        movedEvent: moved,
        visibleEvents: [event, first, last],
        settings: settings,
      );
      expect(savedOrders(), {
        dayKey: ['other'],
        targetKey: ['first', 'event', 'last'],
      });
      expect(
        container
            .read(appSettingsProvider)
            .calendarManualEventOrders[targetKey]!
            .eventKeys,
        ['first', 'event', 'last'],
      );
    });

    test('keeps another day changed since the drag began', () async {
      final settings = harness.settings.load();
      await storeOrders({
        '2027-04-01': ['merged'],
      });
      await saveCalendarManualOrderAfterDrop(
        container,
        sourceDate: day,
        targetDate: target,
        targetIndex: 0,
        originalEvent: event,
        movedEvent: moved,
        visibleEvents: [event, first],
        settings: settings,
      );
      expect(savedOrders(), {
        '2027-04-01': ['merged'],
        targetKey: ['event', 'first'],
      });
    });

    Future<void> timeDrop(AppSettings settings) =>
        saveCalendarOrderAfterTimeDrop(
          container,
          sourceDate: day,
          targetDate: target,
          originalEvent: event,
          movedEvent: moved,
          visibleEvents: [event, first, last],
          settings: settings,
        );

    test('on a time is not created for a day without one', () async {
      await timeDrop(harness.settings.load());
      expect(savedOrders(), isEmpty);
    });

    test('on a time follows the order the day already has', () async {
      await timeDrop(
        await storeOrders({
          targetKey: ['first', 'last'],
        }),
      );
      expect(savedOrders(), {
        targetKey: ['first', 'event', 'last'],
      });
    });
  });
}
