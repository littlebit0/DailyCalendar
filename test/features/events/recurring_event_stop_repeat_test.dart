import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

/// #1582: '반복 없음' saved for '전체 반복' leaves one event on the edited date.
void main() {
  final first = DateTime(2027, 1, 4, 9);
  final edited = DateTime(2027, 1, 18, 9);
  const rules = {
    'weekly': RecurrenceRule(frequency: RecurrenceFrequency.weekly),
    'daily': RecurrenceRule(frequency: RecurrenceFrequency.daily),
    'weekly Mon/Tue': RecurrenceRule(
      frequency: RecurrenceFrequency.weekly,
      byDay: ['MO', 'TU'],
    ),
    'weekly five times': RecurrenceRule(
      frequency: RecurrenceFrequency.weekly,
      count: 5,
    ),
  };

  for (final rule in rules.entries) {
    for (final (before, expectedFirst) in [
      ('completed', ['운동*']),
      ('deleted', <String>[]),
      ('untouched', <String>[]),
    ]) {
      test('${rule.key}, first occurrence $before', () async {
        final harness = await EventCommandHarness.create();
        await harness.repository.save(
          harnessEvent('series', first, title: '운동', recurrence: rule.value),
        );
        if (before == 'completed') {
          await harness.commands.setCompleted(
            await harness.occurrence('series', first),
            true,
          );
        } else if (before == 'deleted') {
          await harness.exclude('series', first);
        }

        await harness.commands.editRecurringOccurrence(
          occurrence: await harness.occurrence('series', edited),
          draft: EventDraft(
            title: '필라테스',
            startAt: DateTime(2027, 1, 18, 19),
            endAt: DateTime(2027, 1, 18, 21),
            category: EventCategory.other,
          ),
          scope: RecurringEditScope.all,
        );

        expect(await harness.titlesOn(first), expectedFirst);
        expect(await harness.titlesOn(edited), ['필라테스']);
        final kept = (await harness.repository.findById('series'))!;
        expect(kept.startAt, DateTime(2027, 1, 18, 19));
        expect(kept.endAt, DateTime(2027, 1, 18, 21));
        expect(kept.category, EventCategory.other);
        expect(kept.recurrence.isRepeating, isFalse);
        expect(
          await harness.repository.eventsInRange(
            DateTime(2027),
            DateTime(2028),
          ),
          hasLength(expectedFirst.length + 1),
        );
      });
    }
  }

  test(
    'a series that keeps repeating still moves from its first date',
    () async {
      final harness = await EventCommandHarness.create();
      await harness.repository.save(
        harnessEvent('series', first, recurrence: rules['weekly']!),
      );
      final occurrence = await harness.occurrence('series', edited);
      await harness.commands.editRecurringOccurrence(
        occurrence: occurrence,
        draft: EventDraft(
          title: 'series',
          startAt: DateTime(2027, 1, 19, 10),
          endAt: DateTime(2027, 1, 19, 11),
          recurrence: occurrence.recurrence,
        ),
        scope: RecurringEditScope.all,
      );
      expect(
        (await harness.repository.findById('series'))!.startAt,
        DateTime(2027, 1, 5, 10),
      );
    },
  );
}
