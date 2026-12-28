import 'package:daily/core/calendar/detached_occurrence_id.dart';
import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

/// #1580: completing and moving an occurrence give the event it becomes the
/// same ID, and completions stored under the older ID are still found.
void main() {
  final first = DateTime(2026, 12, 7, 10);
  final day = DateTime(2026, 12, 14, 10);
  final other = DateTime(2026, 12, 21, 10);
  const rule = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
  late EventCommandHarness harness;

  Future<void> store(CalendarEvent event) => harness.repository.save(event);
  Future<void> storeSeries({List<DateTime> excluded = const []}) => store(
    harnessEvent(
      'series',
      first,
      title: '회의',
      recurrence: rule.copyWith(excludedDates: excluded),
    ),
  );
  CalendarEvent done(DateTime start, {String? id}) => harnessEvent(
    id ?? legacyCompletionId('series', start),
    start,
    title: '회의',
  ).copyWith(completed: true);
  DateTime date(DateTime value) => DateTime(value.year, value.month, value.day);
  Future<int> rows() async =>
      (await harness.repository.allEventsForSync()).length;

  setUp(() async => harness = await EventCommandHarness.create());

  test('completing and moving use one ID', () async {
    await storeSeries();
    final completed = await harness.commands.setCompleted(
      await harness.occurrence('series', day),
      true,
    );
    expect(completed.id, detachedOccurrenceId('series', day));
    final moved = await harness.commands.moveRecurringOccurrence(
      occurrence: await harness.occurrence('series', other),
      targetStart: DateTime(2026, 12, 22, 10),
      scope: RecurringMoveScope.onlyThis,
    );
    expect(moved.event.id, detachedOccurrenceId('series', other));
  });

  test('a completion made before the update is undone and redone', () async {
    await storeSeries();
    final occurrence = await harness.occurrence('series', day);
    await storeSeries(excluded: [date(day)]);
    await store(done(day));
    for (final completed in [false, true]) {
      final saved = await harness.commands.setCompleted(occurrence, completed);
      expect(saved.id, legacyCompletionId('series', day));
      expect(await harness.titlesOn(day), [completed ? '회의*' : '회의']);
    }
    expect(await rows(), 2);
  });

  test('undoing a purged completion does not touch an older one', () async {
    await storeSeries();
    final occurrence = await harness.occurrence('series', day);
    await storeSeries(excluded: [date(day)]);
    await store(done(day).copyWith(title: '병원'));
    final shared = done(day, id: detachedOccurrenceId('series', day));
    await store(
      shared.copyWith(deletedAt: shared.updatedAt, syncStatus: 'synced'),
    );
    await harness.repository.compactDeletedEvents(DateTime(2030));
    expect(await harness.repository.findById(shared.id), isNull);
    await expectLater(
      harness.commands.setCompleted(occurrence, false),
      throwsStateError,
    );
    expect(await harness.titlesOn(day), ['병원*']);
  });

  final later = DateTime(2026, 2);
  final deletedLater = DateTime(2026, 2, 2);
  for (final (name, title, deletedAt, refused) in [
    ('merged', '회의', later, false),
    // The one that stayed was changed on another device after that.
    ('merged and changed', '병원', later, false),
    ('same', '회의', deletedLater, false),
    ('other', '병원', deletedLater, true),
  ]) {
    test('undoing beside a later deleted completion, $name', () async {
      await storeSeries();
      final occurrence = await harness.occurrence('series', day);
      await storeSeries(excluded: [date(day)]);
      await store(done(day, id: detachedOccurrenceId('series', day)));
      await store(
        done(day).copyWith(
          title: title,
          createdAt: later,
          updatedAt: deletedAt,
          deletedAt: deletedAt,
        ),
      );
      final undo = harness.commands.setCompleted(occurrence, false);
      refused ? await expectLater(undo, throwsStateError) : await undo;
      expect(await harness.titlesOn(day), [refused ? '회의*' : '회의']);
    });
  }

  for (final (name, id) in [
    ('older', legacyCompletionId('series', day)),
    ('shared', detachedOccurrenceId('series', day)),
  ]) {
    test('a completed day that came back stays one event, $name ID', () async {
      await storeSeries(excluded: [date(other)]);
      await store(done(day, id: id));
      await store(done(other));
      expect(await harness.titlesOn(day), ['회의', '회의*']);
      final saved = await harness.commands.setCompleted(
        await harness.occurrence('series', day),
        true,
      );
      expect(saved.id, id);
      expect(await harness.titlesOn(day), ['회의*']);
      expect(await rows(), 3);
    });
  }

  test('a changed completed event is kept beside the new one', () async {
    await storeSeries();
    await store(done(day).copyWith(title: '병원'));
    await harness.commands.setCompleted(
      await harness.occurrence('series', day),
      true,
    );
    expect(await harness.titlesOn(day), ['병원*', '회의*']);
  });

  test('a completed event with a changed memo is kept too', () async {
    await storeSeries();
    await store(done(day).copyWith(memo: '자료 준비'));
    final saved = await harness.commands.setCompleted(
      await harness.occurrence('series', day),
      true,
    );
    expect(saved.memo, isNull);
    expect(await harness.titlesOn(day), ['회의*', '회의*']);
  });

  test('an edit from before an undone completion is refused', () async {
    await storeSeries();
    final occurrence = await harness.occurrence('series', day);
    await harness.commands.setCompleted(occurrence, true);
    await harness.commands.setCompleted(occurrence, false);
    await expectLater(
      harness.commands.editRecurringOccurrence(
        occurrence: occurrence,
        draft: EventDraft(
          title: '병원',
          startAt: occurrence.startAt,
          endAt: occurrence.endAt,
        ),
        scope: RecurringEditScope.onlyThis,
      ),
      throwsStateError,
    );
    expect(await harness.titlesOn(day), ['회의']);

    // The same request again after it was stored is not refused.
    final next = await harness.occurrence('series', other);
    for (var i = 0; i < 2; i++) {
      final result = await harness.commands.editRecurringOccurrence(
        occurrence: next,
        draft: EventDraft(
          title: '병원',
          startAt: next.startAt,
          endAt: next.endAt,
        ),
        scope: RecurringEditScope.onlyThis,
      );
      expect(result.event.title, '병원');
    }
    expect(await harness.titlesOn(other), ['병원']);
  });

  for (final scope in [
    RecurringMoveScope.onlyThis,
    RecurringMoveScope.future,
  ]) {
    test(
      'a move from before an undone completion is refused, $scope',
      () async {
        await storeSeries();
        final occurrence = await harness.occurrence('series', day);
        await harness.commands.setCompleted(occurrence, true);
        await harness.commands.setCompleted(occurrence, false);
        await expectLater(
          harness.commands.moveRecurringOccurrence(
            occurrence: occurrence,
            targetStart: DateTime(2026, 12, 15, 10),
            scope: scope,
          ),
          throwsStateError,
        );
        expect(await harness.titlesOn(day), ['회의']);
      },
    );

    test('a late completion does not touch what was moved, $scope', () async {
      await storeSeries();
      final occurrence = await harness.occurrence('series', day);
      final target = DateTime(2026, 12, 15, 10);
      final moved = await harness.commands.moveRecurringOccurrence(
        occurrence: occurrence,
        targetStart: target,
        scope: scope,
      );
      await expectLater(
        harness.commands.setCompleted(occurrence, true),
        throwsStateError,
      );
      final stored = await harness.repository.findById(moved.event.id);
      expect(stored!.completed, isFalse);
      expect(stored.startAt, target);
    });

    test('a late move does not pass for done after a completion, '
        '$scope', () async {
      await storeSeries();
      final occurrence = await harness.occurrence('series', day);
      await harness.commands.setCompleted(occurrence, true);
      await expectLater(
        harness.commands.moveRecurringOccurrence(
          occurrence: occurrence,
          targetStart: DateTime(2026, 12, 15, 10),
          scope: scope,
        ),
        throwsStateError,
      );
      expect(await harness.titlesOn(day), ['회의*']);
    });
  }
}
