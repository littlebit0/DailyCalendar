import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:daily/features/calendar/widgets/moving_selection.dart';
import 'package:daily/features/calendar/widgets/page_motion.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

const _names = {
  CalendarLineBarItem.month: '월간',
  CalendarLineBarItem.week: '주간',
  CalendarLineBarItem.day: '일간',
  CalendarLineBarItem.quickView: '빠른 보기',
  CalendarLineBarItem.timetable: '시간표',
  CalendarLineBarItem.imogi: '잊모기',
};

final _bar = find.byType(CalendarLineBar);
final _menu = find.byKey(const ValueKey('narrow-window-menu'));

/// Whether a phone has the button of [item] above the calendar.
bool _above(CalendarLineBarItem item) =>
    item.isView || item == CalendarLineBarItem.quickView;

/// The button of [item], next to that of [other].
Finder _button(CalendarLineBarItem item, CalendarLineBarItem other) {
  if (_bar.evaluate().isNotEmpty) {
    return _above(item) && _above(other)
        ? find.byKey(ValueKey('design-view-${item.name}'))
        : find.descendant(
            of: _bar,
            matching: find.byTooltip(_above(item) ? '캘린더' : _names[item]!),
          );
  }
  if (_menu.evaluate().isEmpty && !(item.isView && other.isView)) {
    final name = item.isView ? 'month' : item.name;
    return find.byKey(ValueKey('side-bar-$name'));
  }
  if (item.isView) return find.byKey(ValueKey('design-view-${item.name}'));
  // Views and pages are side by side, pages are below each other.
  return other.isView
      ? _menu
      : find.widgetWithText(PopupMenuItem<VoidCallback>, _names[item]!);
}

/// The direction from the button of [from] to that of [to] on the screen.
Offset _direction(
  WidgetTester tester,
  CalendarLineBarItem from,
  CalendarLineBarItem to,
) {
  final way =
      tester.getCenter(_button(to, from)) - tester.getCenter(_button(from, to));
  return way.dx.abs() > way.dy.abs()
      ? Offset(way.dx.sign, 0)
      : Offset(0, way.dy.sign);
}

/// Where each page is, in parts of its size.
Map<CalendarLineBarItem, Offset> _pages(WidgetTester tester) => {
  for (final slide in tester.widgetList<SlideTransition>(
    find.descendant(
      of: find.byKey(const ValueKey('calendar-content-switcher')),
      matching: find.byType(SlideTransition),
    ),
  ))
    if (slide.child?.key case ValueKey<CalendarLineBarItem>(:final value))
      value: tester
          .widgetList<PageMotion>(_on(value, find.byType(PageMotion)))
          .first
          .offset
          .value,
};

/// [part] of the page of [item].
Finder _on(CalendarLineBarItem item, Finder part) => find.descendant(
  of: find.descendant(
    of: find.byKey(const ValueKey('calendar-content-switcher')),
    matching: find.byKey(ValueKey(item)),
  ),
  matching: part,
);

/// The row or column of buttons [button] is in.
Finder _selection(Finder button) => find.ancestor(
  of: button,
  matching: find.byType(MovingSelection<CalendarLineBarItem>),
);

