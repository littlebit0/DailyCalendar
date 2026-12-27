import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/core/sync/settings_sync_document.dart';
import 'package:daily/core/sync/sync_version.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

EventDraft _draft(CalendarEvent event, String title) => EventDraft(
  title: title,
  startAt: event.startAt,
  endAt: event.endAt,
  category: event.category,
  recurrence: event.recurrence,
);

/// #1433: changes to an event or setting last written by a device whose clock
/// is ahead must win the next sync.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime(2027, 1, 4, 9);
  const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily, count: 5);
  const work = EventCategory(id: 'work', label: 'Work', colorValue: 1);

  final changes = <String, Future<void> Function(EventCommandHarness)>{
    // "Aaa" sorts before "Old": equal times would pick the old content.
    'save': (h) async => h.commands.save(
      (await h.repository.findById('one'))!.copyWith(title: 'Aaa'),
    ),
    'editor save': (h) async {
      final event = (await h.repository.findById('one'))!;
      await h.commands.save(event, editDraft: _draft(event, 'Aaa'));
    },
    'completion': (h) async =>
        h.commands.setCompleted((await h.repository.findById('one'))!, true),
    'category': (h) => h.commands.updateCategoryUsage(
      previous: EventCategory.basic,
      updated: work,
    ),
    'occurrence completion': (h) async =>
        h.commands.setCompleted(await h.occurrence('series', day), true),
    for (final scope in RecurringEditScope.values)
      'recurring edit ${scope.name}': (h) async {
        final occurrence = await h.occurrence(
          'series',
          DateTime(2027, 1, 5, 9),
        );
        await h.commands.editRecurringOccurrence(
          occurrence: occurrence,
          draft: _draft(occurrence, 'Aaa'),
          scope: scope,
        );
      },
    'moving the whole series away': (h) async =>
        h.commands.moveRecurringOccurrence(
          occurrence: await h.occurrence('series', day),
          targetStart: DateTime(2027, 1, 6, 9),
          scope: RecurringMoveScope.future,
        ),
  };

  for (final createdAhead in [false, true]) {
    for (final entry in changes.entries) {
      test('${entry.key} wins, created ahead: $createdAhead', () async {
        final h = await EventCommandHarness.create();
        final ahead = DateTime.now().toUtc().add(const Duration(minutes: 5));
        CalendarEvent stored(String id, RecurrenceRule rule) =>
            harnessEvent(id, day, title: 'Old', recurrence: rule).copyWith(
              createdAt: createdAhead ? ahead : null,
              updatedAt: ahead,
              syncStatus: 'synced',
            );
        final before = {
          'one': stored('one', const RecurrenceRule()),
          'series': stored('series', daily),
        };
        await h.repository.saveAllAtomically(before.values);

        await entry.value(h);

        final changed = [
          for (final event in await h.repository.allEventsForSync())
            if (event.syncStatus != 'synced' && before[event.id] != null) event,
        ];
        expect(changed, isNotEmpty);
        for (final event in changed) {
          expect(compareEventVersions(event, before[event.id]!), isPositive);
          // A change made there afterwards still wins.
          final later = before[event.id]!.copyWith(
            title: 'Later',
            updatedAt: ahead.add(const Duration(seconds: 1)),
          );
          expect(compareEventVersions(later, event), isPositive);
        }
      });
    }
  }

  test('a normal event is written with the current time', () async {
    final h = await EventCommandHarness.create();
    await h.repository.save(harnessEvent('one', day));
    final start = DateTime.now();
    await h.commands.setCompleted((await h.repository.findById('one'))!, true);
    final saved = (await h.repository.findById('one'))!;
    expect(saved.updatedAt.isBefore(start), isFalse);
    expect(saved.updatedAt.isAfter(DateTime.now()), isFalse);
  });

  test('a changed setting wins over the later time it was received with', () {
    final now = DateTime.utc(2027, 1, 4, 9);
    final ahead = now.add(const Duration(minutes: 5));
    final received = SettingsSyncDocument({
      'weekStart': SettingsSyncValue('sunday', ahead, 'other'),
      'theme': SettingsSyncValue('dark', ahead, 'other'),
    });
    final changed = received.recordChanges(
      before: {'weekStart': 'sunday', 'theme': 'dark', 'language': 'ko'},
      after: {'weekStart': 'monday', 'theme': 'dark', 'language': 'en'},
      changedAt: now,
      deviceId: 'this',
    );
    expect(changed.merge(received).fields['weekStart']!.value, 'monday');
    expect(changed.fields['theme']!.deviceId, 'other');
    expect(changed.fields['language']!.changedAt, now);
    final later = SettingsSyncDocument({
      'weekStart': SettingsSyncValue(
        'saturday',
        ahead.add(const Duration(seconds: 1)),
        'other',
      ),
    });
    expect(changed.merge(later).fields['weekStart']!.value, 'saturday');
  });
}
