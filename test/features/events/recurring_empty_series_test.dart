import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../support/event_command_harness.dart';

/// #1347: '이후 일정' that takes every remaining occurrence along deletes the
/// original series instead of keeping a row without occurrences.
void main() {
  final first = DateTime(2026, 6, 1, 9);
  const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily, count: 5);

  Future<EventCommandHarness> series({
    List<DateTime> excluded = const [],
    SettingsRepository Function(SharedPreferences preferences)? settings,
  }) async {
    final harness = await EventCommandHarness.create(settings: settings);
    await harness.repository.save(
      harnessEvent(
        'series',
        first,
        title: '운동',
        recurrence: daily.copyWith(excludedDates: excluded),
      ),
    );
    return harness;
  }

  Future<RecurringMoveResult> change(
    EventCommandHarness harness,
    CalendarEvent occurrence, {
    required bool edit,
  }) => edit
      ? harness.commands.editRecurringOccurrence(
          occurrence: occurrence,
          draft: EventDraft(
            title: '운동',
            memo: '물 챙기기',
            startAt: occurrence.startAt,
            endAt: occurrence.endAt,
            recurrence: occurrence.recurrence,
          ),
          scope: RecurringEditScope.future,
        )
      : harness.commands.moveRecurringOccurrence(
          occurrence: occurrence,
          targetStart: occurrence.startAt.add(const Duration(hours: 1)),
          scope: RecurringMoveScope.future,
        );

  for (final edit in [false, true]) {
    final name = edit ? 'editing' : 'moving';

    for (final (start, excluded) in [
      (first, <DateTime>[]),
      (DateTime(2026, 6, 3, 9), [DateTime(2026, 6, 1), DateTime(2026, 6, 2)]),
    ]) {
      test('$name from the first remaining occurrence, '
          '${excluded.length} excluded before it', () async {
        final harness = await series(excluded: excluded);
        final occurrence = await harness.occurrence('series', start);
        final result = await change(harness, occurrence, edit: edit);

        expect(result.followUpFailed, isFalse);
        expect(
          [for (final event in await harness.repository.search('운동')) event.id],
          [result.event.id],
        );
        expect(
          (await harness.commands.categoryEventCounts(
            EventCategory.basic,
          )).total,
          1,
        );
        for (var day = start.day; day <= 5; day++) {
          expect(await harness.titlesOn(DateTime(2026, 6, day)), ['운동']);
        }
        final source = (await harness.repository.findById('series'))!;
        expect(source.isDeleted, isTrue);
        expect(harness.sync.deletes, ['series']);
        expect(harness.sync.upserts, [result.event.id]);
        expect(harness.notifications.cancelled, contains('series'));
        expect(harness.notifications.scheduled, isNot(contains('series')));

        // The snackbar's retry runs the same change again.
        final retried = await change(harness, occurrence, edit: edit);
        expect(retried.event.id, result.event.id);
        expect(await harness.repository.search('운동'), hasLength(1));
      });
    }

    test('$name from the second occurrence keeps the first', () async {
      final harness = await series();
      final second = DateTime(2026, 6, 2, 9);
      await change(
        harness,
        await harness.occurrence('series', second),
        edit: edit,
      );
      final source = (await harness.repository.findById('series'))!;
      expect(source.isDeleted, isFalse);
      expect(source.recurrence.until, DateTime(2026, 6, 1));
      expect(await harness.repository.search('운동'), hasLength(2));
      for (var day = 1; day <= 5; day++) {
        expect(await harness.titlesOn(DateTime(2026, 6, day)), ['운동']);
      }
      expect(harness.sync.deletes, isEmpty);
    });

    test('$name keeps the series when the write fails', () async {
      final harness = await series();
      // The new series' ID is already taken by a deleted event.
      final id = const Uuid().v5(
        Namespace.url.value,
        'daily:recurrence-move:series:${first.toIso8601String()}',
      );
      await harness.repository.save(
        harnessEvent(id, first).copyWith(deletedAt: DateTime(2026, 5, 1)),
      );
      final occurrence = await harness.occurrence('series', first);
      await expectLater(
        change(harness, occurrence, edit: edit),
        throwsStateError,
      );
      final source = (await harness.repository.findById('series'))!;
      expect(source.isDeleted, isFalse);
      expect(source.recurrence.count, 5);
      expect((await harness.repository.findById(id))!.isDeleted, isTrue);
    });
  }

  test('nothing changes when the cleanup cannot be journaled', () async {
    final harness = await series(settings: _NoJournal.new);
    await expectLater(
      change(harness, await harness.occurrence('series', first), edit: false),
      throwsStateError,
    );
    expect((await harness.repository.findById('series'))!.isDeleted, isFalse);
    expect(await harness.repository.search('운동'), hasLength(1));
  });

  test(
    'a deleted series without a moved one still reports the change',
    () async {
      final harness = await series();
      final occurrence = await harness.occurrence('series', first);
      await harness.commands.delete('series');
      await expectLater(
        change(harness, occurrence, edit: false),
        throwsStateError,
      );
    },
  );
}

class _NoJournal extends SettingsRepository {
  _NoJournal(SharedPreferences preferences) : super(preferences: preferences);

  @override
  Future<void> stageEventFollowUp(
    String id,
    String token,
    List<int> reminders,
  ) async => throw StateError('journal failed');
}
