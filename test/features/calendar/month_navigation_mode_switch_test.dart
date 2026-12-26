import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/calendar/widgets/calendar_month_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_host.dart';

// #962: switching the month navigation mode with the calendar open showed a
// different month than the header until the first swipe.
void main() {
  Future<ProviderContainer> pumpCalendar(
    WidgetTester tester, {
    Size physicalSize = const Size(400, 860),
  }) async => (await pumpCalendarPage(
    tester,
    size: physicalSize,
    preferences: const {'defaultCalendarView': 'month'},
    change: (settings) =>
        settings.copyWith(monthNavigationMode: MonthNavigationMode.vertical),
  )).container;

  int monthIndex(DateTime month) => month.year * 12 + month.month - 1;

  /// Month of the grid painted under the middle of the calendar area.
  DateTime shownMonth(WidgetTester tester) {
    final probe = tester.getCenter(find.byType(MonthCalendarPage));
    for (final element in find.byType(CalendarMonthGrid).evaluate()) {
      final box = element.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.contains(probe)) {
        return (element.widget as CalendarMonthGrid).month;
      }
    }
    throw StateError('no month grid under $probe');
  }

  Future<void> setMode(
    WidgetTester tester,
    ProviderContainer container,
    MonthNavigationMode mode,
  ) async {
    container.read(appSettingsProvider.notifier).state = container
        .read(appSettingsProvider)
        .copyWith(monthNavigationMode: mode);
    await tester.pumpAndSettle();
  }

  testWidgets('switching navigation mode keeps the header month on screen', (
    tester,
  ) async {
    final container = await pumpCalendar(tester);
    final opened = monthIndex(container.read(visibleMonthProvider));

    final list = find.byKey(const ValueKey('continuous-month-scroll'));
    for (var i = 0; i < 30; i++) {
      if (monthIndex(container.read(visibleMonthProvider)) - opened >= 3) {
        break;
      }
      await tester.drag(list, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    final afterVertical = monthIndex(container.read(visibleMonthProvider));
    expect(afterVertical - opened, greaterThanOrEqualTo(3));

    await setMode(tester, container, MonthNavigationMode.horizontal);
    expect(monthIndex(shownMonth(tester)), afterVertical);
    expect(monthIndex(container.read(visibleMonthProvider)), afterVertical);

    await tester.drag(
      find.byKey(const ValueKey('month-pointer-navigation')),
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    expect(monthIndex(container.read(visibleMonthProvider)), afterVertical + 1);
    expect(monthIndex(shownMonth(tester)), afterVertical + 1);

    await setMode(tester, container, MonthNavigationMode.vertical);
    expect(monthIndex(container.read(visibleMonthProvider)), afterVertical + 1);
    expect(monthIndex(shownMonth(tester)), afterVertical + 1);
  });

  // #1299: iOS can lay out the first frame before the window has a size. The
  // continuous month list then started with a zero item extent, and growing
  // to the real height divided the old offset by zero, leaving a blank month.
  testWidgets('continuous month list survives a zero-size first frame', (
    tester,
  ) async {
    final container = await pumpCalendar(tester, physicalSize: Size.zero);
    final opened = monthIndex(container.read(visibleMonthProvider));

    tester.view.physicalSize = const Size(400, 860);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(monthIndex(shownMonth(tester)), opened);

    final list = find.byKey(const ValueKey('continuous-month-scroll'));
    await tester.drag(list, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(monthIndex(container.read(visibleMonthProvider)), opened + 1);
    expect(monthIndex(shownMonth(tester)), opened + 1);
  });
}
