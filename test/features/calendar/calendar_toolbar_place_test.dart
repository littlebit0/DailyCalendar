import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

void main() {
  const toolbar = ValueKey('macos-calendar-toolbar');
  const sidebar = ValueKey('calendar-event-sidebar');

  for (final design in DailyDesign.values) {
    testWidgets('${design.name}: the buttons stay when the side pane goes', (
      tester,
    ) async {
      final harness = await CalendarPageHarness.pump(
        tester,
        events: [pageEvent('회의', DateTime(2026, 6, 17, 9))],
        size: const Size(1280, 860),
        platform: TargetPlatform.macOS,
        date: DateTime(2026, 6, 17),
        now: () => DateTime(2026, 6, 17, 8),
        configure: (settings) => settings.copyWith(
          design: design,
          weekDayLayoutMode: WeekDayLayoutMode.schedule,
        ),
      );
      Rect search() => tester.getRect(find.byTooltip('검색').first);
      double paneWidth() =>
          1280 - tester.getTopLeft(find.byKey(sidebar).hitTestable()).dx;

      final before = search();
      expect(paneWidth(), 360);
      expect(
        tester.getTopLeft(find.byKey(sidebar)).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.byKey(toolbar)).dy),
      );

      harness.container.read(calendarViewModeProvider.notifier).state =
          CalendarViewMode.week;
      await tester.pump();
      expect(search(), before);
      await tester.pumpAndSettle();
      expect(find.byKey(sidebar).hitTestable(), findsNothing);
      expect(search(), before);

      harness.container.read(calendarViewModeProvider.notifier).state =
          CalendarViewMode.day;
      await tester.pumpAndSettle();
      expect(paneWidth(), 360);
      expect(search(), before);
      await CalendarPageHarness.dispose(tester);
    });
  }
}
