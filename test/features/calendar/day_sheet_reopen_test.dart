import 'package:daily/core/di/app_providers.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

/// #1366: another date is tapped while the day sheet is animating away.
void main() {
  final day = DateTime(2026, 9, 9);
  Finder cell(int date) => find.byKey(ValueKey('day-cell-2026-9-$date'));
  final panel = find.byType(EventDetailsPanel);
  final barrier = find.byKey(const ValueKey('day-sheet-outside-dismiss'));

  final closers = <String, Future<void> Function(WidgetTester)>{
    'back': (tester) => tester.binding.handlePopRoute(),
    'fling': (tester) async {
      final top = tester.getRect(panel).topCenter;
      await tester.flingFrom(
        top + const Offset(0, 12),
        const Offset(0, 300),
        3000,
      );
    },
    'drag': (tester) async {
      final rect = tester.getRect(panel);
      final gesture = await tester.startGesture(
        rect.topCenter + const Offset(0, 12),
      );
      for (var i = 0; i < 20; i++) {
        await gesture.moveBy(Offset(0, rect.height / 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
    },
  };

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final MapEntry(key: name, value: close) in closers.entries) {
      for (final wait in [0, 32, 96, 160, 192, 240, 400]) {
        testWidgets('${platform.name}: $name, then a tap after ${wait}ms', (
          tester,
        ) async {
          final page = await CalendarPageHarness.pump(
            tester,
            size: const Size(393, 852),
            platform: platform,
            date: day,
            events: [
              pageEvent('FIRST', day),
              pageEvent('SECOND', DateTime(2026, 9, 3, 9)),
            ],
          );
          await tester.tap(cell(9));
          await tester.pumpAndSettle();
          expect(panel, findsOneWidget);

          await close(tester);
          await tester.pump();
          // Until the sheet starts to close, a tap outside only dismisses it.
          for (var i = 0; i < 60 && barrier.evaluate().isNotEmpty; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(barrier, findsNothing);
          await tester.pump(Duration(milliseconds: wait));
          // The first two weeks stay above the sheet.
          await tester.tap(cell(3), warnIfMissed: false);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            page.container.read(selectedDateProvider),
            DateTime(2026, 9, 3),
          );
          expect(tester.widget<EventDetailsPanel>(panel).date.day, 3);
          expect(
            find.descendant(of: panel, matching: find.textContaining('SECOND')),
            findsOneWidget,
          );

          // The new sheet still grows and closes by dragging.
          final before = tester.getRect(panel);
          await tester.dragFrom(
            before.topCenter + const Offset(0, 12),
            const Offset(0, -300),
          );
          await tester.pumpAndSettle();
          expect(tester.getRect(panel).top, lessThan(before.top));
          await tester.flingFrom(
            tester.getRect(panel).topCenter + const Offset(0, 12),
            const Offset(0, 700),
            5000,
          );
          await tester.pumpAndSettle();
          expect(panel, findsNothing);
          expect(tester.takeException(), isNull);
          await CalendarPageHarness.dispose(tester);
        });
      }
    }
  }
}
