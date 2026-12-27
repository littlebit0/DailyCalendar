import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/edge_pull.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';
import '../../support/page_button.dart';

/// Pulling the quick view and the schedules past their ends (#1883).
void main() {
  // A Wednesday, far from today, so that nothing opens at the present hour.
  final day = DateTime(2026, 3, 4);

  Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    CalendarViewMode view = CalendarViewMode.week,
    WeekDayLayoutMode layout = WeekDayLayoutMode.schedule,
    DailyDesign design = DailyDesign.line,
    TargetPlatform platform = TargetPlatform.iOS,
    Size size = const Size(390, 844),
    List<CalendarEvent> events = const [],
    bool quick = false,
  }) async {
    final page = await CalendarPageHarness.pump(
      tester,
      events: events,
      size: size,
      platform: platform,
      view: view,
      date: day,
      now: () => DateTime(2026, 6, 1, 9),
      configure: (settings) =>
          settings.copyWith(weekDayLayoutMode: layout, design: design),
    );
    if (quick) {
      await tester.tap(pageButton('빠른 보기'));
      await tester.pumpAndSettle();
    }
    return page;
  }

  // The pages beside this one may be built too.
  final list = find.byType(EdgePull).hitTestable();
  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)).first,
      )
      .position;
  // The quick view of a past month is laid out upward from its last day.
  double edge(ScrollPosition position, {required bool top}) =>
      top == (position.axisDirection == AxisDirection.up)
      ? position.maxScrollExtent
      : position.minScrollExtent;
  bool atTop(WidgetTester tester) =>
      position(tester).pixels == edge(position(tester), top: true);
  bool atBottom(WidgetTester tester) =>
      position(tester).pixels == edge(position(tester), top: false);

  // A long list knows its whole length only once it was scrolled through.
  Future<void> toEdge(WidgetTester tester, {required bool top}) async {
    while (position(tester).pixels != edge(position(tester), top: top)) {
      position(tester).jumpTo(edge(position(tester), top: top));
      await tester.pumpAndSettle();
    }
  }

  Future<void> toTop(WidgetTester tester) => toEdge(tester, top: true);
  Future<void> toBottom(WidgetTester tester) => toEdge(tester, top: false);

  Future<void> pull(WidgetTester tester, double dy) async {
    await tester.timedDrag(
      list,
      Offset(0, dy),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
  }

  for (final design in DailyDesign.values) {
    for (final (view, days) in [
      (CalendarViewMode.week, 7),
      (CalendarViewMode.day, 1),
    ]) {
      testWidgets('${design.name} ${view.name} schedule moves by $days days', (
        tester,
      ) async {
        final page = await pump(tester, view: view, design: design);
        DateTime date() => page.container.read(selectedDateProvider);

        await toBottom(tester);
        await pull(tester, -200);
        expect(date(), DateTime(2026, 3, 4 + days));
        expect(atTop(tester), isTrue);

        await pull(tester, 200);
        expect(date(), day);
        expect(atBottom(tester), isTrue);

        // Not far enough.
        await pull(tester, -80);
        expect(date(), day);
        expect(find.byKey(const ValueKey('edge-pull-ring')), findsNothing);
        expect(tester.takeException(), isNull);
        await CalendarPageHarness.dispose(tester);
      });
    }

    testWidgets('${design.name} quick view moves by a month', (tester) async {
      final page = await pump(
        tester,
        design: design,
        quick: true,
        events: [
          for (var month = 2; month <= 4; month++)
            for (var i = 1; i <= 25; i++)
              pageEvent('$month-$i', DateTime(2026, month, i, 9)),
        ],
      );
      DateTime month() => page.container.read(visibleMonthProvider);

      await toBottom(tester);
      expect(find.text('3월 끝').hitTestable(), findsOneWidget);
      await pull(tester, -200);
      expect(month(), DateTime(2026, 4));
      expect(atTop(tester), isTrue);
      expect(find.text('4월 시작').hitTestable(), findsOneWidget);

      await pull(tester, 200);
      expect(month(), DateTime(2026, 3));
      expect(atBottom(tester), isTrue);
      expect(find.text('3월 끝').hitTestable(), findsOneWidget);

      await toTop(tester);
      await pull(tester, 200);
      expect(month(), DateTime(2026, 2));
      expect(atBottom(tester), isTrue);
      expect(tester.takeException(), isNull);
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('scrolling to the end stops there', (tester) async {
    final page = await pump(tester);
    position(tester).jumpTo(position(tester).maxScrollExtent - 60);
    await tester.pumpAndSettle();
    await pull(tester, -300);
    expect(atBottom(tester), isTrue);
    expect(page.container.read(selectedDateProvider), day);
    await tester.fling(list, const Offset(0, 300), 6000);
    await tester.pumpAndSettle();
    expect(page.container.read(selectedDateProvider), day);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the pull tells where it leads and can be taken back', (
    tester,
  ) async {
    final page = await pump(tester);
    await toBottom(tester);
    final finger = await tester.startGesture(tester.getCenter(list));
    for (var i = 0; i < 4; i++) {
      await finger.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('더 당기면 다음 주로 이동'), findsOneWidget);
    expect(find.text('3월 8일 – 3월 14일'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await finger.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('놓으면 다음 주로 이동'), findsOneWidget);
    final bottom = position(tester).pixels;
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byKey(const ValueKey('edge-pull-ring')), findsNothing);
    // What the pull did not need scrolls the list.
    expect(position(tester).pixels, lessThan(bottom));
    await finger.up();
    await tester.pumpAndSettle();
    expect(page.container.read(selectedDateProvider), day);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a month without events can be pulled both ways', (tester) async {
    final page = await pump(tester, quick: true);
    expect(find.text('일정이 없어요.').hitTestable(), findsOneWidget);
    await pull(tester, -200);
    expect(page.container.read(visibleMonthProvider), DateTime(2026, 4));
    await pull(tester, 200);
    await pull(tester, 200);
    expect(page.container.read(visibleMonthProvider), DateTime(2026, 2));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a trackpad pulls too', (tester) async {
    final page = await pump(
      tester,
      platform: TargetPlatform.macOS,
      size: const Size(1200, 800),
    );
    await toBottom(tester);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    final at = tester.getCenter(list);
    await pad.panZoomStart(at);
    for (var i = 1; i <= 10; i++) {
      await pad.panZoomUpdate(at, pan: Offset(0, -20.0 * i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(page.container.read(selectedDateProvider), DateTime(2026, 3, 11));
    await CalendarPageHarness.dispose(tester);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    for (final quick in [false, true]) {
      testWidgets('${platform.name} wheel stops at the end, then moves on '
          '(${quick ? 'quick view' : 'schedule'})', (tester) async {
        final page = await pump(
          tester,
          platform: platform,
          quick: quick,
          size: const Size(1200, 800),
          events: [
            for (var i = 1; i <= 25; i++)
              pageEvent('$i', DateTime(2026, 3, i, 9)),
          ],
        );
        final next = quick ? DateTime(2026, 4) : DateTime(2026, 3, 11);
        DateTime shown() => page.container.read(
          quick ? visibleMonthProvider : selectedDateProvider,
        );
        final before = shown();
        await toBottom(tester);
        final scroll = position(tester);
        scroll.jumpTo(
          scroll.pixels +
              (scroll.axisDirection == AxisDirection.up ? 150 : -150),
        );
        await tester.pumpAndSettle();
        var time = const Duration(seconds: 1);
        Future<void> wheel() async {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              timeStamp: time,
              position: tester.getCenter(list),
              scrollDelta: const Offset(0, 100),
            ),
          );
          await tester.pump(const Duration(milliseconds: 200));
        }

        for (var i = 0; i < 6; i++) {
          await wheel();
          time += const Duration(milliseconds: 60);
        }
        await tester.pumpAndSettle();
        expect(shown(), before);
        expect(atBottom(tester), isTrue);

        time += const Duration(milliseconds: 400);
        await wheel();
        await tester.pumpAndSettle();
        expect(shown(), next);
        expect(atTop(tester), isTrue);
        await CalendarPageHarness.dispose(tester);
      });
    }
  }

  testWidgets('the list form has nothing to pull', (tester) async {
    await pump(tester, layout: WeekDayLayoutMode.list);
    expect(find.byType(EdgePull), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('without animations the page changes at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final page = await pump(tester);
    await toBottom(tester);
    await pull(tester, -200);
    expect(page.container.read(selectedDateProvider), DateTime(2026, 3, 11));
    expect(atTop(tester), isTrue);
    await CalendarPageHarness.dispose(tester);
  });
}
