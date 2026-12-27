import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/notification_app_harness.dart';

/// #1412: the app asks where the user turns reminders on, not at start.
void main() {
  testWidgets('starting and coming back asks for no permission but schedules', (
    tester,
  ) async {
    final app = NotificationAppHarness([harnessEvent('a', alarm: true)]);
    app.alarms.state = AlarmAuthorizationState.notDetermined;
    await app.pump(tester);
    await leaveAndReturn(tester);

    expect(app.calls, containsAllInOrder(['briefing 8:0', 'schedule a']));
    expect(app.calls.where((call) => call.contains('permission')), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('saving an event with a reminder asks before scheduling it, and '
      'a new permission schedules the rest', (tester) async {
    final app = NotificationAppHarness([harnessEvent('a')]);
    final container = await app.pump(tester);
    final commands = container.read(eventCommandServiceProvider);

    app.calls.clear();
    await commands.save(harnessEvent('silent', reminders: const []));
    expect(app.calls, isNot(contains('permission')));

    app.calls.clear();
    app.notifications.permissionGranted = true;
    await commands.save(harnessEvent('b'));
    await tester.pumpAndSettle();
    expect(app.calls.first, 'permission');
    expect(app.calls, containsAll(['schedule b', 'schedule a']));
    expect(app.calls.where((call) => call == 'permission'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final scope in RecurringEditScope.values) {
    testWidgets('changing a repeating event ($scope) asks before scheduling', (
      tester,
    ) async {
      final series = harnessEvent('r').copyWith(
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      );
      final app = NotificationAppHarness([series]);
      final container = await app.pump(tester);
      app.calls.clear();
      await container
          .read(eventCommandServiceProvider)
          .editRecurringOccurrence(
            occurrence: series.copyWith(occurrenceId: 'r-1'),
            draft: EventDraft(
              title: '바꿈',
              startAt: series.startAt,
              endAt: series.endAt,
              reminderMinutesBeforeList: series.reminderMinutesBeforeList,
              recurrence: series.recurrence,
            ),
            scope: scope,
          );
      expect(app.calls.first, 'permission');
      expect(app.calls.where((call) => call == 'permission'), hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a refused or failed request still stores and schedules', (
    tester,
  ) async {
    final app = NotificationAppHarness([]);
    app.notifications.fails = (call) => call == 'permission';
    final container = await app.pump(tester);
    app.calls.clear();
    await container.read(eventCommandServiceProvider).save(harnessEvent('b'));
    expect(app.repository.events, contains('b'));
    expect(app.calls, contains('schedule b'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('saving an event with an alarm asks for the alarm once', (
    tester,
  ) async {
    final app = NotificationAppHarness([]);
    app.alarms.state = AlarmAuthorizationState.notDetermined;
    final container = await app.pump(tester);
    final commands = container.read(eventCommandServiceProvider);
    app.calls.clear();
    await commands.save(harnessEvent('b', alarm: true));
    await commands.save(harnessEvent('b', alarm: true));
    expect(app.calls, containsAllInOrder(['alarm permission', 'alarm b']));
    expect(app.calls.where((call) => call == 'alarm permission'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
