import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/theme/daily_design.dart';
import 'package:daily/features/calendar/presentation/design_quick_view.dart';
import 'package:daily/features/calendar/widgets/calendar_week_strip.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/events/presentation/design_event_row.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../support/calendar_page_harness.dart';
import '../../support/page_button.dart';

void main() {
  final day = DateTime(2026, 6, 17);
  DateTime at(int date, [int hour = 0]) => DateTime(2026, 6, date, hour);
  final exam = pageEvent(
    '기말고사',
    at(15),
    length: const Duration(days: 5),
    allDay: true,
  );
  final trip = pageEvent(
    '여행',
    DateTime(2026, 5, 30),
    length: const Duration(days: 4),
    allDay: true,
  );
  final events = [
    exam,
    trip,
    pageEvent('회의', at(17, 9)),
    pageEvent('운동', at(17, 11)),
    pageEvent('저녁', at(18, 18)),
  ];

  Future<CalendarPageHarness> pump(
    WidgetTester tester,
    CalendarViewMode view, {
    WeekDayLayoutMode layout = WeekDayLayoutMode.list,
    double textScale = 1,
    Size size = const Size(402, 874),
    List<CalendarEvent>? items,
    DateTime Function()? now,
  }) => CalendarPageHarness.pump(
    tester,
    events: items ?? events,
    size: size,
    view: view,
    date: day,
    textScale: textScale,
    // The dates of this year leave the year out.
    now: now ?? () => at(17, 8),
    safeArea: const EdgeInsets.only(top: 59, bottom: 34),
    configure: (settings) => settings.copyWith(
      design: DailyDesign.line,
      calendarTopScreen: CalendarTopScreen.off,
      weekDayLayoutMode: layout,
    ),
  );

  test('a lasting event covers whole days, a late meeting does not', () {
    expect(eventDayCount(exam), 5);
    expect(isLastingEvent(exam), isTrue);
    expect(
      isLastingEvent(
        pageEvent('종일', at(17), allDay: true).copyWith(endAt: at(18)),
      ),
      isFalse,
    );
    expect(
      isLastingEvent(
        pageEvent('회식', at(17, 22), length: const Duration(hours: 4)),
      ),
      isFalse,
    );
  });

  test('a drop counts the rows the list leaves out', () {
    final [_, _, meeting, sport, dinner] = events;
    final all = [exam, meeting, trip, sport, dinner];
    final shown = [meeting, sport, dinner];

    expect(dropIndexAmongAll(all, shown, dinner, 0), 1);
    expect(dropIndexAmongAll(all, shown, dinner, 1), 3);
    expect(dropIndexAmongAll(all, shown, meeting, 2), 4);
    expect(dropIndexAmongAll([exam], const [], dinner, 0), 1);
  });

  test('the quick view lists each event once in its month', () {
    final days = quickViewDays(events, day, AppSettings());

    expect(days.keys, [at(1), at(15), at(17), at(18)]);
    expect(days[at(1)]!.single.title, '여행');
    expect(days[at(17)]!.map((event) => event.title), ['회의', '운동']);
  });

  testWidgets('the week list shows days, pills and completes with one tap', (
    tester,
  ) async {
    final page = await pump(tester, CalendarViewMode.week);

    expect(find.byType(CalendarWeekStrip), findsOneWidget);
    expect(find.byType(DesignLastingPill), findsOneWidget);
    expect(find.text('회의'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('완료, 회의'));
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();

    final saved = await page.events.allEventsForSync();
    expect(
      [
        for (final event in saved)
          if (event.completed) event.title,
      ],
      ['회의'],
    );
    expect(find.bySemanticsLabel('미완료로 되돌리기, 회의'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the strip changes the day of the day view', (tester) async {
    await pump(tester, CalendarViewMode.day);
    expect(find.text('회의'), findsOneWidget);
    expect(find.byType(DesignLastingProgress), findsOneWidget);
    expect(find.textContaining('5일 중 3일째'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('week-strip-2026-6-18')));
    await tester.pumpAndSettle();
    expect(find.text('저녁'), findsOneWidget);
    expect(find.text('회의'), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the row menu reorders the day', (tester) async {
    final page = await pump(tester, CalendarViewMode.day);

    await tester.tap(find.byTooltip('더 보기').first);
    await tester.pumpAndSettle();
    expect(find.text('수정'), findsOneWidget);
    expect(find.text('템플릿으로 저장'), findsOneWidget);
    expect(find.text('삭제'), findsOneWidget);
    await tester.tap(find.text('순서 바꾸기'));
    await tester.pumpAndSettle();

    // The sheet keeps the rows it opened with, so it completes nothing.
    expect(
      find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(DesignCompletionCircle),
      ),
      findsNothing,
    );
    final handle = find.byIcon(Icons.drag_indicator).first;
    final drag = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 200));
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 9));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await drag.up();
    await tester.pumpAndSettle();
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();

    final order = page.order(day)!;
    final ids = {for (final event in events) event.title: event.id};
    expect(
      order.indexWhere((key) => key.contains(ids['운동']!)),
      lessThan(order.indexWhere((key) => key.contains(ids['회의']!))),
    );
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the reorder sheet goes back when the order is not saved', (
    tester,
  ) async {
    await pump(tester, CalendarViewMode.day);
    await tester.tap(find.byTooltip('더 보기').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('순서 바꾸기'));
    await tester.pumpAndSettle();
    List<String> shown() => [
      for (final row in tester.widgetList<DesignEventRow>(
        find.descendant(
          of: find.byType(ReorderableListView),
          matching: find.byType(DesignEventRow),
        ),
      ))
        row.event.title,
    ];
    final before = shown();
    final store = SharedPreferencesStorePlatform.instance;
    SharedPreferencesStorePlatform.instance = _FailingStore();
    addTearDown(() => SharedPreferencesStorePlatform.instance = store);

    final drag = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.drag_indicator).first),
    );
    await tester.pump(const Duration(milliseconds: 200));
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 9));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await drag.up();
    await tester.pumpAndSettle();
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();

    expect(find.text('순서를 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
    expect(shown(), before);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the day view names the month', (tester) async {
    await pump(tester, CalendarViewMode.day);
    expect(find.textContaining('6월 17일'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a day of another year names the year', (tester) async {
    await pump(
      tester,
      CalendarViewMode.day,
      now: () => DateTime(2027, 6, 17, 9),
    );
    expect(find.textContaining('2026'), findsWidgets);
    await tester.tap(find.text('회의'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2026년 6월 17일'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the detail sheet completes from its button', (tester) async {
    final page = await pump(tester, CalendarViewMode.day);
    await tester.tap(find.text('회의'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '완료'));
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();
    final saved = await page.events.allEventsForSync();
    expect(saved.where((event) => event.completed).single.title, '회의');
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a lasting event of the day can be dragged to another date', (
    tester,
  ) async {
    final page = await pump(tester, CalendarViewMode.month);
    await tester.tapAt(
      tester
              .getRect(find.byKey(const ValueKey('day-cell-2026-6-17')))
              .topCenter +
          const Offset(0, 4),
    );
    await tester.pumpAndSettle();
    final source = find.byType(DesignLastingProgress);
    expect(source, findsOneWidget);

    final from = tester.getCenter(source);
    final drag = await liftEvent(tester, from);
    final target = tester.getCenter(
      find.byKey(const ValueKey('day-cell-2026-6-3')),
    );
    for (var i = 1; i <= 8; i++) {
      await drag.moveTo(Offset.lerp(from, target, i / 8)!);
      await tester.pump(const Duration(milliseconds: 60));
    }
    await drag.up();
    await tester.pump();
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();

    final saved = await page.events.allEventsForSync();
    final moved = saved.singleWhere((event) => event.title == '기말고사');
    expect(moved.startAt, at(1));
    expect(moved.endAt.difference(moved.startAt), const Duration(days: 5));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a lasting event of the week list can be dragged to a date', (
    tester,
  ) async {
    final page = await pump(tester, CalendarViewMode.week);

    final from = tester.getCenter(find.byType(DesignLastingPill));
    final target = tester.getCenter(find.text('저녁'));
    final drag = await liftEvent(tester, from);
    for (var i = 1; i <= 8; i++) {
      await drag.moveTo(Offset.lerp(from, target, i / 8)!);
      await tester.pump(const Duration(milliseconds: 60));
    }
    await drag.up();
    await tester.pump();
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();

    final saved = await page.events.allEventsForSync();
    final moved = saved.singleWhere((event) => event.title == '기말고사');
    expect(moved.startAt, at(18));
    expect(moved.endAt.difference(moved.startAt), const Duration(days: 5));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the week list opens a changed class with its mode controls', (
    tester,
  ) async {
    final page = await pump(tester, CalendarViewMode.week);
    final store = page.container.read(timetableStoreProvider);
    await store.setTermPeriod(
      store.activeYear,
      store.activeSemester,
      TimetablePeriod(start: DateTime(2026, 3, 2), end: DateTime(2026, 7, 31)),
    );
    await store.save(
      TimetableClass(
        id: 'class',
        title: '자료구조',
        academicYear: store.activeYear,
        semester: store.activeSemester,
        meetings: const [
          ClassMeeting(
            id: 'm',
            weekday: DateTime.wednesday,
            startMinute: 540,
            endMinute: 600,
          ),
        ],
      ),
    );
    await store.setOverride('class', 'm', day, LectureMode.video);
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('자료구조').first);
    await tester.pumpAndSettle();
    expect(find.text('이번 수업 방식'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a repeat of several units names its interval', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (value) {
          context = value;
          return const SizedBox.shrink();
        },
      ),
    );
    expect(eventFrequencyLabel(context, RecurrenceFrequency.weekly), '매주');
    expect(eventFrequencyLabel(context, RecurrenceFrequency.weekly, 2), '2주마다');
  });

  testWidgets('a small text size fits the strip', (tester) async {
    await pump(tester, CalendarViewMode.day, textScale: 0.8);
    expect(tester.takeException(), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  // [date, first row in view, row above the first screen]
  for (final (date, shown, hidden) in [
    (28, '일정 30', '일정 1'),
    (10, '일정 10', '일정 9'),
    (1, '일정 1', null),
  ]) {
    testWidgets('the quick view opens at June $date', (tester) async {
      await pump(
        tester,
        CalendarViewMode.day,
        now: () => at(date, 12),
        items: [for (var i = 1; i <= 30; i++) pageEvent('일정 $i', at(i, 9))],
      );
      await openView(tester, '빠른 보기');
      await tester.pumpAndSettle();

      expect(find.text(shown).hitTestable(), findsOneWidget);
      if (hidden != null) {
        expect(find.text(hidden).hitTestable(), findsNothing);
      }
      await CalendarPageHarness.dispose(tester);
    });
  }

  for (final view in CalendarViewMode.values) {
    for (final layout in WeekDayLayoutMode.values) {
      testWidgets('large text fits, ${view.name} ${layout.name}', (
        tester,
      ) async {
        await pump(
          tester,
          view,
          layout: layout,
          textScale: 2,
          size: const Size(320, 640),
        );
        expect(tester.takeException(), isNull);

        await openView(tester, '빠른 보기');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await CalendarPageHarness.dispose(tester);
      });
    }
  }

  testWidgets('the month picker moves to another year', (tester) async {
    final page = await pump(tester, CalendarViewMode.month);
    await tester.tap(find.textContaining('6월').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('다음 해'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('month-picker-2027-3')));
    await tester.pumpAndSettle();

    expect(page.container.read(visibleMonthProvider), DateTime(2027, 3));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the month picker is readable over the seasonal picture', (
    tester,
  ) async {
    await CalendarPageHarness.pump(
      tester,
      events: events,
      size: const Size(402, 874),
      date: day,
      configure: (settings) => settings.copyWith(
        design: DailyDesign.line,
        calendarTopScreen: CalendarTopScreen.season,
      ),
    );
    await tester.tap(find.textContaining('2026').first);
    await tester.pumpAndSettle();
    final month = tester.widget<TextButton>(
      find.byKey(const ValueKey('month-picker-2026-3')),
    );
    expect(
      month.style!.foregroundColor!.resolve({}),
      DailyDesignTokens.forDesign(DailyDesign.line, Brightness.light).ink,
    );
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('search lists results by day and opens one', (tester) async {
    final page = await pump(tester, CalendarViewMode.month);
    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '저녁');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('일정 1개'), findsOneWidget);

    // A result list does not follow the stored events by itself.
    await tester.tap(find.bySemanticsLabel('완료, 저녁'));
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('미완료로 되돌리기, 저녁'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '없는 일정');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '검색어 지우기'));
    await tester.pumpAndSettle();
    expect(find.text('검색 결과가 없어요.'), findsNothing);

    await tester.enterText(find.byType(TextField), '저녁');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(InkWell, '저녁').first);
    await tester.pumpAndSettle();
    expect(page.container.read(selectedDateProvider), at(18));
    expect(find.byKey(const ValueKey('design-search-page')), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('display options save each switch', (tester) async {
    final page = await pump(tester, CalendarViewMode.month);
    await tester.tap(find.byTooltip('검색/필터'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('D-day 일정만 보기'));
    await tester.tap(find.text('기본'));
    await tester.pumpAndSettle();

    final saved = page.settings.load();
    expect(saved.calendarDdayOnly, isTrue);
    expect(saved.hiddenCategoryIds, contains('basic'));
    await tester.tap(find.widgetWithText(TextButton, '완료'));
    await tester.pumpAndSettle();
    expect(find.text('표시 옵션'), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('large text fits search, options and the picker', (tester) async {
    await pump(
      tester,
      CalendarViewMode.month,
      textScale: 2,
      size: const Size(320, 640),
    );
    for (final open in [
      find.textContaining('6월').first,
      find.byTooltip('검색/필터'),
    ]) {
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.byType(Scaffold).first)).pop();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '없음');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the full-screen editor adds an event', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('daily/alarm_kit'),
      (_) async => 'unsupported',
    );
    final page = await pump(tester, CalendarViewMode.day, items: const []);
    expect(find.text('이 날짜에 할 일을 적어 두세요.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '일정 추가'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    // The clock stays readable over the light editor.
    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find
          .ancestor(
            of: find.byType(TextField).first,
            matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
          )
          .first,
    );
    expect(region.value, SystemUiOverlayStyle.dark);

    await tester.enterText(find.byType(TextField).first, '산책');
    await tester.tap(find.widgetWithText(TextButton, '저장'));
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();
    final saved = await page.events.allEventsForSync();
    expect(saved.single.title, '산책');
    await CalendarPageHarness.dispose(tester);
  });
}

class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}
