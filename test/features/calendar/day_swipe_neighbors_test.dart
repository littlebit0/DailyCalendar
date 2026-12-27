import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

/// What is beside the shown day or week moves with it (#1885). The day sheet
/// has its own test in day_sheet_test.dart.
void main() {
  Future<CalendarPageHarness> pump(WidgetTester tester, DailyDesign design) =>
      CalendarPageHarness.pump(
        tester,
        events: [
          for (var hour = 6; hour < 22; hour++)
            pageEvent('일정 $hour', DateTime(2026, 6, 17, hour)),
          pageEvent('회의', DateTime(2026, 6, 18, 9)),
          pageEvent(
            '여행',
            DateTime(2026, 6, 16),
            length: const Duration(days: 4),
            allDay: true,
          ),
        ],
        size: const Size(402, 874),
        platform: TargetPlatform.iOS,
        date: DateTime(2026, 6, 17),
        now: () => DateTime(2026, 6, 17, 8),
        safeArea: const EdgeInsets.only(top: 59, bottom: 34),
        configure: (settings) => settings.copyWith(
          design: design,
          calendarTopScreen: CalendarTopScreen.off,
        ),
      );

  /// Drags [handle] slowly to the left, then lets go and follows [target] to
  /// its place frame by frame.
  Future<void> swipeLeft(
    WidgetTester tester, {
    required Finder handle,
    required Finder target,
    required DateTime Function() date,
    required DateTime expected,
  }) async {
    final before = date();
    final gesture = await tester.startGesture(tester.getCenter(handle));
    for (var i = 0; i < 12; i++) {
      await gesture.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(target, findsOneWidget, reason: 'seen while dragging');
    expect(date(), before);
    await gesture.up();
    final positions = [tester.getTopLeft(target)];
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      positions.add(tester.getTopLeft(target));
    }
    for (var i = 1; i < positions.length; i++) {
      final step = positions[i] - positions[i - 1];
      expect(step.dx, inInclusiveRange(-120, 0), reason: '$positions');
      expect(step.dy, 0, reason: '$positions');
    }
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(target), positions.last);
    expect(date(), expected);
  }

  testWidgets('the day list of the two-pane design', (tester) async {
    final harness = await pump(tester, DailyDesign.twoPane);
    await tester.tap(find.byKey(const ValueKey('day-sheet-drag-handle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('day-lasting-events')));
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: find.byType(EventDetailsPanel),
      matching: find.byType(Scrollable),
    );
    // Up to one week, then on into the list.
    await tester.drag(list.first, const Offset(0, -260));
    await tester.pumpAndSettle();
    await tester.drag(list.first, const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(
      tester.state<ScrollableState>(list.first).position.pixels,
      greaterThan(0),
    );

    // The opened card stays open and the new day starts at its top.
    await swipeLeft(
      tester,
      handle: list.first,
      target: find.text('6월 19일까지 · 4일 중 3일째'),
      date: () => harness.container.read(selectedDateProvider),
      expected: DateTime(2026, 6, 18),
    );
    expect(tester.state<ScrollableState>(list.first).position.pixels, 0);
    expect(find.byType(EventDetailsPanel), findsOneWidget);
    expect(find.text('회의'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the week of the two-pane design', (tester) async {
    final harness = await pump(tester, DailyDesign.twoPane);
    for (final height in [-280.0, -230.0]) {
      await tester.drag(
        find.byKey(const ValueKey('day-sheet-drag-handle')),
        Offset(0, height),
      );
      await tester.pumpAndSettle();
    }
    await swipeLeft(
      tester,
      handle: find.byKey(const ValueKey('week-strip-2026-6-17')),
      target: find.byKey(const ValueKey('week-strip-2026-6-24')),
      date: () => harness.container.read(selectedDateProvider),
      expected: DateTime(2026, 6, 24),
    );
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the week of the scroll design', (tester) async {
    final harness = await pump(tester, DailyDesign.scroll);
    await tester.tap(find.byKey(const ValueKey('agenda-fold-handle')));
    await tester.pumpAndSettle();
    await swipeLeft(
      tester,
      handle: find.byKey(const ValueKey('week-strip-2026-6-17')),
      target: find.byKey(const ValueKey('week-strip-2026-6-24')),
      date: () => harness.container.read(selectedDateProvider),
      expected: DateTime(2026, 6, 24),
    );
    await CalendarPageHarness.dispose(tester);
  });
}
