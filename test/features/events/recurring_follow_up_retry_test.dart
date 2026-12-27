import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/event_repository.dart';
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

class _TitleNotifications extends RecordingNotifications {
  final titles = <String>[];

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async => titles.add(event.title);
}

class _PausingRepository extends DriftEventRepository {
  _PausingRepository(super.database);

  Future<void> Function()? beforeMerge;

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async {
    await beforeMerge?.call();
    return super.mergeRestoredEventsAtomically(remoteEvents, resolve: resolve);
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

  test('a retry that overlaps an edit does not use up its record', () async {
    final h = await EventCommandHarness.create();
    final repository = _PausingRepository(h.database);
    final notifications = _TitleNotifications();
    final commands = EventCommandService(
      repository: repository,
      settingsRepository: h.settings,
      notificationService: notifications,
      syncService: h.sync,
    );
    await repository.save(
      harnessEvent(
        'series',
        first,
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          count: 5,
        ),
      ),
    );
    final occurrence = await h.occurrence('series', day);
    late Future<bool> retry;
    repository.beforeMerge = () async {
      retry = commands.retryPendingFollowUps();
      await pumpEventQueue();
    };
    await changes['edit all']!(commands, occurrence);
    expect(await retry, isTrue);
    expect(notifications.titles.last, 'edited');
    expect(h.settings.pendingEventFollowUps(), isEmpty);
  });
}
