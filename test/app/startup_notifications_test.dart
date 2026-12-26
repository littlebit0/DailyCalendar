import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/notification_app_harness.dart';

void main() {
  testWidgets('a failed permission request or briefing does not stop the event '
      'reminders at start (#1417)', (tester) async {
    final app = NotificationAppHarness([harnessEvent('a')]);
    app.notifications.fails = (call) =>
        call == 'initialize' || call.startsWith('briefing');
    app.alarms.failPermission = true;
    await app.pump(tester);

    expect(app.calls, containsAllInOrder(['cancel a', 'schedule a']));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an event whose reminder failed at start is retried on its own '
      '(#1417)', (tester) async {
    final app = NotificationAppHarness([
      harnessEvent('a'),
      harnessEvent('b'),
      harnessEvent('c'),
    ]);
    var failures = 0;
    app.notifications.fails = (call) => call == 'schedule b' && failures++ == 0;
    await app.pump(tester);

    expect(app.calls.where((call) => call == 'schedule a'), hasLength(1));
    expect(app.calls.where((call) => call == 'schedule b'), hasLength(2));
    expect(app.calls.where((call) => call == 'schedule c'), hasLength(1));
    expect(app.settings.pendingEventFollowUps(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the retry keeps a ringing or snoozed alarm of an unchanged '
      'event (#1417)', (tester) async {
    final app = NotificationAppHarness([harnessEvent('a', alarm: true)]);
    var failures = 0;
    app.notifications.fails = (call) => call == 'schedule a' && failures++ == 0;
    await app.pump(tester);

    expect(app.calls.where((call) => call == 'schedule a'), hasLength(2));
    expect(app.calls, contains('reconcile alarm a'));
    expect(app.calls, isNot(contains('alarm a')));
    expect(app.settings.pendingEventFollowUps(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
