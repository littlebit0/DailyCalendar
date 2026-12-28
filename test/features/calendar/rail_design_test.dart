import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/features/calendar/widgets/schedule_timeline_view.dart';
import 'package:daily/features/calendar/widgets/semester_rail.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/presentation/design_event_row.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';
import '../../support/page_button.dart';

const _school = EventCategory(
  id: 'academic_smu',
  label: '상명대학교',
  colorValue: 0xffe08a00,
);

CalendarEvent _academic(String title, DateTime start, int days) => pageEvent(
  title,
  start,
  length: Duration(days: days),
  allDay: true,
).copyWith(category: _school);

void main() {
  final now = DateTime(2026, 6, 17, 8);
  final events = [
    _academic('2026-1학기 강의평가', DateTime(2026, 6, 1), 24),
    _academic('기말고사', DateTime(2026, 6, 15), 5),
    _academic('성적 확인', DateTime(2026, 6, 17), 6),
    _academic('종강', DateTime(2026, 6, 17), 1),
    _academic('2026-2학기 개강', DateTime(2026, 9, 1), 1),
    pageEvent('회의', DateTime(2026, 6, 17, 9)),
    pageEvent('운동', DateTime(2026, 6, 17, 18)),
    pageEvent(
      '여행',
      DateTime(2026, 6, 16),
      length: const Duration(days: 6),
      allDay: true,
    ),
  ];

  Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    List<CalendarEvent>? stored,
    Size size = const Size(402, 874),
    CalendarViewMode view = CalendarViewMode.month,
    WeekDayLayoutMode layout = WeekDayLayoutMode.list,
    CalendarTopScreen top = CalendarTopScreen.off,
    TargetPlatform platform = TargetPlatform.iOS,
    double textScale = 1,
    bool dark = false,
    DailyDesign design = DailyDesign.rail,
    DateTime? date,
  }) => CalendarPageHarness.pump(
    tester,
    events: stored ?? events,
    size: size,
    view: view,
    platform: platform,
    textScale: textScale,
    dark: dark,
    date: date ?? DateTime(2026, 6, 17),
    now: () => now,
    safeArea: platform == TargetPlatform.iOS
        ? const EdgeInsets.only(top: 59, bottom: 34)
        : EdgeInsets.zero,
    configure: (settings) => settings.copyWith(
      design: design,
      calendarTopScreen: top,
      weekDayLayoutMode: layout,
    ),
  );

  Finder rail() => find.byKey(const ValueKey('semester-rail'));
  Finder band(String title) =>
      find.byKey(ValueKey('semester-band-${events.byTitle(title).id}'));
  Finder cell(int day) => find.byKey(ValueKey('day-cell-2026-6-$day'));

  test('two periods fit the rail and the rest stays in the calendar', () {
    final bands = semesterBands(events, DateTime(2026, 6), 30);
    expect(bands.map((band) => band.event.title), ['2026-1학기 강의평가', '기말고사']);
    final rest = withoutBands(events, bands);
    expect(rest.length, events.length - 2);
    expect(rest.map((event) => event.title), contains('성적 확인'));
  });

  test('a drop counts the periods on the rail', () {
    final all = [for (final event in events) event];
    final shown = withoutBands(
      all,
      semesterBands(all, DateTime(2026, 6, 17), 1),
    );
    final settings = AppSettings();
    int? saved;
    dropBesideRail(
      (_, _, index) async => saved = index,
      all: all,
      shown: shown,
      priority: settings.calendarEventSortPriority,
      categoryOrder: const [],
      manualEventOrders: const {},
    )!(
      CalendarEventDragPayload(events.byTitle('운동')),
      DateTime(2026, 6, 17),
      0,
    );
    expect(saved, greaterThan(0));
  });

  testWidgets('a band reaches from its first to its last week', (tester) async {
    await pump(tester);
    expect(rail(), findsOneWidget);
    expect(
      tester.getTopLeft(band('기말고사')).dy,
      closeTo(tester.getTopLeft(cell(15)).dy, 20),
    );
    expect(
      tester.getTopLeft(band('기말고사')).dx,
      greaterThan(tester.getTopLeft(band('2026-1학기 강의평가')).dx),
    );
    expect(
      tester.getTopRight(band('기말고사')).dx,
      lessThanOrEqualTo(tester.getTopLeft(cell(14)).dx),
    );
    await CalendarPageHarness.dispose(tester);
  });

  test('full-height bands never cover each other', () {
    final bands = semesterBands(
      [
        _academic('기말고사', DateTime(2026, 6, 1), 4),
        _academic('성적 확인', DateTime(2026, 6, 8), 4),
        _academic('계절학기', DateTime(2026, 6, 15), 4),
      ],
      DateTime(2026, 6),
      30,
      fullHeight: true,
    );
    expect(bands.map((band) => band.lane), [0, 1]);
  });

  for (final view in [CalendarViewMode.week, CalendarViewMode.month]) {
    testWidgets('the ${view.name} view lists the shown periods of two months', (
      tester,
    ) async {
      await pump(
        tester,
        view: view,
        date: DateTime(2026, 6, 30),
        stored: [_academic('성적 정정', DateTime(2026, 7), 4)],
      );
      await tester.tap(rail());
      await tester.pumpAndSettle();
      expect(find.text('6월 – 7월 학사 기간'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('성적 정정'),
        ),
        // What comes next, and its own row.
        findsNWidgets(2),
      );
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('the quick view keeps the rail of a month without other events', (
    tester,
  ) async {
    await pump(tester, stored: [_academic('계절학기', DateTime(2026, 6, 15), 14)]);
    await openView(tester, '빠른 보기');
    await tester.pumpAndSettle();
    expect(rail(), findsOneWidget);
    expect(find.text('일정이 없어요.'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('another design has no rail', (tester) async {
    await pump(tester, design: DailyDesign.line);
    expect(rail(), findsNothing);
    expect(find.byKey(const ValueKey('semester-progress')), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a month without periods takes the whole width', (tester) async {
    await pump(tester, stored: [events.byTitle('회의')]);
    expect(rail(), findsNothing);
    expect(tester.getTopLeft(cell(14)).dx, lessThan(8));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the header names the period and what comes next', (
    tester,
  ) async {
    await pump(tester);
    final header = find.byKey(const ValueKey('semester-progress'));
    expect(
      find.descendant(of: header, matching: find.textContaining('일째')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.text('2학기 개강 D-76')),
      findsOneWidget,
    );
    await tester.tap(header);
    await tester.pumpAndSettle();
    final row = find.byKey(
      ValueKey('semester-period-${events.byTitle('성적 확인').id}'),
    );
    expect(row, findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('성적 확인'), findsWidgets);
    expect(tester.takeException(), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('an event dropped beside the rail lands on that date', (
    tester,
  ) async {
    final page = await pump(
      tester,
      stored: [...events, pageEvent('치과', DateTime(2026, 6, 10, 9))],
    );
    final from = tester.getCenter(find.text('치과'));
    final target = tester.getCenter(cell(3));
    final drag = await tester.startGesture(from, kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 700));
    for (var i = 1; i <= 8; i++) {
      await drag.moveTo(Offset.lerp(from, target, i / 8)!);
      await tester.pump(const Duration(milliseconds: 60));
    }
    await drag.up();
    await tester.pump();
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();
    final saved = await page.events.allEventsForSync();
    expect(saved.byTitle('치과').startAt, DateTime(2026, 6, 3, 9));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a day keeps school and personal events apart', (tester) async {
    await pump(tester, view: CalendarViewMode.day);
    final rows = tester
        .widgetList<DesignEventRow>(find.byType(DesignEventRow))
        .map((row) => row.event.title)
        .toList();
    expect(rows, ['종강', '회의', '운동']);
    expect(
      tester.getTopLeft(find.text('학교')).dy,
      lessThan(tester.getTopLeft(find.text('개인')).dy),
    );
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a school event moves among the school events', (tester) async {
    CalendarEvent lecture(String title, int hour) => pageEvent(
      title,
      DateTime(2026, 6, 17, hour),
    ).copyWith(category: _school);
    await pump(
      tester,
      view: CalendarViewMode.day,
      stored: [
        pageEvent('회의', DateTime(2026, 6, 17, 9)),
        lecture('특강', 10),
        pageEvent('운동', DateTime(2026, 6, 17, 11)),
        lecture('상담', 12),
      ],
    );
    double top(String title) => tester.getTopLeft(find.text(title)).dy;
    expect(top('특강'), lessThan(top('상담')));
    expect(top('상담'), lessThan(top('회의')));

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('특강')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(
      tester.getBottomLeft(find.text('상담')) + const Offset(20, 14),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await gesture.moveBy(const Offset(0, 1));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(top('상담'), lessThan(top('특강')));
    expect(top('특강'), lessThan(top('회의')));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the day schedule has a column for each', (tester) async {
    await pump(
      tester,
      view: CalendarViewMode.day,
      layout: WeekDayLayoutMode.schedule,
      stored: [
        ...events,
        pageEvent('특강', DateTime(2026, 6, 17, 9)).copyWith(category: _school),
      ],
    );
    final grid = find.byType(ScheduleTimelineView);
    Finder within(String text) =>
        find.descendant(of: grid, matching: find.textContaining(text)).first;
    final school = tester.getRect(within('학교'));
    final personal = tester.getRect(within('개인'));
    expect(school.top, personal.top);
    expect(tester.getTopLeft(within('특강')).dx, lessThan(personal.left));
    expect(
      tester.getTopLeft(within('회의')).dx,
      greaterThanOrEqualTo(personal.left),
    );
    await CalendarPageHarness.dispose(tester);
  });

  for (final (name, size, platform) in [
    ('phone', const Size(402, 874), TargetPlatform.iOS),
    ('small phone', const Size(360, 640), TargetPlatform.android),
    ('landscape phone', const Size(874, 402), TargetPlatform.iOS),
    ('tablet', const Size(834, 1112), TargetPlatform.iOS),
    ('desktop', const Size(1280, 800), TargetPlatform.macOS),
    ('narrow desktop', const Size(480, 800), TargetPlatform.macOS),
  ]) {
    for (final top in CalendarTopScreen.values) {
      testWidgets('large text fits on a $name, ${top.name}', (tester) async {
        for (final view in CalendarViewMode.values) {
          for (final layout in WeekDayLayoutMode.values) {
            await pump(
              tester,
              size: size,
              platform: platform,
              view: view,
              layout: layout,
              top: top,
              textScale: 1.6,
              dark: true,
            );
            expect(tester.takeException(), isNull, reason: '$view $layout');
            await CalendarPageHarness.dispose(tester);
          }
        }
      });
    }
  }
}

extension on List<CalendarEvent> {
  CalendarEvent byTitle(String title) =>
      singleWhere((event) => event.title == title);
}
