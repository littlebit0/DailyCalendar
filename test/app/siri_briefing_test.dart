import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/notification_app_harness.dart';

const _siri = MethodChannel('daily/siri_event_changes');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final queue = <Map<Object?, Object?>>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    queue.clear();
    messenger.setMockMethodCallHandler(_siri, (call) async {
      if (call.method == 'pendingChanges') return [...queue];
      if (call.method == 'acknowledgeChanges') {
        final tokens = (call.arguments as Map)['tokens'] as List;
        queue.removeWhere((change) => tokens.contains(change['token']));
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_siri, null));

  void change(String eventId) =>
      queue.add({'token': 'token-$eventId', 'eventId': eventId});

  /// Siri tells the app that is in front of the user.
  Future<void> notifyInFront(WidgetTester tester) async {
    // It answers only after the follow-up, which needs the pumps below.
    unawaited(
      messenger.handlePlatformMessage(
        _siri.name,
        _siri.codec.encodeMethodCall(const MethodCall('eventsChanged')),
        (_) {},
      ),
    );
    await tester.pumpAndSettle();
  }

  NotificationAppHarness harness() => NotificationAppHarness([
    harnessEvent('added'),
    harnessEvent('edited'),
    harnessEvent('deleted').copyWith(deletedAt: DateTime(2026)),
  ]);
  const briefing = {
    'morningBriefingEnabled': true,
    'morningBriefingHour': 8,
    'morningBriefingMinute': 30,
  };

  for (final (name, deliver) in [
    ('in front', notifyInFront),
    ('on return', leaveAndReturn),
  ]) {
    testWidgets(
      'Siri changes write one new briefing after them, $name',
      (tester) async {
        final app = harness();
        await app.pump(tester, preferences: briefing);
        app.calls.clear();

        ['added', 'edited', 'deleted'].forEach(change);
        await deliver(tester);

        expect(app.calls.where((call) => call.startsWith('briefing')), [
          'briefing 8:30',
        ]);
        expect(app.calls.last, 'briefing 8:30');
        expect(app.calls, contains('cancel deleted'));
        expect(queue, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'a failed briefing is retried without repeating the reminders',
    (tester) async {
      final app = harness();
      await app.pump(tester, preferences: briefing);
      app.notifications.fails = (call) => call.startsWith('briefing');
      app.repository.pendingSyncReads = 0;

      change('added');
      await notifyInFront(tester);
      expect(queue, isEmpty);
      expect(app.repository.pendingSyncReads, 1);

      app.notifications.fails = (_) => false;
      app.calls.clear();
      await leaveAndReturn(tester);
      expect(app.calls, ['briefing 8:30']);

      app.calls.clear();
      await leaveAndReturn(tester);
      expect(app.calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'a briefing that is off is not scheduled',
    (tester) async {
      final app = harness();
      await app.pump(tester, preferences: {'morningBriefingEnabled': false});
      app.calls.clear();

      change('added');
      await notifyInFront(tester);
      expect(app.calls.where((call) => call.startsWith('briefing')), isEmpty);
      expect(queue, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
