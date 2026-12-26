import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

/// #1581: a moved series brings a new occurrence to a start whose earlier
/// occurrence was already completed.
void main() {
  final first = DateTime(2027, 1, 4, 9);
  final day = DateTime(2027, 1, 7, 9);

  /// Completes 7 January, applies [change] to that completed event, then moves
  /// the whole series one day later. Returns the completed event as it was
  /// stored before the new occurrence is completed.
  Future<(EventCommandHarness, CalendarEvent)> prepare(
    String change, {
    RecurrenceRule rule = const RecurrenceRule(
      frequency: RecurrenceFrequency.daily,
    ),
  }) async {
    final harness = await EventCommandHarness.create();
    await harness.repository.save(
      harnessEvent('series', first, title: '운동', recurrence: rule),
    );
    final old = await harness.commands.setCompleted(
      await harness.occurrence('series', day),
      true,
    );
    switch (change) {
      case 'moved':
        await harness.commands.save(
          old.copyWith(
            startAt: DateTime(2027, 1, 9, 9),
            endAt: DateTime(2027, 1, 9, 10),
          ),
        );
      case 'deleted' || 'compacted':
        await harness.commands.delete(old.id);
        if (change == 'compacted') {
          await harness.repository.compactDeletedEvents(DateTime(2027, 1, 8));
          expect(await harness.repository.findById(old.id), isNull);
        }
      case 'reopened and renamed':
        final reopened = await harness.commands.setCompleted(old, false);
        await harness.commands.save(reopened.copyWith(title: '병원'));
      case 'untouched':
        break;
    }
    final edited = await harness.occurrence('series', DateTime(2027, 1, 8));
    await harness.commands.editRecurringOccurrence(
      occurrence: edited,
      draft: EventDraft(
        title: '운동',
        startAt: DateTime(2027, 1, 9, 9),
        endAt: DateTime(2027, 1, 9, 10),
        recurrence: edited.recurrence,
      ),
      scope: RecurringEditScope.all,
    );
    return (harness, old);
  }

  Object? fingerprint(CalendarEvent? event) => event == null
      ? null
      : (event.title, event.startAt, event.completed, event.isDeleted);

  for (final (change, others) in [
    ('moved', <String>[]),
    ('deleted', <String>[]),
    ('compacted', <String>[]),
    ('reopened and renamed', ['병원']),
    ('untouched', ['운동*']),
  ]) {
    test('the new occurrence completes when the old one was $change', () async {
      final (harness, old) = await prepare(change);
      final before = fingerprint(await harness.repository.findById(old.id));
      final occurrence = await harness.occurrence('series', day);

      final saved = await harness.commands.setCompleted(occurrence, true);

      expect(saved.id, isNot(old.id));
      expect(await harness.titlesOn(day), [...others, '운동*']..sort());
      expect(fingerprint(await harness.repository.findById(old.id)), before);

      // A repeated request, and two at once, find the same event.
      final rows = (await harness.repository.allEventsForSync()).length;
      expect(
        (await harness.commands.setCompleted(occurrence, true)).id,
        saved.id,
      );
      await Future.wait([
        for (var i = 0; i < 2; i++)
          harness.commands.setCompleted(occurrence, true),
      ]);
      expect((await harness.repository.allEventsForSync()).length, rows);

      // Undo, both as the detail sheet does it and from the old occurrence.
      for (final target in [saved, occurrence]) {
        await harness.commands.setCompleted(target, false);
        expect(await harness.titlesOn(day), [...others, '운동']..sort());
        await harness.commands.setCompleted(target, true);
        expect(await harness.titlesOn(day), [...others, '운동*']..sort());
      }
      expect(fingerprint(await harness.repository.findById(old.id)), before);
      expect((await harness.repository.allEventsForSync()).length, rows);
    });
  }

  test('two first requests at once store one event', () async {
    final (harness, _) = await prepare('moved');
    final occurrence = await harness.occurrence('series', day);
    final saved = await Future.wait([
      for (var i = 0; i < 2; i++)
        harness.commands.setCompleted(occurrence, true),
    ]);
    expect(saved.map((event) => event.id).toSet(), hasLength(1));
    expect(await harness.titlesOn(day), ['운동*']);
  });

  test('a series moved by whole weeks behaves the same', () async {
    final harness = await EventCommandHarness.create();
    await harness.repository.save(
      harnessEvent(
        'series',
        first,
        title: '운동',
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      ),
    );
    final second = DateTime(2027, 1, 11, 9);
    final old = await harness.commands.setCompleted(
      await harness.occurrence('series', second),
      true,
    );
    await harness.commands.delete(old.id);
    final edited = await harness.occurrence('series', first);
    await harness.commands.editRecurringOccurrence(
      occurrence: edited,
      draft: EventDraft(
        title: '운동',
        startAt: second,
        endAt: second.add(const Duration(hours: 1)),
        recurrence: edited.recurrence,
      ),
      scope: RecurringEditScope.all,
    );
    await harness.commands.setCompleted(
      await harness.occurrence('series', second),
      true,
    );
    expect(await harness.titlesOn(second), ['운동*']);
  });
}
