import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';
import '../../support/page_button.dart';

void main() {
  for (final design in DailyDesign.values) {
    for (final (size, scale) in const [
      (Size(320, 568), 1.3),
      (Size(360, 616), 1.0),
      (Size(375, 667), 1.0),
      (Size(640, 360), 1.0),
    ]) {
      testWidgets('${design.name}, $size: the calendar button has the views', (
        tester,
      ) async {
        await CalendarPageHarness.pump(
          tester,
          size: size,
          textScale: scale,
          platform: TargetPlatform.android,
          digestAvailable: true,
          date: DateTime(2026, 8, 17),
          events: [pageEvent('회의', DateTime(2026, 8, 17, 9))],
          configure: (settings) => settings.copyWith(design: design),
        );
        final bar = find.byType(CalendarLineBar);
        double middle(String page) => tester
            .getCenter(find.descendant(of: bar, matching: find.byTooltip(page)))
            .dx;
        expect(middle('시간표'), lessThan(middle('잊모기')));
        expect(middle('잊모기'), lessThan(middle('캘린더')));
        expect(middle('캘린더'), lessThan(middle('AI')));
        for (final view in ['주간', '일간', '빠른 보기', '월간']) {
          // The shown calendar opens the menu with a tap.
          await tester.tap(find.byTooltip('캘린더'));
          await tester.pumpAndSettle();
          final menu = find.byKey(const ValueKey('calendar-view-menu'));
          expect(tester.getRect(menu).top, greaterThanOrEqualTo(0));
          final item = find.descendant(of: menu, matching: find.text(view));
          await tester.ensureVisible(item);
          await tester.tap(item);
          await tester.pumpAndSettle();
          expect(menu, findsNothing);
          expect(
            find.descendant(of: bar, matching: find.text(view)),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull, reason: view);
        }
        for (final page in ['AI', '잊모기', '시간표', '캘린더']) {
          await tester.tap(
            find.descendant(of: bar, matching: find.byTooltip(page)),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: page);
        }
        expect(barView(tester), CalendarLineBarItem.month);
        await CalendarPageHarness.dispose(tester);
      });
    }
  }

  Finder bar() => find.byKey(const ValueKey('calendar-bottom-bar'));
  final events = [
    for (var day = 1; day <= 28; day++)
      for (var hour = 9; hour < 12; hour++)
        pageEvent('$day-$hour', DateTime(2026, 8, day, hour)),
  ];

  for (final design in DailyDesign.values) {
    testWidgets('${design.name}: the bar floats and gets low while scrolling', (
      tester,
    ) async {
      final page = await CalendarPageHarness.pump(
        tester,
        size: const Size(393, 852),
        view: CalendarViewMode.day,
        date: DateTime(2026, 8, 17),
        events: events,
        configure: (settings) => settings.copyWith(
          design: design,
          weekDayLayoutMode: WeekDayLayoutMode.schedule,
        ),
      );
      await openView(tester, '빠른 보기');
      await tester.pumpAndSettle();
      final content = find.byKey(const ValueKey('calendar-content-switcher'));
      expect(tester.getRect(content).bottom, 852);
      final full = tester.getRect(bar());

      final at = tester.getCenter(content);
      await tester.dragFrom(at, const Offset(0, -200));
      await tester.pumpAndSettle();
      final low = tester.getRect(bar());
      expect(low.height, lessThan(full.height));
      expect(
        (low.left, low.right, low.bottom),
        (full.left, full.right, full.bottom),
      );
      expect(
        find.descendant(of: bar(), matching: find.text('시간표')),
        findsNothing,
      );
      await tester.dragFrom(at, const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(tester.getRect(bar()), full);

      // A low button works, and brings the bar back.
      await tester.dragFrom(at, const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('잊모기'));
      await tester.pumpAndSettle();
      // It is wider here, without the add button.
      expect(tester.getRect(bar()).height, full.height);
      await tester.tap(find.byTooltip('캘린더'));
      await tester.pumpAndSettle();
      expect(tester.getRect(bar()), full);
      expect(barView(tester), CalendarLineBarItem.quickView);
      expect(
        page.container.read(calendarViewModeProvider),
        CalendarViewMode.day,
      );
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('a swipe to the side lowers the bar only while it lasts', (
    tester,
  ) async {
    await CalendarPageHarness.pump(
      tester,
      size: const Size(393, 852),
      date: DateTime(2026, 8, 17),
      events: events,
    );
    final full = tester.getRect(bar());
    final gesture = await tester.startGesture(const Offset(300, 400));
    await gesture.moveBy(const Offset(-40, 0));
    await gesture.moveBy(const Offset(-60, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.getRect(bar()).height, lessThan(full.height));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(bar()), full);
    // Nothing of the last week is under the bar.
    expect(
      tester
          .getRect(find.byKey(const ValueKey('week-row-2026-8-30')).first)
          .bottom,
      lessThanOrEqualTo(full.top),
    );
    await CalendarPageHarness.dispose(tester);
  });
}
