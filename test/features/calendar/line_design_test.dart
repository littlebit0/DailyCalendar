import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:daily/features/calendar/widgets/calendar_top_screen.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

const _season = ValueKey('calendar-top-screen-season');
const _todayCard = ValueKey('calendar-top-screen-today');

void main() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final events = [
    pageEvent('회의', today.add(const Duration(hours: 9))),
    pageEvent(
      '여행',
      DateTime(today.year, today.month, 10),
      length: const Duration(days: 4),
      allDay: true,
    ),
  ];

  Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    CalendarTopScreen screen = CalendarTopScreen.season,
    DailyDesign design = DailyDesign.line,
    Size size = const Size(402, 874),
    CalendarViewMode view = CalendarViewMode.month,
    double textScale = 1,
    bool dark = false,
  }) => CalendarPageHarness.pump(
    tester,
    events: events,
    size: size,
    view: view,
    textScale: textScale,
    dark: dark,
    safeArea: const EdgeInsets.only(top: 59, bottom: 34),
    configure: (settings) =>
        settings.copyWith(design: design, calendarTopScreen: screen),
  );

  testWidgets('the classic design keeps its header and bar', (tester) async {
    await pump(tester, design: DailyDesign.classic);

    expect(find.byType(CalendarLineBar), findsNothing);
    expect(find.byType(CalendarTopScreenHeader), findsNothing);
    expect(find.byKey(const ValueKey('bottom-mode-thumb')), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the top screen shows what the settings choose', (tester) async {
    await pump(tester);
    expect(find.byKey(_season), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(_season)), Offset.zero);

    await tester.tap(find.bySemanticsLabel('주간'));
    await tester.pumpAndSettle();
    expect(find.byKey(_season), findsNothing);
    await CalendarPageHarness.dispose(tester);

    await pump(tester, screen: CalendarTopScreen.today);
    expect(find.byKey(_todayCard), findsOneWidget);
    expect(find.text('${today.day}'), findsWidgets);
    await CalendarPageHarness.dispose(tester);

    await pump(tester, screen: CalendarTopScreen.off);
    expect(find.byType(CalendarTopScreenHeader), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a long month name fits a narrow phone with large text', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: DailyTheme.light(DailyDesign.line),
        home: Align(
          alignment: Alignment.topCenter,
          child: CalendarTopScreenHeader(
            screen: CalendarTopScreen.season,
            month: DateTime(2026, 9),
            toolbar: const SizedBox(height: 48),
            title: 'September',
          ),
        ),
      ),
    );
    expect(
      tester.getRect(find.text('September')).right,
      lessThanOrEqualTo(360 - 18),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short window has no top screen', (tester) async {
    await pump(tester, size: const Size(874, 402));

    expect(tester.takeException(), isNull);
    expect(find.byType(CalendarTopScreenHeader), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  for (final dark in [false, true]) {
    for (final screen in CalendarTopScreen.values) {
      testWidgets('large text fits a small phone, ${screen.name}, dark $dark', (
        tester,
      ) async {
        await pump(
          tester,
          screen: screen,
          size: const Size(320, 700),
          textScale: 2,
          dark: dark,
        );

        expect(tester.takeException(), isNull);
        await CalendarPageHarness.dispose(tester);
      });
    }
  }

  testWidgets('the bar opens every page and adds an event', (tester) async {
    final harness = await pump(tester);

    await tester.tap(find.byKey(const ValueKey('calendar-add-event')));
    await tester.pumpAndSettle();
    expect(find.byType(EventEditorDialog), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('일간'));
    await tester.pumpAndSettle();
    expect(
      harness.container.read(calendarViewModeProvider),
      CalendarViewMode.day,
    );

    // Sliding a finger along the bar still selects what it ends on.
    final month = tester.getCenter(find.bySemanticsLabel('월간'));
    final gesture = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel('일간')),
    );
    await gesture.moveTo(month + const Offset(20, 0));
    await gesture.moveTo(month);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      harness.container.read(calendarViewModeProvider),
      CalendarViewMode.month,
    );

    await tester.tap(find.bySemanticsLabel('빠른 보기'));
    await tester.pumpAndSettle();
    expect(find.byKey(_season), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  test('the today card counts events and finds the next open one', () {
    final done = pageEvent(
      '끝난 일',
      today.add(const Duration(hours: 8)),
    ).copyWith(completed: true);
    final allDay = pageEvent(
      '종일',
      today,
      length: const Duration(days: 1),
      allDay: true,
    );
    final later = pageEvent('저녁', today.add(const Duration(hours: 19)));
    final noon = today.add(const Duration(hours: 12));

    final summary = todayCardSummary([later, allDay, done], noon);
    expect((summary.next?.title, summary.done, summary.total), ('저녁', 1, 3));
    expect(
      todayCardSummary([
        later,
        allDay,
      ], today.add(const Duration(hours: 21))).next?.title,
      '종일',
    );
    expect(todayCardSummary([done], noon).next, isNull);
  });
}
