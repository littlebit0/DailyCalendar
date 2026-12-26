import 'dart:async';

import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

/// #1551: event A's save ends while event B is already being dragged.
void main() {
  // A Wednesday, so the neighbouring days are in the same week and month.
  final day = DateTime(2026, 9, 16);
  DateTime at(int date, [int hour = 0]) => DateTime(2026, 9, date, hour);
  Finder title(String id) => find.textContaining(id, findRichText: true);

  Future<void> settleSave(WidgetTester tester, Completer<void> save) async {
    save.complete();
    await CalendarPageHarness.finishSaves(tester);
  }

  for (final (name, size, platform) in [
    ('Android phone', const Size(393, 852), TargetPlatform.android),
    ('Windows', const Size(1440, 900), TargetPlatform.windows),
  ]) {
    Finder cell(int date) => find.byKey(ValueKey('day-cell-2026-9-$date'));

    testWidgets('month drag on $name', (tester) async {
      final page = await CalendarPageHarness.pump(
        tester,
        size: size,
        platform: platform,
        date: day,
        events: [pageEvent('AAA', at(15, 9)), pageEvent('BBB', at(17, 9))],
      );
      final save = page.events.held['AAA'] = Completer<void>();
      final first = await liftEvent(
        tester,
        tester.getCenter(title('AAA').first),
      );
      await first.moveTo(tester.getCenter(cell(22)));
      await tester.pump();
      await first.up();
      await tester.pump();

      final second = await liftEvent(
        tester,
        tester.getCenter(title('BBB').first),
      );
      await second.moveTo(tester.getCenter(cell(24)));
      await tester.pump();
      await settleSave(tester, save);
      expect(activeCalendarEventDrag.value?.event.id, 'BBB');
      await second.moveBy(const Offset(2, 2));
      await tester.pump();
      await second.up();
      await CalendarPageHarness.finishSaves(tester);
      await tester.pumpAndSettle();
      expect(page.events['AAA'].startAt, at(22, 9));
      expect(page.events['BBB'].startAt, at(24, 9));

      await page.events.delete('BBB');
      await tester.pumpAndSettle();
      expect(title('BBB'), findsNothing);
      await CalendarPageHarness.dispose(tester);
    });

    testWidgets('month drag canceled on $name leaves no preview', (
      tester,
    ) async {
      final page = await CalendarPageHarness.pump(
        tester,
        size: size,
        platform: platform,
        date: day,
        events: [pageEvent('AAA', at(15, 9)), pageEvent('BBB', at(17, 9))],
      );
      final save = page.events.held['AAA'] = Completer<void>();
      final first = await liftEvent(
        tester,
        tester.getCenter(title('AAA').first),
      );
      await first.moveTo(tester.getCenter(cell(22)));
      await tester.pump();
      await first.up();
      await tester.pump();
      final second = await liftEvent(
        tester,
        tester.getCenter(title('BBB').first),
      );
      await second.moveTo(tester.getCenter(cell(24)));
      await tester.pump();
      save.completeError(StateError('disk full'));
      await CalendarPageHarness.finishSaves(tester);
      await second.cancel();
      await tester.pumpAndSettle();
      expect(page.events['AAA'].startAt, at(15, 9));
      expect(page.events['BBB'].startAt, at(17, 9));

      await page.events.delete('BBB');
      await tester.pumpAndSettle();
      expect(title('BBB'), findsNothing);
      await CalendarPageHarness.dispose(tester);
    });
  }

  for (final (name, view, size, platform) in [
    ('day', CalendarViewMode.day, const Size(393, 852), TargetPlatform.android),
    ('week', CalendarViewMode.week, const Size(393, 852), TargetPlatform.iOS),
    (
      'desktop week',
      CalendarViewMode.week,
      const Size(1440, 900),
      TargetPlatform.macOS,
    ),
  ]) {
    testWidgets('$name schedule drag', (tester) async {
      final page = await CalendarPageHarness.pump(
        tester,
        size: size,
        platform: platform,
        view: view,
        date: day,
        configure: (settings) =>
            settings.copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule),
        events: [pageEvent('AAA', at(16, 9)), pageEvent('BBB', at(16, 11))],
      );
      final block = find.byWidgetPredicate(
        (widget) => widget is CalendarEventDraggable && widget.enabled,
      );
      Finder source(String id) =>
          find.ancestor(of: title(id), matching: block).first;
      final save = page.events.held['AAA'] = Completer<void>();
      final first = await liftEvent(tester, tester.getCenter(source('AAA')));
      await first.moveBy(const Offset(0, 100));
      await tester.pump();
      await first.up();
      await tester.pump();

      final second = await liftEvent(tester, tester.getCenter(source('BBB')));
      await second.moveBy(const Offset(0, 60));
      await tester.pump();
      await settleSave(tester, save);
      await second.moveBy(const Offset(0, 60));
      await tester.pump();
      await second.up();
      await CalendarPageHarness.finishSaves(tester);
      await tester.pumpAndSettle();
      expect(page.events['AAA'].startAt.isAfter(at(16, 9)), isTrue);
      expect(page.events['BBB'].startAt.isAfter(at(16, 11)), isTrue);
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('week schedule all-day row saves both drags', (tester) async {
    final page = await CalendarPageHarness.pump(
      tester,
      size: const Size(1440, 900),
      platform: TargetPlatform.macOS,
      view: CalendarViewMode.week,
      date: day,
      configure: (settings) =>
          settings.copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule),
      events: [
        pageEvent('AAA', at(14), length: const Duration(days: 1), allDay: true),
        pageEvent('BBB', at(16), length: const Duration(days: 1), allDay: true),
      ],
    );
    final strip = find.byKey(const ValueKey('schedule-all-day-area'));
    Offset center(String id) =>
        tester.getCenter(find.descendant(of: strip, matching: title(id)).first);
    final dayWidth = (center('BBB').dx - center('AAA').dx) / 2;
    final save = page.events.held['AAA'] = Completer<void>();
    final first = await liftEvent(tester, center('AAA'));
    await first.moveBy(Offset(dayWidth, 0));
    await tester.pump();
    await first.up();
    await tester.pump();
    final second = await liftEvent(tester, center('BBB'));
    await second.moveBy(Offset(dayWidth, 0));
    await tester.pump();
    await settleSave(tester, save);
    await second.moveBy(const Offset(1, 0));
    await tester.pump();
    await second.up();
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();
    expect(page.events['AAA'].startAt, at(15));
    expect(page.events['BBB'].startAt, at(17));
    await CalendarPageHarness.dispose(tester);
  });
}
