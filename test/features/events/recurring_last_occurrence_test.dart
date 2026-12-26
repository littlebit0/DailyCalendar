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

  test('a series keeps its row while one occurrence is left', () {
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
