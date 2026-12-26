import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

class _FailingNotifications extends RecordingNotifications {
  var fail = true;

  @override
  Future<void> cancelEventReminder(
    String id, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {
    if (fail) throw StateError('notifications unavailable');
    await super.cancelEventReminder(id);
  }
}

/// #1356: what a changed repeating event still needs is journaled and retried
/// like any other save.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final first = DateTime(2027, 1, 4, 9);
  final day = DateTime(2027, 1, 6, 9);

  final changes =
      <
        String,
        Future<RecurringMoveResult> Function(EventCommandService, CalendarEvent)
      >{
        for (final scope in RecurringMoveScope.values)
          'move ${scope.name}': (commands, occurrence) =>
              commands.moveRecurringOccurrence(
                occurrence: occurrence,
                targetStart: DateTime(2027, 1, 6, 11),
                scope: scope,
              ),
        for (final scope in RecurringEditScope.values)
          'edit ${scope.name}': (commands, occurrence) =>
              commands.editRecurringOccurrence(
                occurrence: occurrence,
                draft: EventDraft(
                  title: 'edited',
                  startAt: occurrence.startAt,
                  endAt: occurrence.endAt,
                  recurrence: occurrence.recurrence,
                ),
                scope: scope,
              ),
      };

  for (final MapEntry(key: name, value: change) in changes.entries) {
    test('$name is journaled until its reminders are set', () async {
      final h = await EventCommandHarness.create();
      final notifications = _FailingNotifications();
      var notices = 0;
      EventCommandService commands() => EventCommandService(
        repository: h.repository,
        settingsRepository: h.settings,
        notificationService: notifications,
        syncService: h.sync,
        onFollowUpFailure: () => notices++,
      );
      await h.repository.save(
        harnessEvent(
          'series',
          first,
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.daily,
            count: 5,
          ),
        ),
      );
      final result = await change(
        commands(),
        await h.occurrence('series', day),
      );
      final ids = {'series', result.event.id};
      expect(result.followUpFailed, isTrue);
      expect(notices, 1);
      expect(h.settings.pendingEventFollowUps().keys.toSet(), ids);
      expect(h.sync.upserts.toSet(), ids);
      final rows = await h.repository.allEventsForSync();
      expect(rows, hasLength(ids.length));

      // After a restart, with notifications working again.
      notifications.fail = false;
      expect(await commands().retryPendingFollowUps(), isTrue);
      expect(h.settings.pendingEventFollowUps(), isEmpty);
      expect(notifications.scheduled.toSet(), ids);
      expect(await h.repository.allEventsForSync(), hasLength(rows.length));
    });
  }
}
