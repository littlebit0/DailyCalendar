import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

/// #1491: a phone held sideways keeps bars, +N and dates apart.
void main() {
  // August 2026 needs six weeks, September five (weeks start on Sunday).
  List<CalendarEvent> events(int month, int perDay) => [
    for (var day = 1; day <= 30; day++)
      for (var i = 0; i < perDay; i++)
        pageEvent('$month/$day-$i', DateTime(2026, month, day, 8 + i)),
  ];
  final scroll = find.byKey(const ValueKey('month-grid-scroll'));
  Finder week(DateTime first) => find.byKey(
    ValueKey('week-row-${first.year}-${first.month}-${first.day}'),
  );
  Finder inside(Finder row, bool Function(Widget) test) =>
      find.descendant(of: row, matching: find.byWidgetPredicate(test));

  const sizes = [
    (Size(844, 390), EdgeInsets.fromLTRB(47, 0, 47, 21)),
    (Size(667, 375), EdgeInsets.zero),
    (Size(932, 430), EdgeInsets.fromLTRB(47, 0, 47, 21)),
  ];

  Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    required Size size,
    EdgeInsets safeArea = EdgeInsets.zero,
    MonthNavigationMode mode = MonthNavigationMode.horizontal,
    TargetPlatform platform = TargetPlatform.iOS,
    int month = 8,
    int perDay = 6,
    int selected = 5,
  }) => CalendarPageHarness.pump(
    tester,
    size: size,
    safeArea: safeArea,
    platform: platform,
    date: DateTime(2026, month, selected),
    events: events(month, perDay),
    configure: (settings) =>
        settings.copyWith(monthNavigationMode: mode, weekStartsOnMonday: false),
  );

  void expectApart(WidgetTester tester, Finder row, {required bool overflow}) {
    final area = tester.getRect(row);
    Rect local(Finder finder) => tester.getRect(finder).shift(-area.topLeft);
    final numbers = inside(row, (widget) {
      final key = widget.key;
      return key is ValueKey && '${key.value}'.startsWith('day-number-');
    });
    final bars = inside(row, (widget) => widget is CalendarEventDraggable);
    final counts = inside(
      row,
      (widget) => widget is Text && (widget.data ?? '').startsWith('+'),
    );
    expect(bars, findsWidgets);
    expect(counts, overflow ? findsWidgets : findsNothing);
    final numberBottom = [
      for (var i = 0; i < numbers.evaluate().length; i++)
        local(numbers.at(i)).bottom,
    ].reduce((a, b) => a > b ? a : b);
    var barBottom = 0.0;
    for (var i = 0; i < bars.evaluate().length; i++) {
      final bar = local(bars.at(i));
      expect(bar.top, greaterThanOrEqualTo(numberBottom));
      expect(bar.bottom, lessThanOrEqualTo(area.height));
      if (bar.bottom > barBottom) barBottom = bar.bottom;
    }
    for (var i = 0; i < counts.evaluate().length; i++) {
      final count = local(counts.at(i));
      expect(count.top, greaterThanOrEqualTo(barBottom));
      expect(count.bottom, lessThanOrEqualTo(area.height));
    }
  }

  for (final (size, safeArea) in sizes) {
    for (final mode in MonthNavigationMode.values) {
      for (final (month, first) in [
        (8, DateTime(2026, 8, 9)),
        (9, DateTime(2026, 9, 6)),
      ]) {
        for (final perDay in [6, 1]) {
          testWidgets('${size.width.toInt()}x${size.height.toInt()} '
              '${mode.name}, month $month, $perDay a day', (tester) async {
            await pump(
              tester,
              size: size,
              safeArea: safeArea,
              mode: mode,
              month: month,
              perDay: perDay,
            );
            expect(tester.takeException(), isNull);
            expectApart(tester, week(first), overflow: perDay > 1);
            await CalendarPageHarness.dispose(tester);
          });
        }
      }
    }
  }

  testWidgets('every week can be reached and tapped', (tester) async {
    final (size, safeArea) = sizes.first;
    final page = await pump(tester, size: size, safeArea: safeArea, perDay: 1);
    await tester.drag(scroll, const Offset(0, -400));
    await tester.pumpAndSettle();
    final cell = find.byKey(const ValueKey('day-cell-2026-8-30'));
    expect(tester.getRect(scroll).contains(tester.getCenter(cell)), isTrue);
    await tester.tapAt(tester.getRect(cell).topRight + const Offset(-6, 6));
    await tester.pumpAndSettle();
    expect(page.container.read(selectedDateProvider), DateTime(2026, 8, 30));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the selected week is shown at first', (tester) async {
    final (size, safeArea) = sizes.first;
    await pump(tester, size: size, safeArea: safeArea, selected: 30);
    final row = tester.getRect(week(DateTime(2026, 8, 30)));
    expect(row.bottom, lessThanOrEqualTo(tester.getRect(scroll).bottom + 2));
    await CalendarPageHarness.dispose(tester);
  });

  for (final next in [true, false]) {
    testWidgets('a swipe goes to the ${next ? 'next' : 'previous'} month', (
      tester,
    ) async {
      final (size, safeArea) = sizes.first;
      final page = await pump(tester, size: size, safeArea: safeArea);
      await tester.fling(scroll, Offset(next ? -400 : 400, 0), 1500);
      await tester.pumpAndSettle();
      expect(
        page.container.read(visibleMonthProvider),
        DateTime(2026, next ? 9 : 7),
      );
      await CalendarPageHarness.dispose(tester);
    });

    testWidgets('vertical scrolling reaches the '
        '${next ? 'next' : 'previous'} month', (tester) async {
      final page = await pump(
        tester,
        size: const Size(667, 375),
        mode: MonthNavigationMode.vertical,
      );
      final list = find.byKey(const ValueKey('continuous-month-scroll'));
      for (var i = 0; i < 4; i++) {
        await tester.drag(list, Offset(0, next ? -120 : 120));
        await tester.pumpAndSettle();
      }
      expect(
        page.container.read(visibleMonthProvider),
        DateTime(2026, next ? 9 : 7),
      );
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('an event held at the edge reaches a hidden week', (
    tester,
  ) async {
    final (size, safeArea) = sizes.first;
    final page = await pump(tester, size: size, safeArea: safeArea, perDay: 1);
    final gesture = await liftEvent(
      tester,
      tester.getCenter(
        inside(
          week(DateTime(2026, 8, 9)),
          (widget) => widget is CalendarEventDraggable,
        ).first,
      ),
    );
    final area = tester.getRect(scroll);
    await gesture.moveTo(Offset(area.center.dx, area.bottom - 4));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final target = tester.getCenter(
      find.byKey(const ValueKey('day-cell-2026-8-31')),
    );
    expect(area.contains(target), isTrue);
    await gesture.moveTo(target);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(page.events['8/9-0'].startAt, DateTime(2026, 8, 31, 8));
    await CalendarPageHarness.dispose(tester);
  });

  for (final size in [
    const Size(390, 844),
    const Size(375, 667),
    const Size(1024, 768),
  ]) {
    for (final mode in MonthNavigationMode.values) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()} '
          '${mode.name} keeps the whole month on the screen', (tester) async {
        await pump(tester, size: size, mode: mode);
        expect(scroll, findsNothing);
        if (mode == MonthNavigationMode.vertical) {
          final list = tester.widget<ListView>(
            find.byKey(const ValueKey('continuous-month-scroll')),
          );
          expect(
            list.itemExtent,
            tester
                .getSize(find.byKey(const ValueKey('continuous-month-scroll')))
                .height,
          );
        }
        await CalendarPageHarness.dispose(tester);
      });
    }
  }
}
