import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

const _club = EventCategory(id: 'club', label: '동아리', colorValue: 0xFF123456);

class _Notifications extends RecordingNotifications {
  var briefings = 0;
  var failBriefing = false;
  String? failCancel;

  @override
  Future<void> cancelEventReminder(
    String id, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {
    if (id == failCancel) throw StateError('cancel failed');
    cancelled.add(id);
  }

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {
    briefings++;
    if (failBriefing) throw StateError('briefing failed');
  }
}

/// #1352: the briefing and the widgets are rebuilt once for a whole batch.
void main() {
  late EventCommandHarness harness;
  late _Notifications notifications;
  late EventCommandService commands;
  late int widgets;
  late bool failWidgets;
  late int failures;

  setUp(() async {
    harness = await EventCommandHarness.create();
    notifications = _Notifications();
    widgets = 0;
    failWidgets = false;
    failures = 0;
    commands = EventCommandService(
      repository: harness.repository,
      settingsRepository: harness.settings,
      notificationService: notifications,
      syncService: harness.sync,
      onEventsChanged: () async {
        widgets++;
        if (failWidgets) throw StateError('widgets failed');
      },
      onFollowUpFailure: () => failures++,
    );
  });

  Future<List<String>> add(int count) async {
    final ids = [for (var i = 0; i < count; i++) 'event-$i'];
    for (final id in ids) {
      await harness.repository.save(
        harnessEvent(id, DateTime(2030, 1, 2, 9)).copyWith(category: _club),
      );
    }
    return ids;
  }

  Map<String, Object?> pendingStages() => {
    for (final entry in harness.settings.pendingEventFollowUps().entries)
      entry.key: (entry.value as Map)['stages'],
  };

  test('deleting 400 events rebuilds the briefing and widgets once', () async {
    final ids = await add(400);
    await commands.deleteCategoryEvents(_club);

    expect(notifications.briefings, 1);
    expect(widgets, 1);
    expect(notifications.cancelled, unorderedEquals(ids));
    expect(harness.sync.deletes, unorderedEquals(ids));
    expect(pendingStages(), isEmpty);
    expect(failures, 0);
  });

  test('one failed reminder leaves only its own step to retry', () async {
    await add(3);
    notifications.failCancel = 'event-1';
    await commands.deleteCategoryEvents(_club);

    expect(notifications.cancelled, ['event-0', 'event-2']);
    expect(pendingStages(), {
      'event-1': ['notification'],
    });
    expect((notifications.briefings, widgets, failures), (1, 1, 1));

    notifications.failCancel = null;
    expect(await commands.retryPendingFollowUps(), isTrue);
    expect(notifications.cancelled, ['event-0', 'event-2', 'event-1']);
    expect((notifications.briefings, widgets), (1, 1));
    expect(pendingStages(), isEmpty);
  });

  for (final step in ['briefing', 'widgets']) {
    test('a failed $step step is kept for every event and retried', () async {
      await add(3);
      notifications.failBriefing = step == 'briefing';
      failWidgets = step == 'widgets';
      await commands.deleteCategoryEvents(_club);
      expect(pendingStages(), {
        for (var i = 0; i < 3; i++) 'event-$i': [step],
      });
      expect((notifications.briefings, widgets, failures), (1, 1, 1));

      notifications.failBriefing = failWidgets = false;
      expect(await commands.retryPendingFollowUps(), isTrue);
      expect((
        notifications.briefings,
        widgets,
      ), step == 'briefing' ? (2, 1) : (1, 2));
      // The finished steps are not repeated.
      expect(notifications.cancelled, hasLength(3));
      expect(pendingStages(), isEmpty);
    });
  }

  test('work left by an interrupted batch is finished with one run', () async {
    for (final id in await add(2)) {
      await harness.settings.stageEventFollowUp(id, 'token-$id', [10]);
    }
    expect(await commands.retryPendingFollowUps(), isTrue);
    expect((notifications.briefings, widgets), (1, 1));
    expect(pendingStages(), isEmpty);
  });
}
