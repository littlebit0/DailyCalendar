import 'package:daily/core/calendar/calendar_event_ordering.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

/// #1453: a drop in a searched list lands where the user saw it.
void main() {
  final day = DateTime(2026, 9, 16);
  DateTime at(int hour) => DateTime(2026, 9, 16, hour);

  Finder card(String id) => find.byWidgetPredicate(
    (widget) => widget is CalendarEventDraggable && widget.event.id == id,
  );

  for (final (name, view, size, platform) in [
    (
      'sidebar',
      CalendarViewMode.month,
      const Size(1440, 900),
      TargetPlatform.macOS,
    ),
    (
      'day sheet',
      CalendarViewMode.month,
      const Size(393, 852),
      TargetPlatform.iOS,
    ),
    (
      'week list',
      CalendarViewMode.week,
      const Size(393, 852),
      TargetPlatform.iOS,
    ),
    (
      'day list',
      CalendarViewMode.day,
      const Size(393, 852),
      TargetPlatform.iOS,
    ),
  ]) {
    for (final stored in [false, true]) {
      testWidgets('$name reorders searched events (stored order: $stored)', (
        tester,
      ) async {
        final page = await CalendarPageHarness.pump(
          tester,
          size: size,
          platform: platform,
          view: view,
          date: day,
          events: [
            pageEvent('점심', at(7)),
            pageEvent('운동', at(8)),
            pageEvent('회의A', at(9)),
            pageEvent('회의B', at(10)),
            pageEvent('회의M', at(11)),
          ],
          configure: (settings) => settings.copyWith(
            calendarManualEventOrders: {
              if (stored)
                calendarDateKey(day): CalendarManualEventOrder(
                  eventKeys: const ['회의A', '운동', '회의B', '회의M', '점심'],
                  updatedAt: DateTime(2026, 9, 1),
                  deviceId: 'test',
                ),
            },
          ),
        );
        page.container.read(calendarSearchQueryProvider.notifier).state = '회의';
        await tester.pumpAndSettle();
        if (name == 'day sheet') {
          await tester.tap(find.byKey(const ValueKey('day-cell-2026-9-16')));
          await tester.pumpAndSettle();
        }
        // The month grid below the sheet and beside the sidebar has its own
        // draggables; the list is built last.
        final source = tester.getCenter(card('회의M').last);
        final before = tester.getRect(card('회의B').last);
        final gesture = await liftEvent(tester, source);
        await gesture.moveTo(Offset(source.dx, before.top + 3));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          page.order(day),
          stored
              ? ['회의A', '운동', '회의M', '회의B', '점심']
              // Rows the user did not see are not given an order (#860).
              : ['회의A', '회의M', '회의B'],
        );
        expect(page.events['회의M'].startAt, at(11));
        await CalendarPageHarness.dispose(tester);
      });
    }
  }
}
