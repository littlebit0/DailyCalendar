import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/core/sync/sync_version.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_deletion.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

/// #1501: 'only this' changes that take the last occurrence away delete the
/// series instead of keeping a row without occurrences.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final days = [for (var day = 1; day <= 3; day++) DateTime(2026, 6, day, 9)];
  final rules = {
    'count': const RecurrenceRule(
      frequency: RecurrenceFrequency.daily,
      count: 3,
    ),
    'until': RecurrenceRule(
      frequency: RecurrenceFrequency.daily,
      until: DateTime(2026, 6, 3),
    ),
  };

  Future<EventCommandHarness> series(RecurrenceRule rule) async {
    final h = await EventCommandHarness.create();
    await h.repository.save(
      harnessEvent('series', days.first, title: '운동', recurrence: rule),
    );
    return h;
  }

  Future<void> expectOnly(EventCommandHarness h, int count) async {
    expect(await h.repository.search('운동'), hasLength(count));
    expect(
      (await h.commands.categoryEventCounts(EventCategory.basic)).total,
      count,
    );
  }

  for (final MapEntry(key: name, value: rule) in rules.entries) {
    test(
      'completing every occurrence ($name), then undoing the last',
      () async {
        final h = await series(rule);
        late CalendarEvent last;
        for (final (index, day) in days.indexed) {
          expect((await h.repository.findById('series'))!.isDeleted, isFalse);
          last = await h.occurrence('series', day);
          await h.commands.setCompleted(last, true);
          expect(h.sync.deletes, index == 2 ? ['series'] : isEmpty);
        }
        await expectOnly(h, 3);
        final source = (await h.repository.findById('series'))!;
        expect(source.isDeleted, isTrue);
        expect(source.syncStatus, 'pending_delete');

        // The open panel still holds the occurrence.
        expect((await h.commands.setCompleted(last, false)).completed, isFalse);
        expect(await h.titlesOn(days.last), ['운동']);
        // Also once a sync has purged the tombstone.
        await h.repository.mergeDeletionRecords([
          EventDeletion(id: 'series', deletedAt: eventChangedAt(source)),
        ]);
        expect(await h.repository.findById('series'), isNull);
        await h.commands.setCompleted(last, true);
        expect(await h.titlesOn(days.last), ['운동*']);
        await expectOnly(h, 3);
      },
    );

    test('moving every occurrence ($name), then retrying the last', () async {
      final h = await series(rule);
      late Future<RecurringMoveResult> Function() move;
      late RecurringMoveResult moved;
      for (final day in days) {
        final occurrence = await h.occurrence('series', day);
        move = () => h.commands.moveRecurringOccurrence(
          occurrence: occurrence,
          targetStart: day.add(const Duration(hours: 2)),
          scope: RecurringMoveScope.onlyThis,
        );
        moved = await move();
      }
      await expectOnly(h, 3);
      expect(h.sync.deletes, ['series']);
      expect((await move()).event.id, moved.event.id);
      await expectOnly(h, 3);
    });
  }

  for (final scope in RecurringMoveScope.values) {
    test('deleting the last occurrence ($scope) is one write', () async {
      final h = await series(rules['count']!);
      for (final day in days.take(2)) {
        await h.commands.deleteRecurringOccurrence(
          await h.occurrence('series', day),
          scope: RecurringMoveScope.onlyThis,
        );
      }
      final last = await h.occurrence('series', days.last);
      final stored = <bool>[];
      final watch = h.database
          .customSelect(
            "SELECT deleted_at IS NOT NULL AS gone FROM event_records "
            "WHERE id = 'series'",
            readsFrom: {h.database.eventRecords},
          )
          .watch()
          .listen((rows) => stored.add(rows.single.read<bool>('gone')));
      await pumpEventQueue();
      await h.commands.deleteRecurringOccurrence(last, scope: scope);
      await pumpEventQueue();
      await watch.cancel();
      expect(stored, [false, true]);
      expect(h.sync.deletes, ['series']);
      expect(h.settings.pendingEventFollowUps(), isEmpty);
      await expectOnly(h, 0);

      // A second tap on the open panel changes nothing.
      await h.commands.deleteRecurringOccurrence(last, scope: scope);
      expect(h.sync.deletes, ['series']);
    });
  }

  test('a series made longer meanwhile keeps its new occurrences', () async {
    final h = await series(rules['count']!);
    for (final day in days.take(2)) {
      await h.commands.setCompleted(await h.occurrence('series', day), true);
    }
    final last = await h.occurrence('series', days.last);
    final source = (await h.repository.findById('series'))!;
    await h.commands.save(
      source.copyWith(recurrence: source.recurrence.copyWith(count: 4)),
    );
    await h.commands.deleteRecurringOccurrence(
      last,
      scope: RecurringMoveScope.onlyThis,
    );
    expect(await h.titlesOn(days.last), isEmpty);
    expect(await h.titlesOn(DateTime(2026, 6, 4)), ['운동']);
  });

  test('a series keeps its row while one occurrence is left', () {
    CalendarEvent? recurringSeriesWithout(CalendarEvent series, DateTime day) {
      final kept = excludingOccurrence(series, day);
      return seriesHasOccurrence(kept) ? kept : null;
    }

    CalendarEvent event(RecurrenceRule rule) =>
        harnessEvent('series', days.first, recurrence: rule);
    final monthly = event(
      const RecurrenceRule(
        frequency: RecurrenceFrequency.monthly,
        byDay: ['1MO'],
        count: 2,
      ),
    );
    final first = recurringSeriesWithout(monthly, days.first)!;
    expect(recurringSeriesWithout(first, DateTime(2026, 7, 6, 9)), isNull);

    const huge = RecurrenceRule(
      frequency: RecurrenceFrequency.daily,
      count: 1000000,
    );
    expect(recurringSeriesWithout(event(huge), days.first), isNotNull);
    expect(
      recurringSeriesWithout(
        event(const RecurrenceRule(frequency: RecurrenceFrequency.daily)),
        days.first,
      ),
      isNotNull,
    );
    // No length: the last day must still count as an occurrence.
    final instant = event(rules['count']!).copyWith(endAt: days.first);
    expect(recurringSeriesWithout(instant, days.first), isNotNull);
  });
}
