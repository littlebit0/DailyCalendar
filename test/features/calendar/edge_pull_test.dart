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
    MonthNavigationMode mode = MonthNavigationMode.vertical,
  }) async {
    final page = await CalendarPageHarness.pump(
      tester,
      events: events,
      size: size,
      platform: platform,
      view: view,
      date: day,
      now: () => DateTime(2026, 6, 1, 9),
      configure: (settings) => settings.copyWith(
        weekDayLayoutMode: layout,
        design: design,
        monthNavigationMode: mode,
      ),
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

  const wide = Size(1200, 800);
  final ring = find.byKey(const ValueKey('edge-pull-ring'));
  final many = [
    for (var i = 1; i <= 25; i++) pageEvent('$i', DateTime(2026, 3, i, 9)),
  ];

  // The three screens, with what they show now and beside it.
  final screens = {
    '빠른 보기': (CalendarViewMode.week, true, '달', DateTime(2026, 3)),
    '주간': (CalendarViewMode.week, false, '주', day),
    '일간': (CalendarViewMode.day, false, '날', day),
  };
  DateTime beside(String screen, int direction) => switch (screen) {
    '빠른 보기' => DateTime(2026, 3 + direction),
    '주간' => DateTime(2026, 3, 4 + 7 * direction),
    _ => DateTime(2026, 3, 4 + direction),
  };

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    for (final MapEntry(key: screen, value: (view, quick, unit, shown))
        in screens.entries) {
      testWidgets('${platform.name} wheel pulls at the ends of $screen', (
        tester,
      ) async {
        final page = await pump(
          tester,
          platform: platform,
          view: view,
          quick: quick,
          size: wide,
          events: many,
        );
        DateTime now() => page.container.read(
          quick ? visibleMonthProvider : selectedDateProvider,
        );
        final at = tester.getCenter(list);
        var time = const Duration(seconds: 1);
        Future<void> wheel(double dy, Duration after) async {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              timeStamp: time,
              position: at,
              scrollDelta: Offset(0, dy),
            ),
          );
          time += after;
          for (var i = 0; i < 4; i++) {
            await tester.pump(after ~/ 4);
          }
        }

        const quickly = Duration(milliseconds: 40);
        const slowly = Duration(milliseconds: 300);
        for (final direction in [1, -1]) {
          final name = direction > 0 ? '다음' : '이전';
          await toEdge(tester, top: direction < 0);
          expect(now(), shown);
          final end = position(tester);
          end.jumpTo(
            end.pixels +
                (end.axisDirection == AxisDirection.up ? 150 : -150) *
                    direction,
          );
          await tester.pumpAndSettle();
          time += const Duration(seconds: 1);

          // Rolling on to the end stops there, however long it rolls.
          for (var i = 0; i < 20; i++) {
            await wheel(100.0 * direction, quickly);
            expect(ring, findsNothing);
          }
          expect(direction > 0 ? atBottom(tester) : atTop(tester), isTrue);
          expect(now(), shown);

          // One notch pulls a little, and goes back when no other comes.
          time += slowly;
          await wheel(100.0 * direction, slowly);
          expect(ring, findsOneWidget);
          expect(find.text('더 굴리면 $name $unit로 이동'), findsOneWidget);
          await tester.pump(const Duration(seconds: 1));
          await tester.pumpAndSettle();
          expect(ring, findsNothing);
          expect(now(), shown);
          time += const Duration(seconds: 2);

          // Turning back takes the pull back.
          await wheel(100.0 * direction, slowly);
          expect(ring, findsOneWidget);
          await wheel(-1.0 * direction, slowly);
          await tester.pumpAndSettle();
          expect(ring, findsNothing);
          expect(now(), shown);
          await toEdge(tester, top: direction < 0);
          time += slowly;

          // Notch by notch the ring fills; full, it shows so and moves on.
          await wheel(100.0 * direction, slowly);
          await wheel(100.0 * direction, slowly);
          expect(find.text('더 굴리면 $name $unit로 이동'), findsOneWidget);
          expect(now(), shown);
          await wheel(100.0 * direction, const Duration(milliseconds: 200));
          expect(find.text('$name $unit로 이동'), findsOneWidget);
          expect(now(), shown);

          // The wheel that keeps rolling does not go two pages.
          for (var i = 0; i < 20; i++) {
            await wheel(1.0 * direction, quickly);
          }
          await tester.pumpAndSettle();
          expect(now(), beside(screen, direction));
          expect(tester.takeException(), isNull);
          page.container
                  .read(
                    (quick ? visibleMonthProvider : selectedDateProvider)
                        .notifier,
                  )
                  .state =
              shown;
          await tester.pumpAndSettle();
        }
        await CalendarPageHarness.dispose(tester);
      });
    }
  }

  for (final MapEntry(key: screen, value: (view, quick, _, shown))
      in screens.entries) {
    testWidgets('a button takes over from a full wheel in $screen', (
      tester,
    ) async {
      final page = await pump(
        tester,
        platform: TargetPlatform.macOS,
        view: view,
        quick: quick,
        size: wide,
        events: many,
      );
      DateTime now() => page.container.read(
        quick ? visibleMonthProvider : selectedDateProvider,
      );
      await toEdge(tester, top: false);
      final at = tester.getCenter(list);
      for (var i = 0; i < 3; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            timeStamp: Duration(seconds: 1, milliseconds: 300 * i),
            position: at,
            scrollDelta: const Offset(0, 100),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(now(), shown);
      await tester.tap(find.byTooltip('이전'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(now(), beside(screen, -1));
      await CalendarPageHarness.dispose(tester);
    });

    for (final mode in MonthNavigationMode.values) {
      testWidgets('a sideways wheel takes over from a button in $screen, '
          '${mode.name}', (tester) async {
        final page = await pump(
          tester,
          platform: TargetPlatform.macOS,
          view: view,
          quick: quick,
          size: wide,
          events: many,
          mode: mode,
        );
        DateTime now() => page.container.read(
          quick ? visibleMonthProvider : selectedDateProvider,
        );
        final controller = tester
            .widget<PageView>(
              find.ancestor(of: list, matching: find.byType(PageView)).first,
            )
            .controller!;
        final from = controller.page!.round();
        final at = tester.getCenter(list);
        Future<void> sideways(int second) => tester.sendEventToBinding(
          PointerScrollEvent(
            timeStamp: Duration(seconds: second),
            position: at,
            scrollDelta: const Offset(100, 0),
          ),
        );
        await tester.tap(find.byTooltip('다음'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await sideways(1);
        await tester.pumpAndSettle();
        // Sideways the pager itself moves, and may take the wheel for itself.
        final pages = controller.page!.round() - from;
        if (mode == MonthNavigationMode.vertical) expect(pages, 2);
        expect(now(), beside(screen, pages));
        // The date keeps following the pages.
        await sideways(3);
        await tester.pumpAndSettle();
        expect(controller.page, from + pages + 1);
        expect(now(), beside(screen, pages + 1));
        expect(tester.takeException(), isNull);
        await CalendarPageHarness.dispose(tester);
      });
    }
  }

  testWidgets('a wheel that sends parts of a notch fills no faster', (
    tester,
  ) async {
    final page = await pump(tester, platform: TargetPlatform.macOS, size: wide);
    await toBottom(tester);
    // Ten parts within 50 ms are one notch.
    for (var i = 0; i < 10; i++) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          timeStamp: Duration(milliseconds: 1000 + 5 * i),
          position: tester.getCenter(list),
          scrollDelta: const Offset(0, 40),
        ),
      );
      await tester.pump(const Duration(milliseconds: 5));
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('더 굴리면 다음 주로 이동'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(page.container.read(selectedDateProvider), day);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a trackpad pulls again while its fling still runs', (
    tester,
  ) async {
    final page = await pump(tester, platform: TargetPlatform.macOS, size: wide);
    final at = tester.getCenter(list);
    await tester.trackpadFling(list, const Offset(0, -400), 3000);
    while (!atBottom(tester)) {
      await tester.pump(const Duration(milliseconds: 8));
    }
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(at);
    for (var i = 1; i <= 10; i++) {
      await pad.panZoomUpdate(at, pan: Offset(0, -20.0 * i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('놓으면 다음 주로 이동'), findsOneWidget);
    expect(page.container.read(selectedDateProvider), day);
    await pad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(page.container.read(selectedDateProvider), DateTime(2026, 3, 11));
    await CalendarPageHarness.dispose(tester);
  });

  // --- The way a page changes follows the setting.

  // How far the list on screen is from where it rests. The pages beside it
  // may be built too.
  Offset listOffset(WidgetTester tester, Offset rest) {
    final shown = find
        .byType(EdgePull)
        .evaluate()
        .firstWhere(
          (element) =>
              (element.renderObject! as RenderBox).localToGlobal(Offset.zero) ==
              rest,
        );
    return tester.getTopLeft(
          find
              .descendant(
                of: find.byElementPredicate((element) => element == shown),
                matching: find.byType(Scrollable),
              )
              .first,
        ) -
        rest;
  }

  for (final design in DailyDesign.values) {
    for (final mode in MonthNavigationMode.values) {
      for (final MapEntry(key: screen, value: (view, quick, _, shown))
          in screens.entries) {
        testWidgets('${design.name} $screen changes ${mode.name}ly', (
          tester,
        ) async {
          final page = await pump(
            tester,
            design: design,
            view: view,
            quick: quick,
            platform: TargetPlatform.macOS,
            size: wide,
            events: many,
            // The setting takes effect without a restart.
            mode: MonthNavigationMode.values.firstWhere((m) => m != mode),
          );
          page.container.read(appSettingsProvider.notifier).state = page
              .container
              .read(appSettingsProvider)
              .copyWith(monthNavigationMode: mode);
          await tester.pumpAndSettle();
          DateTime now() => page.container.read(
            quick ? visibleMonthProvider : selectedDateProvider,
          );
          final sideways = mode == MonthNavigationMode.horizontal;
          // Found once: mid-change nothing on screen can be hit.
          final pager = find
              .ancestor(of: list, matching: find.byType(PageView))
              .evaluate()
              .first;
          final views = find.byElementPredicate((element) => element == pager);
          final rest = tester.getTopLeft(list);
          final controller = tester.widget<PageView>(views).controller!;

          for (final direction in [1, -1]) {
            // The button.
            final from = controller.page!;
            await tester.tap(find.byTooltip(direction > 0 ? '다음' : '이전'));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 60));
            final moved = tester.getTopLeft(views);
            await tester.pumpAndSettle();
            final still = tester.getTopLeft(views);
            expect(now(), beside(screen, direction));
            expect(controller.page, from + direction);
            expect(moved.dx, still.dx);
            if (sideways) {
              expect(moved.dy, still.dy);
            } else {
              expect((moved.dy - still.dy).sign, direction);
            }

            // Back, quickly and once too often: as many pages as taps.
            for (var i = 0; i < 2; i++) {
              await tester.tap(find.byTooltip(direction > 0 ? '이전' : '다음'));
              await tester.pump(const Duration(milliseconds: 40));
            }
            if (sideways) {
              expect((controller.page! - from) * direction, greaterThan(-1));
            }
            await tester.pumpAndSettle();
            expect(now(), beside(screen, -direction));
            await tester.tap(find.byTooltip(direction > 0 ? '다음' : '이전'));
            await tester.pumpAndSettle();
            expect(now(), shown);

            // The pull.
            await toEdge(tester, top: direction < 0);
            final finger = await tester.startGesture(tester.getCenter(list));
            for (var i = 0; i < 10; i++) {
              await finger.moveBy(Offset(0, -20.0 * direction));
              await tester.pump(const Duration(milliseconds: 16));
            }
            // While pulled the list follows the finger in both.
            expect(listOffset(tester, rest).dx, 0);
            expect(listOffset(tester, rest).dy.sign, -direction);
            await finger.up();
            await tester.pump();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 80));
            expect(now(), beside(screen, direction));
            final coming = listOffset(tester, rest);
            expect(coming.dx.sign, sideways ? direction : 0);
            expect(coming.dy.sign, sideways ? 0 : direction);
            await tester.pumpAndSettle();
            expect(listOffset(tester, rest), Offset.zero);
            expect(direction > 0 ? atTop(tester) : atBottom(tester), isTrue);
            await tester.tap(find.byTooltip(direction > 0 ? '이전' : '다음'));
            await tester.pumpAndSettle();
            expect(now(), shown);
          }
          expect(tester.takeException(), isNull);
          await CalendarPageHarness.dispose(tester);
        });
      }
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
