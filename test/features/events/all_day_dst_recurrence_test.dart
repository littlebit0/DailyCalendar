import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

/// #1349: an all-day occurrence keeps its calendar days across a
/// daylight-saving change. CI also runs this file in America/New_York, where
/// 2026-03-08 has 23 hours and 2026-11-01 has 25.
void main() {
  const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);

  Future<EventCommandHarness> series(
    DateTime start,
    DateTime end, {
    bool allDay = true,
  }) async {
    final harness = await EventCommandHarness.create();
    await harness.repository.save(
      harnessEvent(
        'series',
        start,
        recurrence: weekly,
      ).copyWith(endAt: end, allDay: allDay),
    );
    return harness;
  }

  Future<CalendarEvent> stored(EventCommandHarness harness, String id) async =>
      (await harness.repository.findById(id))!;

  void expectSpan(CalendarEvent event, DateTime start, DateTime end) {
    expect((event.startAt, event.endAt), (start, end));
  }

  for (final (name, first, day) in [
    ('25-hour', DateTime(2026, 10, 24), DateTime(2026, 10, 31)),
    ('after a 23-hour', DateTime(2026, 3, 7), DateTime(2026, 3, 14)),
    ('23-hour', DateTime(2026, 2, 28), DateTime(2026, 3, 7)),
  ]) {
    test('completing an occurrence, $name day', () async {
      final harness = await series(
        first,
        DateTime(first.year, first.month, first.day + 2),
      );
      final done = await harness.commands.setCompleted(
        await harness.occurrence('series', day),
        true,
      );
      expectSpan(
        await stored(harness, done.id),
        day,
        DateTime(day.year, day.month, day.day + 2),
      );
    });
  }

  for (final scope in RecurringMoveScope.values) {
    test('moving ${scope.name} off the change', () async {
      final harness = await series(
        DateTime(2026, 10, 24),
        DateTime(2026, 10, 26),
      );
      final moved = await harness.commands.moveRecurringOccurrence(
        occurrence: await harness.occurrence('series', DateTime(2026, 10, 31)),
        targetStart: DateTime(2026, 11, 3),
        scope: scope,
      );
      expectSpan(
        await stored(harness, moved.event.id),
        DateTime(2026, 11, 3),
        DateTime(2026, 11, 5),
      );
    });
  }

  test('renaming every occurrence of a series that starts on it', () async {
    final harness = await series(
      DateTime(2026, 10, 31),
      DateTime(2026, 11, 2),
    );
    final occurrence = await harness.occurrence(
      'series',
      DateTime(2026, 11, 7),
    );
    await harness.commands.editRecurringOccurrence(
      occurrence: occurrence,
      draft: EventDraft(
        title: '새 제목',
        startAt: occurrence.startAt,
        endAt: occurrence.endAt,
        allDay: true,
        recurrence: occurrence.recurrence,
      ),
      scope: RecurringEditScope.all,
    );
    final saved = await stored(harness, 'series');
    expect(saved.title, '새 제목');
    expectSpan(saved, DateTime(2026, 10, 31), DateTime(2026, 11, 2));
  });

  test('moving every occurrence onto it', () async {
    final harness = await series(
      DateTime(2026, 10, 24),
      DateTime(2026, 10, 26),
    );
    await harness.commands.moveRecurringSeries(
      occurrence: await harness.occurrence('series', DateTime(2026, 10, 24)),
      targetStart: DateTime(2026, 10, 31),
    );
    expectSpan(
      await stored(harness, 'series'),
      DateTime(2026, 10, 31),
      DateTime(2026, 11, 2),
    );
  });

  test('a widget completion targets the same days', () async {
    final harness = await series(
      DateTime(2026, 10, 24),
      DateTime(2026, 10, 26),
    );
    final start = DateTime(2026, 10, 31);
    final target = CalendarWidgetTodoAction(
      token: 'token',
      eventId: 'series',
      completed: true,
      occurrenceId: 'series@${start.toIso8601String()}',
    ).targetFor(await stored(harness, 'series'))!;
    expectSpan(target, start, DateTime(2026, 11, 2));
  });

  test('a timed occurrence keeps its elapsed time', () async {
    final harness = await series(
      DateTime(2026, 10, 24, 22),
      DateTime(2026, 10, 25, 4),
      allDay: false,
    );
    final start = DateTime(2026, 10, 31, 22);
    final done = await harness.commands.setCompleted(
      await harness.occurrence('series', start),
      true,
    );
    expectSpan(
      await stored(harness, done.id),
      start,
      start.add(const Duration(hours: 6)),
    );
  });

  test('a one-day occurrence stays one day', () async {
    final harness = await series(
      DateTime(2026, 10, 25),
      DateTime(2026, 10, 26),
    );
    final done = await harness.commands.setCompleted(
      await harness.occurrence('series', DateTime(2026, 11, 1)),
      true,
    );
    expectSpan(
      await stored(harness, done.id),
      DateTime(2026, 11, 1),
      DateTime(2026, 11, 2),
    );
  });
}
