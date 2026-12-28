import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/presentation/design_agenda_view.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

const _handle = ValueKey('agenda-fold-handle');

void main() {
  final events = [
    pageEvent('회의', DateTime(2026, 6, 17, 9)),
    pageEvent('점심', DateTime(2026, 6, 17, 12)),
    pageEvent('운동', DateTime(2026, 6, 17, 18)),
    pageEvent('독서', DateTime(2026, 6, 17, 20)).copyWith(completed: true),
    for (var day = 18; day <= 30; day++)
      pageEvent('할 일 $day', DateTime(2026, 6, day, 9)),
    pageEvent('치과', DateTime(2026, 7, 6, 9)),
    pageEvent(
      '여행',
      DateTime(2026, 6, 16),
      length: const Duration(days: 4),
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
    DateTime? date,
    double textScale = 1,
    bool dark = false,
  }) => CalendarPageHarness.pump(
    tester,
    events: stored ?? events,
    size: size,
    view: view,
    platform: platform,
    textScale: textScale,
    dark: dark,
    date: date ?? DateTime(2026, 6, 17),
    now: () => DateTime(2026, 6, 17, 8),
    safeArea: platform == TargetPlatform.iOS
        ? const EdgeInsets.only(top: 59, bottom: 34)
        : EdgeInsets.zero,
    configure: (settings) => settings.copyWith(
      design: DailyDesign.scroll,
      calendarTopScreen: top,
      weekDayLayoutMode: layout,
    ),
  );

  Finder dot(int month, int day) =>
      find.byKey(ValueKey('week-strip-2026-$month-$day'));
  Finder listed(int month, int day) =>
      find.byKey(ValueKey('agenda-day-2026-$month-$day'));
  Finder list() => find.descendant(
    of: find.byType(DesignAgendaView),
    matching: find.byType(CustomScrollView),
  );
  double listTop(WidgetTester tester) => tester.getTopLeft(list()).dy;

  testWidgets('the list starts at the selected day and goes on', (
    tester,
  ) async {
    await pump(tester);
    expect(tester.getTopLeft(listed(6, 17)).dy, listTop(tester));
    expect(listed(6, 18), findsOneWidget);

    // Today keeps the rest behind one line.
    expect(find.text('운동'), findsOneWidget);
    expect(find.text('독서'), findsNothing);
    await tester.tap(find.text('완료한 일정 1개 보기'));
    await tester.pumpAndSettle();
    expect(find.text('독서'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a date of the small calendar moves the list to it', (
    tester,
  ) async {
    final harness = await pump(tester);
    await tester.tap(dot(6, 24));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(listed(6, 24)).dy, listTop(tester));
    expect(harness.container.read(selectedDateProvider), DateTime(2026, 6, 24));

    // A day without events is named as well.
    await tester.tap(dot(6, 3));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(listed(6, 3)).dy, listTop(tester));
    expect(find.text('일정 없음'), findsWidgets);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the first day again takes a scrolled list back', (tester) async {
    await pump(tester);
    await tester.drag(list(), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(listed(6, 17), findsNothing);
    await tester.tap(find.byKey(_handle));
    await tester.pumpAndSettle();
    await tester.tap(dot(6, 17));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(listed(6, 17)).dy, listTop(tester));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('months that cannot be read offer a retry above the list', (
    tester,
  ) async {
    final harness = await pump(tester);
    harness.events.failsAfter = DateTime(2026, 10);
    for (var i = 0; i < 6; i++) {
      await tester.drag(list(), const Offset(0, -500));
      await tester.pumpAndSettle();
    }
    expect(find.text('다시 시도'), findsOneWidget);
    expect(listed(7, 6), findsOneWidget);
    expect(listed(10, 1), findsNothing);

    harness.events.failsAfter = null;
    await tester.tap(find.text('다시 시도'));
    await tester.pumpAndSettle();
    expect(find.text('다시 시도'), findsNothing);
    expect(listed(10, 1), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('pulling the list up folds the month, then scrolls', (
    tester,
  ) async {
    await pump(tester);
    final open = listTop(tester);
    // Four of the five weeks fold away before the list moves.
    await tester.drag(list(), const Offset(0, -190));
    await tester.pumpAndSettle();
    expect(listTop(tester), open - 4 * 44);
    expect(tester.getTopLeft(listed(6, 17)).dy, listTop(tester));
    expect(dot(6, 17), findsOneWidget);
    expect(dot(6, 3), findsNothing);

    await tester.tap(find.byKey(_handle));
    await tester.pumpAndSettle();
    expect(listTop(tester), open);
    expect(dot(6, 3), findsOneWidget);

    // A short pull goes back.
    await tester.drag(list(), const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(listTop(tester), open);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the calendar and the month follow the list', (tester) async {
    final harness = await pump(tester);
    await tester.drag(list(), const Offset(0, -700));
    await tester.pumpAndSettle();
    final first = harness.container.read(selectedDateProvider);
    expect(first.isAfter(DateTime(2026, 6, 18)), isTrue);
    expect(tester.getTopLeft(listed(6, first.day)).dy, lessThan(300));

    for (var i = 0; i < 6; i++) {
      await tester.drag(list(), const Offset(0, -500));
      await tester.pumpAndSettle();
    }
    expect(
      harness.container.read(visibleMonthProvider).isAfter(DateTime(2026, 6)),
      isTrue,
    );
    // Months without events are still there to scroll through.
    expect(find.textContaining('일정 없음'), findsWidgets);

    // Back above the day the list started at.
    await tester.tap(find.text('오늘'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await tester.drag(list(), const Offset(0, 500));
      await tester.pumpAndSettle();
    }
    expect(
      harness.container
          .read(selectedDateProvider)
          .isBefore(DateTime(2026, 6, 16)),
      isTrue,
    );
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a wheel folds the month too', (tester) async {
    await pump(
      tester,
      platform: TargetPlatform.macOS,
      size: const Size(480, 800),
    );
    final open = listTop(tester);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    mouse.hover(tester.getCenter(list()));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 40)));
    await tester.pumpAndSettle();
    expect(listTop(tester), lessThan(open - 100));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('events move to another day and to the small calendar', (
    tester,
  ) async {
    final harness = await pump(tester);
    Future<void> drag(String title, Finder target) async {
      final gesture = await liftEvent(
        tester,
        tester.getCenter(find.text(title)),
      );
      await gesture.moveTo(tester.getCenter(target));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveBy(const Offset(1, 0));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.up();
      await CalendarPageHarness.finishSaves(tester);
      await tester.pumpAndSettle();
    }

    await drag('회의', dot(6, 10));
    expect(harness.events['회의'].startAt, DateTime(2026, 6, 10, 9));
    await drag('점심', listed(6, 18));
    expect(harness.events['점심'].startAt, DateTime(2026, 6, 18, 12));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the date of a day opens its sheet in place', (tester) async {
    await pump(tester);
    final before = tester.getTopLeft(listed(6, 18)).dy;
    await tester.tapAt(tester.getTopLeft(listed(6, 18)) + const Offset(30, 24));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('event-details-date-label')),
      findsOneWidget,
    );
    expect(tester.getTopLeft(listed(6, 18)).dy, before);
    await CalendarPageHarness.dispose(tester);
  });

  for (final top in [CalendarTopScreen.season, CalendarTopScreen.today]) {
    testWidgets('the ${top.name} screen folds with the month', (tester) async {
      await pump(tester, top: top);
      final screen = find.byKey(ValueKey('calendar-top-screen-${top.name}'));
      final open = tester.getSize(screen).height;
      await tester.tap(find.byKey(_handle));
      await tester.pumpAndSettle();
      expect(tester.getSize(screen).height, lessThan(open - 50));
      expect(tester.takeException(), isNull);

      // Another view and back.
      await tester.tap(find.bySemanticsLabel('주간'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('월간'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('no events at all still make a list', (tester) async {
    await pump(tester, stored: const []);
    expect(find.text('일정 없음'), findsOneWidget);
    await tester.drag(list(), const Offset(0, -1000));
    await tester.pumpAndSettle();
    expect(find.textContaining('2026년 7월'), findsWidgets);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the quick view counts from today', (tester) async {
    await pump(tester);
    await tester.tap(find.bySemanticsLabel('빠른 보기'));
    await tester.pumpAndSettle();
    expect(find.text('다가오는 일정 18개'), findsOneWidget);
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(y('내일'), greaterThan(y('운동')));
    expect(y('이번 주'), greaterThan(y('할 일 18')));
    await tester.dragUntilVisible(
      find.text('이후 일정'),
      find.byType(CustomScrollView).last,
      const Offset(0, -200),
    );
    // A date before the title leaves the time below it.
    expect(
      find.textContaining(RegExp('09:00 – 10:00|9:00.* – .*10:00')),
      findsWidgets,
    );
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the quick view tells when an overnight event started', (
    tester,
  ) async {
    await pump(
      tester,
      stored: [
        pageEvent(
          '야간 근무',
          DateTime(2026, 6, 16, 23),
          length: const Duration(hours: 10),
        ),
      ],
    );
    await tester.tap(find.bySemanticsLabel('빠른 보기'));
    await tester.pumpAndSettle();
    expect(find.text('종일'), findsNothing);
    expect(find.textContaining('6. 16.'), findsOneWidget);
    expect(find.textContaining(RegExp('11:00|23:00')), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('wide windows have the calendar beside the list', (tester) async {
    for (final (size, platform) in [
      (const Size(1032, 1376), TargetPlatform.iOS),
      (const Size(900, 800), TargetPlatform.macOS),
      (const Size(1280, 800), TargetPlatform.macOS),
      (const Size(874, 402), TargetPlatform.iOS),
    ]) {
      await pump(tester, size: size, platform: platform);
      expect(find.byKey(_handle), findsNothing, reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
      if (size.width != 1280) {
        expect(
          tester.getTopLeft(list()).dx,
          greaterThan(tester.getTopRight(dot(6, 20)).dx),
        );
      }
      await CalendarPageHarness.dispose(tester);
    }
  });

  for (final dark in [false, true]) {
    for (final view in CalendarViewMode.values) {
      testWidgets('large text fits a small phone, ${view.name}, dark $dark', (
        tester,
      ) async {
        await pump(
          tester,
          view: view,
          size: const Size(320, 640),
          textScale: 2,
          dark: dark,
          top: CalendarTopScreen.season,
        );
        expect(tester.takeException(), isNull);
        await CalendarPageHarness.dispose(tester);
      });
    }
  }
}