/// The mark of the selected button.
Rect _mark(WidgetTester tester, Finder selection) {
  late RRect mark;
  expect(
    tester.renderObject(
      find.descendant(of: selection, matching: find.byType(CustomPaint)).first,
    ),
    paints..something((method, arguments) {
      if (method != #drawRRect) return false;
      mark = arguments.first as RRect;
      return true;
    }),
  );
  return mark.outerRect.shift(tester.getTopLeft(selection));
}

void main() {
  const layouts = {
    'bottom bar': (Size(393, 852), TargetPlatform.iOS),
    'side bar': (Size(1280, 800), TargetPlatform.macOS),
    'tablet side bar': (Size(1194, 834), TargetPlatform.android),
    'narrow window': (Size(680, 800), TargetPlatform.windows),
  };

  Future<CalendarPageHarness> pump(
    WidgetTester tester,
    String layout,
    DailyDesign design,
  ) => CalendarPageHarness.pump(
    tester,
    events: const [],
    size: layouts[layout]!.$1,
    platform: layouts[layout]!.$2,
    date: DateTime(2026, 6, 17),
    configure: (settings) => settings.copyWith(design: design),
  );

  for (final design in DailyDesign.values) {
    for (final layout in layouts.keys) {
      testWidgets('${design.name}, $layout: pages come from their button', (
        tester,
      ) async {
        final page = await pump(tester, layout, design);
        var from = CalendarLineBarItem.month;
        final items = CalendarLineBarItem.values.sublist(0, 6);
        final moves = [
          for (final (i, item) in items.indexed) ...[
            if (i > 0) item,
            for (final other in items.skip(i + 1)) ...[other, item],
          ],
        ];
        for (final to in moves) {
          if (_bar.evaluate().isNotEmpty &&
              !_above(from) &&
              to == CalendarLineBarItem.quickView) {
            // The quick view is above the calendar only.
            await tester.tap(_button(CalendarLineBarItem.month, from));
            await tester.pumpAndSettle();
            from = CalendarLineBarItem.values.byName(
              page.container.read(calendarViewModeProvider).name,
            );
          }
          final menu = _menu.evaluate().isNotEmpty && !to.isView;
          if (menu) {
            await tester.tap(_menu);
            await tester.pumpAndSettle();
          }
          final way = _direction(tester, from, to);
          final reopens = _bar.evaluate().isEmpty
              ? _menu.evaluate().isEmpty && !from.isView
              : !_above(from);
          if (reopens && to.isView) {
            // The calendar opens in the view that was left.
            page.container.read(calendarViewModeProvider.notifier).state =
                CalendarViewMode.values.byName(to.name);
            await tester.pump();
          }
          await tester.tap(
            menu
                ? find.widgetWithText(PopupMenuItem<VoidCallback>, _names[to]!)
                : _button(to, from),
          );
          // The menu closes before it opens the page.
          for (var i = 0; i < 40 && !_pages(tester).containsKey(to); i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pump(const Duration(milliseconds: 60));
          final reason = '${from.name} to ${to.name}';
          final pages = _pages(tester);
          expect(pages.keys, unorderedEquals([from, to]), reason: reason);
          final at = pages[to]!;
          expect(Offset(at.dx.sign, at.dy.sign), way, reason: reason);
          expect(at.distance, inExclusiveRange(0, 1), reason: reason);
          // The new page pushes the old one.
          expect(
            (at - pages[from]! - way).distance,
            moreOrLessEquals(0),
            reason: reason,
          );
          await tester.pumpAndSettle();
          expect(_pages(tester)[to], Offset.zero, reason: reason);
          expect(
            page.container.read(selectedDateProvider),
            DateTime(2026, 6, 17),
          );
          from = to;
        }
        expect(tester.takeException(), isNull);
        await CalendarPageHarness.dispose(tester);
      });
    }

    testWidgets('${design.name}: the mark moves to the new button', (
      tester,
    ) async {
      for (final (layout, from, to) in const [
        ('bottom bar', CalendarLineBarItem.month, CalendarLineBarItem.day),
        ('bottom bar', CalendarLineBarItem.day, CalendarLineBarItem.imogi),
        ('side bar', CalendarLineBarItem.month, CalendarLineBarItem.timetable),
        ('side bar', CalendarLineBarItem.month, CalendarLineBarItem.day),
      ]) {
        await pump(tester, layout, design);
        final reason = '$layout ${from.name} to ${to.name}';
        if (from != CalendarLineBarItem.month) {
          await tester.tap(_button(from, CalendarLineBarItem.month));
          await tester.pumpAndSettle();
        }
        final selection = _selection(_button(to, from));
        final start = tester.getCenter(_button(from, to));
        expect(
          (_mark(tester, selection).center - start).distance,
          lessThan(4),
          reason: reason,
        );
        await tester.tap(_button(to, from));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final middle = _mark(tester, selection).center;
        await tester.pumpAndSettle();
        final end = tester.getCenter(_button(to, from));
        expect(
          (_mark(tester, selection).center - end).distance,
          lessThan(4),
          reason: reason,
        );
        expect((middle - start).distance, greaterThan(4), reason: reason);
        expect((middle - end).distance, greaterThan(4), reason: reason);
        await CalendarPageHarness.dispose(tester);
      }
    });

    for (final layout in ['bottom bar', 'side bar']) {
      testWidgets('${design.name}, $layout: quick taps end at the last page', (
        tester,
      ) async {
        await pump(tester, layout, design);
        final taps = layout == 'bottom bar'
            ? const [
                CalendarLineBarItem.day,
                CalendarLineBarItem.quickView,
                CalendarLineBarItem.week,
                CalendarLineBarItem.imogi,
                CalendarLineBarItem.week,
              ]
            : const [
                CalendarLineBarItem.imogi,
                CalendarLineBarItem.quickView,
                CalendarLineBarItem.timetable,
                CalendarLineBarItem.month,
                CalendarLineBarItem.quickView,
              ];
        var last = CalendarLineBarItem.month;
        for (final item in taps) {
          await tester.tap(
            _button(
              item,
              layout == 'bottom bar' ? last : CalendarLineBarItem.imogi,
            ),
          );
          last = item;
          final before = _pages(tester);
          await tester.pump();
          final after = _pages(tester);
          for (final page in before.keys) {
            expect(
              (after[page]! - before[page]!).distance,
              moreOrLessEquals(0),
              reason: '${page.name} jumps when ${item.name} is tapped',
            );
          }
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();
        expect(_pages(tester), {taps.last: Offset.zero});
        expect(tester.takeException(), isNull);
        await CalendarPageHarness.dispose(tester);
      });

      testWidgets('${design.name}, $layout: reduced motion changes at once', (
        tester,
      ) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await pump(tester, layout, design);
        var from = CalendarLineBarItem.month;
        for (final to in const [
          CalendarLineBarItem.quickView,
          CalendarLineBarItem.timetable,
          CalendarLineBarItem.month,
        ]) {
          await tester.tap(_button(to, from));
          await tester.pump();
          expect(_pages(tester), {to: Offset.zero});
          final selection = _selection(_button(to, from));
          expect(
            (_mark(tester, selection).center -
                    tester.getCenter(_button(to, from)))
                .distance,
            lessThan(4),
          );
          from = to;
        }
        await tester.pumpAndSettle();
        await CalendarPageHarness.dispose(tester);
      });
    }
  }

  /// Opens [to] on a phone and stops on the way.
  Future<void> open(
    WidgetTester tester,
    CalendarLineBarItem to, {
    int milliseconds = 60,
  }) async {
    await tester.tap(_button(to, CalendarLineBarItem.month));
    await tester.pump();
    // Reads the events of the new page.
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(Duration(milliseconds: milliseconds));
  }

  Rect place(WidgetTester tester, CalendarLineBarItem item, Key key) =>
      tester.getRect(_on(item, find.byKey(key)).first);

  /// Where the first piece is that moves with the page of [item].
  Rect moved(WidgetTester tester, CalendarLineBarItem item) => tester.getRect(
    find
        .descendant(
          of: _on(
            item,
            find.byWidgetPredicate(
              (widget) => widget is PagePiece && widget.part == null,
            ),
          ).first,
          matching: find.byType(RepaintBoundary),
        )
        .first,
  );

  Matcher same(Rect rect) => rectMoreOrLessEquals(rect, epsilon: 0.01);

  Future<CalendarPageHarness> phone(
    WidgetTester tester,
    DailyDesign design, {
    CalendarLineBarItem view = CalendarLineBarItem.month,
    WeekDayLayoutMode mode = WeekDayLayoutMode.list,
  }) => CalendarPageHarness.pump(
    tester,
    size: const Size(393, 852),
    date: DateTime(2026, 6, 17),
    now: () => DateTime(2026, 6, 17, 12),
    view: CalendarViewMode.values.byName(view.name),
    events: [
      pageEvent('회의', DateTime(2026, 6, 17, 9)),
      pageEvent(
        '1학기 수업 기간',
        DateTime(2026, 6),
        length: const Duration(days: 25),
        allDay: true,
      ).copyWith(category: EventCategory.fromStored('academic_smu')),
    ],
    configure: (settings) =>
        settings.copyWith(design: design, weekDayLayoutMode: mode),
  );

  const strip = ValueKey('calendar-week-strip');
  const pane = ValueKey('design-day-panel');
  const week = CalendarLineBarItem.week;
  const day = CalendarLineBarItem.day;
  const month = CalendarLineBarItem.month;

  for (final design in DailyDesign.values) {
    testWidgets('${design.name}: the week stays between week and day', (
      tester,
    ) async {
      await phone(tester, design, view: week);
      final before = place(tester, week, strip);
      await open(tester, day);
      final leaving = place(tester, week, strip);
      final entering = place(tester, day, strip);
      expect(leaving.left, before.left);
      // A title of another height moves the page: with it, not at once.
      expect(leaving.top, closeTo(before.top, 5));
      expect(entering.topLeft, offsetMoreOrLessEquals(leaving.topLeft));
      expect(moved(tester, day).left, inExclusiveRange(0, 393));
      expect(moved(tester, week).left, inExclusiveRange(-393, 60));
      await tester.pumpAndSettle();
      expect(place(tester, day, strip).left, before.left);
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('two panes: the day list stays, only the calendar changes', (
    tester,
  ) async {
    await phone(tester, DailyDesign.twoPane, mode: WeekDayLayoutMode.schedule);
    final before = place(tester, month, pane);
    await open(tester, week);
    expect(place(tester, month, pane), same(before));
    expect(place(tester, week, pane), same(before));
    expect(moved(tester, week).left, inExclusiveRange(0, 393));
    expect(moved(tester, month).left, inExclusiveRange(-393, 0));
    await tester.pumpAndSettle();
    expect(place(tester, week, pane), same(before));
    expect(moved(tester, week).left, 0);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('two panes: the day list grows to the list of the day', (
    tester,
  ) async {
    await phone(tester, DailyDesign.twoPane);
    final closed = place(tester, month, pane);
    await open(tester, day);
    final growing = place(tester, day, pane);
    expect(growing.left, 0);
    expect(growing.top, lessThan(closed.top));
    await tester.pumpAndSettle();
    final open_ = place(tester, day, pane);
    expect(open_.top, lessThan(growing.top));
    await open(tester, month);
    expect(place(tester, month, pane), same(closed));
    expect(place(tester, day, pane).top, greaterThan(open_.top));
    await tester.pumpAndSettle();
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('scroll: the small month folds to the week and opens again', (
    tester,
  ) async {
    await phone(tester, DailyDesign.scroll);
    const handle = ValueKey('agenda-fold-handle');
    final unfolded = place(tester, month, handle);
    await open(tester, day);
    final folding = place(tester, month, handle);
    expect(folding.left, unfolded.left);
    expect(folding.top, lessThan(unfolded.top));
    expect(place(tester, day, strip).left, greaterThanOrEqualTo(0));
    expect(moved(tester, day).left, inExclusiveRange(0, 393));
    await tester.pumpAndSettle();
    await open(tester, month);
    expect(place(tester, month, handle).top, lessThan(unfolded.top));
    await tester.pumpAndSettle();
    expect(place(tester, month, handle), unfolded);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('rail: the academic periods stay, the days change', (
    tester,
  ) async {
    await phone(tester, DailyDesign.rail);
    const rail = ValueKey('semester-rail');
    final before = place(tester, month, rail);
    final days = find.byKey(const ValueKey('day-cell-2026-6-17'));
    final cell = tester.getRect(days);
    await open(tester, week);
    expect(place(tester, month, rail).left, before.left);
    expect(place(tester, week, rail).left, before.left);
    expect(tester.getRect(days).left, lessThan(cell.left));
    await tester.pumpAndSettle();
    expect(place(tester, week, rail).left, before.left);
    await CalendarPageHarness.dispose(tester);
  });
}
