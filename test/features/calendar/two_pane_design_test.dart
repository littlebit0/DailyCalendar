import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_week_strip.dart';
import 'package:daily/features/calendar/widgets/design_two_pane.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

const _pane = ValueKey('design-day-panel');
const _handle = ValueKey('day-sheet-drag-handle');

void main() {
  final events = [
    pageEvent('회의', DateTime(2026, 6, 17, 9)),
    pageEvent(
      '여행',
      DateTime(2026, 6, 16),
      length: const Duration(days: 4),
      allDay: true,
    ),
  ];

  Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    Size size = const Size(402, 874),
    CalendarViewMode view = CalendarViewMode.month,
    WeekDayLayoutMode layout = WeekDayLayoutMode.list,
    TargetPlatform platform = TargetPlatform.iOS,
    double textScale = 1,
    bool dark = false,
  }) => CalendarPageHarness.pump(
    tester,
    events: events,
    size: size,
    view: view,
    platform: platform,
    textScale: textScale,
    dark: dark,
    date: DateTime(2026, 6, 17),
    now: () => DateTime(2026, 6, 17, 8),
    safeArea: platform == TargetPlatform.iOS
        ? const EdgeInsets.only(top: 59, bottom: 34)
        : EdgeInsets.zero,
    configure: (settings) => settings.copyWith(
      design: DailyDesign.twoPane,
      calendarTopScreen: CalendarTopScreen.off,
      weekDayLayoutMode: layout,
    ),
  );

  double top(WidgetTester tester) => tester.getTopLeft(find.byKey(_pane)).dy;

  Finder day(int date) => find.byKey(ValueKey('day-cell-2026-6-$date'));
  Finder dot(int date) => find.byKey(ValueKey('week-strip-2026-6-$date'));

  testWidgets('a picked day folds the month and opens its list', (
    tester,
  ) async {
    final harness = await pump(tester);
    final closed = top(tester);
    expect(find.byType(CalendarCompactMonth), findsNothing);

    await tester.tapAt(tester.getTopLeft(day(18)) + const Offset(30, 10));
    await tester.pumpAndSettle();
    expect(top(tester), lessThan(closed - 200));
    expect(find.byType(CalendarCompactMonth), findsOneWidget);
    expect(day(18), findsNothing);
    expect(harness.container.read(selectedDateProvider), DateTime(2026, 6, 18));

    // The folded month still picks days.
    await tester.tap(dot(17));
    await tester.pumpAndSettle();
    expect(find.text('회의'), findsOneWidget);
    expect(find.text('09:00'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the list is pulled up to one week and down again', (
    tester,
  ) async {
    await pump(tester);
    final closed = top(tester);

    await tester.drag(find.byKey(_handle), const Offset(0, -280));
    await tester.pumpAndSettle();
    final half = top(tester);
    expect(dot(3), findsOneWidget);

    await tester.drag(find.byKey(_handle), const Offset(0, -230));
    await tester.pumpAndSettle();
    expect(top(tester), lessThan(half - 200));
    expect(dot(17), findsOneWidget);
    expect(dot(3), findsNothing);

    // The handle works without dragging, for a mouse or a screen reader.
    await tester.tap(find.byKey(_handle));
    await tester.pumpAndSettle();
    expect(top(tester), closed);
    expect(day(17), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a mouse drags the list down over a week schedule', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(1280, 860),
      platform: TargetPlatform.macOS,
      view: CalendarViewMode.week,
      layout: WeekDayLayoutMode.schedule,
    );
    final closed = top(tester);
    await tester.tap(find.byKey(_handle));
    await tester.pumpAndSettle();
    final open = top(tester);
    expect(open, lessThan(closed - 300));

    Future<void> drag(double dy, Duration duration) async {
      final mouse = await tester.startGesture(
        tester.getCenter(find.byKey(_handle)),
        kind: PointerDeviceKind.mouse,
      );
      for (var step = 1; step <= 10; step++) {
        await mouse.moveBy(
          Offset(0, dy / 10),
          timeStamp: duration ~/ 10 * step,
        );
        await tester.pump(duration ~/ 10);
      }
      await mouse.up(timeStamp: duration);
      await tester.pumpAndSettle();
    }

    // A short slow drag goes back, a long or a quick one closes the list.
    await drag(120, const Duration(seconds: 3));
    expect(top(tester), open);
    await drag(500, const Duration(seconds: 3));
    expect(top(tester), closed);
    await drag(-120, const Duration(milliseconds: 100));
    expect(top(tester), open);
    await drag(120, const Duration(milliseconds: 100));
    expect(top(tester), closed);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a listed event moves to a date of the folded month', (
    tester,
  ) async {
    final harness = await pump(tester);
    await tester.tap(find.byKey(_handle));
    await tester.pumpAndSettle();

    final gesture = await liftEvent(tester, tester.getCenter(find.text('회의')));
    await gesture.moveTo(tester.getCenter(dot(10)));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(1, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();

    expect(harness.events['회의'].startAt, DateTime(2026, 6, 10, 9));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('lasting events open from one line', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(_handle));
    await tester.pumpAndSettle();
    expect(find.text('6월 19일까지 · 4일 중 2일째'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('day-lasting-events')));
    await tester.pumpAndSettle();
    expect(find.text('6월 19일까지 · 4일 중 2일째'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  for (final view in [CalendarViewMode.week, CalendarViewMode.day]) {
    testWidgets('the ${view.name} list adds events from its pane', (
      tester,
    ) async {
      await pump(tester, view: view);
      expect(find.byKey(_pane), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar-add-event')), findsNothing);

      await tester.tap(find.byTooltip('일정 추가').first);
      await tester.pumpAndSettle();
      expect(find.byType(EventEditorDialog), findsOneWidget);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      await CalendarPageHarness.dispose(tester);
    });

    testWidgets('the ${view.name} schedule keeps the pane below it', (
      tester,
    ) async {
      await pump(tester, view: view, layout: WeekDayLayoutMode.schedule);
      final box = tester.getRect(find.byType(DesignTwoPane));
      final closed = top(tester);
      final hours = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const ValueKey('schedule-time-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      hours.position.jumpTo(120);

      // First over a part of the schedule, then up to one week.
      await tester.tap(find.byKey(_handle));
      await tester.pumpAndSettle();
      expect(top(tester), closeTo(box.bottom - box.height * 0.68, 1));
      expect(find.byType(CalendarCompactMonth), findsNothing);
      expect(hours.mounted, isTrue);
      expect(hours.position.pixels, 120);

      await tester.tap(find.byKey(_handle));
      await tester.pumpAndSettle();
      expect(
        top(tester),
        closeTo(box.top + CalendarCompactMonth.weekHeight, 1),
      );
      expect(find.byType(CalendarCompactMonth), findsOneWidget);

      await tester.tap(find.byKey(_handle));
      await tester.pumpAndSettle();
      expect(top(tester), closed);
      expect(tester.takeException(), isNull);
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('a day of the week schedule opens a list over part of it', (
    tester,
  ) async {
    final harness = await pump(
      tester,
      view: CalendarViewMode.week,
      layout: WeekDayLayoutMode.schedule,
    );
    Finder header(int date) =>
        find.byKey(ValueKey('schedule-day-header-2026-6-$date'));
    final box = tester.getRect(find.byType(DesignTwoPane));
    final closed = top(tester);

    await tester.tap(header(18));
    await tester.pumpAndSettle();
    final open = top(tester);
    expect(open, closeTo(box.bottom - box.height * 0.68, 1));
    expect(harness.container.read(selectedDateProvider), DateTime(2026, 6, 18));

    await tester.tap(header(16));
    await tester.pumpAndSettle();
    expect(top(tester), open);
    expect(harness.container.read(selectedDateProvider), DateTime(2026, 6, 16));

    await tester.drag(find.byKey(_handle), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarCompactMonth), findsOneWidget);
    await tester.drag(find.byKey(_handle), const Offset(0, 700));
    await tester.pumpAndSettle();
    expect(top(tester), closed);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a wide week schedule stays in sight beside the list', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(900, 800),
      platform: TargetPlatform.macOS,
      view: CalendarViewMode.week,
      layout: WeekDayLayoutMode.schedule,
    );
    final box = tester.getRect(find.byType(DesignTwoPane));
    for (var stage = 0; stage < 3; stage++) {
      final list = tester.getRect(find.byKey(_pane));
      expect(list.width, 640);
      expect(list.center.dx, box.center.dx);
      expect(find.byKey(const ValueKey('schedule-timeline')), findsOneWidget);
      expect(find.byType(CalendarCompactMonth), findsNothing);
      await tester.tap(find.byKey(_handle));
      await tester.pumpAndSettle();
    }
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a tablet keeps the full width for the list', (tester) async {
    await pump(
      tester,
      size: const Size(700, 1000),
      view: CalendarViewMode.day,
      layout: WeekDayLayoutMode.schedule,
    );
    expect(tester.getSize(find.byKey(_pane)).width, 700);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a low window opens the schedule list in one step', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(402, 560),
      view: CalendarViewMode.week,
      layout: WeekDayLayoutMode.schedule,
    );
    await tester.tap(find.byKey(_handle));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarCompactMonth), findsOneWidget);
    expect(tester.takeException(), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  for (final layout in WeekDayLayoutMode.values) {
    testWidgets('${layout.name}: views change while the last one leaves', (
      tester,
    ) async {
      final harness = await pump(tester, layout: layout);
      final mode = harness.container.read(calendarViewModeProvider.notifier);
      for (final view in [
        CalendarViewMode.week,
        CalendarViewMode.month,
        CalendarViewMode.day,
        CalendarViewMode.month,
      ]) {
        mode.state = view;
        await tester.pump();
        expect(tester.takeException(), isNull, reason: view.name);
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.takeException(), isNull, reason: view.name);
      }
      await tester.pumpAndSettle();
      await tester.tap(day(18));
      await tester.pumpAndSettle();
      expect(find.byType(CalendarCompactMonth), findsOneWidget);
      expect(tester.takeException(), isNull);
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('sliding along the bar follows its order', (tester) async {
    final harness = await pump(tester);
    Future<void> slide(String from, String to) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.bySemanticsLabel(from)),
      );
      final end = tester.getCenter(find.bySemanticsLabel(to));
      await gesture.moveTo(end - const Offset(20, 0));
      await gesture.moveTo(end);
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await slide('월간', '일간');
    expect(
      harness.container.read(calendarViewModeProvider),
      CalendarViewMode.day,
    );
    await slide('일간', '주간');
    expect(
      harness.container.read(calendarViewModeProvider),
      CalendarViewMode.week,
    );
    await slide('주간', '빠른 보기');
    expect(find.byKey(_pane), findsNothing);
    expect(find.byKey(const ValueKey('calendar-add-event')), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a short window opens the day over the calendar', (tester) async {
    await pump(tester, size: const Size(874, 402));
    expect(find.byKey(_pane), findsNothing);
    expect(find.byKey(const ValueKey('calendar-add-event')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a resize keeps the open list and the calendar apart', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(_handle));
    await tester.pumpAndSettle();
    for (final size in const [Size(402, 640), Size(402, 402), Size(402, 874)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
    }
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a wide window keeps the pane at its side', (tester) async {
    await pump(
      tester,
      size: const Size(1280, 800),
      platform: TargetPlatform.macOS,
    );
    expect(find.byType(DesignTwoPane), findsNothing);
    expect(find.text('회의'), findsWidgets);
    await CalendarPageHarness.dispose(tester);

    await pump(
      tester,
      size: const Size(900, 800),
      platform: TargetPlatform.macOS,
    );
    expect(find.byType(DesignTwoPane), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  for (final dark in [false, true]) {
    for (final view in CalendarViewMode.values) {
      testWidgets('large text fits a small phone, ${view.name}, dark $dark', (
        tester,
      ) async {
        await pump(
          tester,
          view: view,
          size: const Size(320, 700),
          textScale: 2,
          dark: dark,
        );
        if (find.byKey(_handle).evaluate().isNotEmpty) {
          await tester.tap(find.byKey(_handle));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await CalendarPageHarness.dispose(tester);
      });
    }
  }
}
