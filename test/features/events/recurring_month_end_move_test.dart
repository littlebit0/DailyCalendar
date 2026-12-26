import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/recurrence_expander.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

const _monthly = RecurrenceRule(frequency: RecurrenceFrequency.monthly);
const _yearly = RecurrenceRule(frequency: RecurrenceFrequency.yearly);

/// #1499: how a moved monthly/yearly series keeps completed and deleted
/// occurrences. The rule results are in the fixture shared with Siri,
/// test/fixtures/recurrence_series_edit_cases.json.
void main() {
  // (name, start, rule, excluded, days, dates expected empty, their new date)
  final cases = [
    ('31st', DateTime(2027, 1, 31, 9), _monthly, DateTime(2027, 2, 28), -1),
    ('30th', DateTime(2027, 1, 30, 9), _monthly, DateTime(2027, 4, 30), 1),
    (
      'second Tuesday',
      DateTime(2027, 1, 12, 9),
      _monthly.copyWith(byDay: ['2TU']),
      DateTime(2027, 3, 9),
      1,
    ),
    ('12th', DateTime(2027, 1, 12, 9), _monthly, DateTime(2027, 3, 12), 1),
    ('leap day', DateTime(2028, 2, 29, 9), _yearly, DateTime(2029, 2, 28), -1),
    ('leap day', DateTime(2028, 2, 29, 9), _yearly, DateTime(2029, 2, 28), 1),
  ];

  for (final (name, start, rule, gone, days) in cases) {
    for (final completed in [true, false]) {
      for (final path in ['edit all', 'drag all', 'future from the first']) {
        test('$name moved $days, '
            '${completed ? 'completed' : 'deleted'}, $path', () async {
          final harness = await EventCommandHarness.create();
          await harness.repository.save(
            harnessEvent('series', start, title: '운동', recurrence: rule),
          );
          if (completed) {
            await harness.commands.setCompleted(
              await harness.occurrence('series', gone),
              true,
            );
          } else {
            await harness.exclude('series', gone);
          }
          final first = await harness.occurrence('series', start);
          final target = shiftCalendarDateByDays(start, days);
          final draft = EventDraft(
            title: '운동',
            startAt: target,
            endAt: target.add(const Duration(hours: 1)),
            recurrence: rule,
          );
          switch (path) {
            case 'edit all':
              await harness.commands.editRecurringOccurrence(
                occurrence: first,
                draft: draft,
                scope: RecurringEditScope.all,
              );
            case 'drag all':
              await harness.commands.save(
                moveCalendarSeries(
                  (await harness.repository.findById('series'))!,
                  occurrenceStart: first.startAt,
                  targetStart: target,
                ),
              );
            case _:
              await harness.commands.moveRecurringOccurrence(
                occurrence: first,
                targetStart: target,
                scope: RecurringMoveScope.future,
              );
          }
          // The whole month: whatever date the moved occurrence would have.
          final month = await harness.repository.eventsInRange(
            DateTime(gone.year, gone.month),
            DateTime(gone.year, gone.month + 1),
          );
          expect(
            [for (final event in month) (event.startAt.day, event.completed)],
            [if (completed) (gone.day, true)],
          );
          // The neighbouring occurrences are still there.
          final all = await harness.repository.eventsInRange(
            start.subtract(const Duration(days: 40)),
            DateTime(gone.year + 2),
          );
          expect(all.where((event) => !event.completed).length, greaterThan(1));
        });
      }
    }
  }

  test('a later split keeps the excluded month and the last occurrence', () {
    final base = harnessEvent(
      'series',
      DateTime(2027, 1, 31, 9),
      recurrence: _monthly.copyWith(
        until: DateTime(2027, 9, 30),
        excludedDates: [DateTime(2027, 2, 28), DateTime(2027, 6, 30)],
      ),
    );
    final occurrence = base.copyWith(
      startAt: DateTime(2027, 3, 31, 9),
      endAt: DateTime(2027, 3, 31, 10),
    );
    final rule = recurrenceRuleForMovedFuture(
      base: base,
      occurrence: occurrence,
      targetDate: DateTime(2027, 3, 30),
    );
    expect(rule.excludedDates, [DateTime(2027, 6, 30)]);
    expect(
      _days(base.copyWith(startAt: DateTime(2027, 3, 30, 9), recurrence: rule)),
      ['3-30', '4-30', '5-30', '7-30', '8-30', '9-30'],
    );
  });

  test('every end keeps the number of occurrences', () {
    for (final (start, rule) in [
      for (final day in [28, 29, 30, 31]) (DateTime(2027, 1, day, 9), _monthly),
      (DateTime(2028, 2, 29, 9), _yearly),
    ]) {
      for (var offset = 0; offset < 500; offset += 3) {
        final base = harnessEvent(
          'series',
          start,
          recurrence: rule.copyWith(
            until: DateTime(start.year, start.month, start.day + offset),
          ),
        );
        for (final days in [-4, -1, 1, 3, 10]) {
          final moved = moveCalendarSeries(
            base,
            occurrenceStart: start,
            targetStart: shiftCalendarDateByDays(start, days),
          );
          expect(
            _days(moved).length,
            _days(base).length,
            reason: '$start until ${base.recurrence.until} moved $days',
          );
        }
      }
    }
  });
}

List<String> _days(CalendarEvent event) => [
  for (final item in RecurrenceExpander().expand(
    event.copyWith(endAt: event.startAt.add(const Duration(hours: 1))),
    DateTime(2026),
    DateTime(2040),
  ))
    '${item.startAt.month}-${item.startAt.day}',
];
