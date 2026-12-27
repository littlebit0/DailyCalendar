import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Picks [action] ('edit', 'delete', …) in the menu of the row of [eventId].
Future<void> tapEventAction(
  WidgetTester tester,
  String action,
  String eventId,
) async {
  await tester.tap(find.byKey(ValueKey('event-menu-$eventId')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('event-$action-$eventId')));
}
