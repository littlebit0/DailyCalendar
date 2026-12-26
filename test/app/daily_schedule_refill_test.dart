import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/notification_app_harness.dart';

const _refill = ['briefing 8:30', 'cancel daily', 'schedule daily'];

void main() {
  NotificationAppHarness harness() => NotificationAppHarness([
    harnessEvent('daily').copyWith(
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    ),
  ]);

  Future<void> leaveAndReturn(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
  }

  const briefing = {
    'morningBriefingEnabled': true,
    'morningBriefingHour': 8,
    'morningBriefingMinute': 30,
  };

  testWidgets('coming back on another day refills the schedules once', (
    tester,
  ) async {
    final app = harness();
    await app.pump(tester, preferences: briefing);
    expect(app.calls, containsAll(_refill));

    app.calls.clear();
    await leaveAndReturn(tester);
    expect(app.calls, isEmpty);

    app.clockOffset = const Duration(days: 1);
    await leaveAndReturn(tester);
    expect(app.calls, _refill);
    await leaveAndReturn(tester);
    expect(app.calls, _refill);

    app.calls.clear();
    app.clockOffset = const Duration(days: 9);
    await leaveAndReturn(tester);
    expect(app.calls, _refill);
  });

  testWidgets('a window left open refills when the date changes', (
    tester,
  ) async {
    final app = harness();
    await app.pump(tester, preferences: briefing);
    app.calls.clear();

    app.clockOffset = const Duration(days: 1);
    await tester.pump(const Duration(days: 1));
    await tester.pumpAndSettle();
    expect(app.calls, _refill);
  });

  testWidgets('a briefing that is off stays off', (tester) async {
    final app = harness();
    await app.pump(tester, preferences: {'morningBriefingEnabled': false});
    app.calls.clear();

    app.clockOffset = const Duration(days: 1);
    await leaveAndReturn(tester);
    expect(app.calls, ['cancel daily', 'schedule daily']);
  });
}
