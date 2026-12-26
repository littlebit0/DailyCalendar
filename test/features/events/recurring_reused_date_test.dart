import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

EventDraft _draft(
  CalendarEvent event, {
  String? title,
  DateTime? start,
  RecurrenceRule? recurrence,
}) => EventDraft(
  title: title ?? event.title,
  startAt: start ?? event.startAt,
  endAt: (start ?? event.startAt).add(const Duration(hours: 1)),
  recurrence: recurrence ?? event.recurrence,
);

/// #1355: an occurrence that comes back to a date where an earlier one was
/// changed, moved or split off can be changed itself.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final first = DateTime(2027, 1, 4, 9);
  DateTime at(int day) => DateTime(2027, 1, day, 9);

  Future<EventCommandHarness> series(RecurrenceRule rule) async {
    final h = await EventCommandHarness.create();
    await h.repository.save(
      harnessEvent('series', first, title: '운동', recurrence: rule),
    );
    return h;
  }

  /// Changes the occurrence on [day] twice, as a retry does.
  Future<void> expectEditable(
    EventCommandHarness h,
    int day,
    RecurringEditScope scope,
  ) async {
    final occurrence = await h.occurrence('series', at(day));
    Future<RecurringMoveResult> edit() => h.commands.editRecurringOccurrence(
      occurrence: occurrence,
      draft: _draft(occurrence, title: '병원'),
      scope: scope,
    );
    final saved = await edit();
    expect(await h.titlesOn(at(day)), ['병원']);
    expect((await edit()).event.id, saved.event.id);
    expect(await h.titlesOn(at(day)), ['병원']);
  }

  for (final gone in ['deleted', 'moved', 'moved, deleted and purged']) {
    test('a day $gone on its own stays away when a shortened end is set later '
        'again', () async {
      final h = await series(
        const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      final day9 = await h.occurrence('series', at(9));
      if (gone == 'deleted') {
        await h.commands.deleteRecurringOccurrence(
          day9,
          scope: RecurringMoveScope.onlyThis,
        );
      } else {
        final moved = await h.commands.moveRecurringOccurrence(
          occurrence: day9,
          targetStart: DateTime(2027, 2, 9, 9),
          scope: RecurringMoveScope.onlyThis,
        );
        if (gone != 'moved') {
          await h.commands.delete(moved.event.id);
          await h.repository.compactDeletedEvents(DateTime(2027, 3));
          expect(await h.repository.findById(moved.event.id), isNull);
        }
      }
      for (final end in [8, 20]) {
        final shown = await h.occurrence('series', first);
        await h.commands.editRecurringOccurrence(
          occurrence: shown,
          draft: _draft(
            shown,
            recurrence: shown.recurrence.copyWith(
              until: DateTime(2027, 1, end),
            ),
          ),
          scope: RecurringEditScope.all,
        );
      }
      expect(await h.titlesOn(at(8)), ['운동']);
      expect(await h.titlesOn(at(9)), isEmpty);
      expect(await h.titlesOn(at(10)), ['운동']);
    });
  }

  for (final scope in [
    RecurringEditScope.onlyThis,
    RecurringEditScope.future,
  ]) {
    for (final compacted in [false, true]) {
      test('split off, deleted and extended again: ${scope.name}, '
          'purged: $compacted', () async {
        final h = await series(
          const RecurrenceRule(frequency: RecurrenceFrequency.daily, count: 10),
        );
        final split = await h.commands.moveRecurringOccurrence(
          occurrence: await h.occurrence('series', at(9)),
          targetStart: DateTime(2027, 1, 9, 12),
          scope: RecurringMoveScope.future,
        );
        await h.commands.delete(split.event.id);
        if (compacted) {
          await h.repository.compactDeletedEvents(DateTime(2027, 3));
          expect(await h.repository.findById(split.event.id), isNull);
        }
        final shown = await h.occurrence('series', first);
        await h.commands.editRecurringOccurrence(
          occurrence: shown,
          draft: _draft(
            shown,
            recurrence: shown.recurrence.copyWith(until: DateTime(2027, 1, 20)),
          ),
          scope: RecurringEditScope.all,
        );
        if (compacted) {
          // Nothing tells any more that the day was split off.
          expect(await h.titlesOn(at(9)), isEmpty);
          final base = (await h.repository.findById('series'))!;
          await h.commands.save(
            base.copyWith(
              recurrence: base.recurrence.copyWith(excludedDates: const []),
            ),
          );
        }

        await expectEditable(h, 9, scope);
        // The deleted series stays deleted.
        final old = await h.repository.findById(split.event.id);
        expect(old?.isDeleted ?? true, isTrue);
      });
    }

    for (final moved in [true, false]) {
      test('a day ${moved ? 'moved' : 'renamed'} before the series moved: '
          '${scope.name}', () async {
        final h = await series(
          const RecurrenceRule(frequency: RecurrenceFrequency.daily),
        );
        final day7 = await h.occurrence('series', at(7));
        final detached = await h.commands.editRecurringOccurrence(
          occurrence: day7,
          draft: _draft(day7, title: '회의', start: moved ? at(9) : null),
          scope: RecurringEditScope.onlyThis,
        );
        final day8 = await h.occurrence('series', at(8));
        await h.commands.editRecurringOccurrence(
          occurrence: day8,
          draft: _draft(day8, start: at(9)),
          scope: RecurringEditScope.all,
        );
        final before = (await h.repository.findById(detached.event.id))!;

        final occurrence = await h.occurrence('series', at(7));
        final saved = await h.commands.editRecurringOccurrence(
          occurrence: occurrence,
          draft: _draft(occurrence, title: '병원'),
          scope: scope,
        );
        expect(saved.event.id, isNot(detached.event.id));
        expect(await h.titlesOn(at(7)), ['병원', if (!moved) '회의']);
        final after = (await h.repository.findById(detached.event.id))!;
        expect(after.title, '회의');
        expect(after.startAt, before.startAt);
        expect(after.updatedAt, before.updatedAt);
      });
    }
  }
}
