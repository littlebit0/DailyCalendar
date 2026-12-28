import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/ads/ads_allowed.dart';
import 'package:daily/features/ads/day_list_ad.dart';
import 'package:daily/features/calendar/presentation/design_quick_view.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:daily/features/calendar/widgets/calendar_week_strip.dart';
import 'package:daily/features/calendar/widgets/schedule_timeline_view.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

const _phone = Size(390, 844);
final _day = DateTime(2026, 12, 16);
DateTime _at(int hour, [int minute = 0, int day = 16]) =>
    DateTime(2026, 12, day, hour, minute);

void main() {
  var requests = 0;
  setUp(() => requests = 0);

  Future<LoadedAd?> load() async {
    requests++;
    return LoadedAd(
      child: const ColoredBox(key: ValueKey('ad'), color: Colors.black),
      dispose: () {},
    );
  }

  final ad = find.byKey(const ValueKey('ad')).hitTestable();
  final scroll = find.byKey(const ValueKey('schedule-time-scroll'));
  Finder block(String id) => find.byWidgetPredicate(
    (widget) => widget is CalendarEventDraggable && widget.event.id == id,
  );
  ScrollPosition positionOf(WidgetTester tester, Finder list) => tester
      .stateList<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)),
      )
      .firstWhere((state) => state.position.axis == Axis.vertical)
      .position;

  for (final design in DailyDesign.values) {
    testWidgets('${design.name}: a month turned sideways has the ad above it', (
      tester,
    ) async {
      await CalendarPageHarness.pump(
        tester,
        events: [pageEvent('a', _at(9))],
        size: _phone,
        date: _day,
        configure: (settings) => settings.copyWith(
          design: design,
          monthNavigationMode: MonthNavigationMode.horizontal,
        ),
        ads: load,
      );
      final place = tester.getRect(ad);
      if (design != DailyDesign.scroll) {
        await tester.fling(
          find.byType(PageView).last,
          const Offset(-300, 0),
          1000,
        );
        await tester.pumpAndSettle();
        expect(tester.getRect(ad), place);
      }
      expect(requests, 1);
      expect(tester.takeException(), isNull);
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('scrolled months have the ad between them, one at a time', (
    tester,
  ) async {
    await CalendarPageHarness.pump(
      tester,
      events: const [],
      size: _phone,
      date: _day,
      configure: (settings) =>
          settings.copyWith(monthNavigationMode: MonthNavigationMode.vertical),
      ads: load,
    );
    final months = find.byKey(const ValueKey('continuous-month-scroll'));
    // Far from the menu below the months.
    expect(tester.getRect(ad).bottom, lessThan(422));
    final january = find.byKey(const ValueKey('continuous-month-2027-1'));
    final december = find.byKey(const ValueKey('continuous-month-2026-12'));
    expect(tester.getRect(december).contains(tester.getCenter(ad)), isTrue);
    await tester.drag(months, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getRect(january).contains(tester.getCenter(ad)), isTrue);
    expect(requests, 1);
    await CalendarPageHarness.dispose(tester);
  });

  for (final view in [CalendarViewMode.week, CalendarViewMode.day]) {
    testWidgets('${view.name} list: the ad stays below the week', (
      tester,
    ) async {
      await CalendarPageHarness.pump(
        tester,
        events: [for (var i = 0; i < 30; i++) pageEvent('e$i', _at(9, i))],
        size: _phone,
        view: view,
        date: _day,
        configure: (settings) =>
            settings.copyWith(weekDayLayoutMode: WeekDayLayoutMode.list),
        ads: load,
      );
      final place = tester.getRect(ad);
      final strip = tester.getRect(find.byType(CalendarWeekStrip));
      expect(place.top, inInclusiveRange(strip.bottom, strip.bottom + 40));
      await tester.dragFrom(const Offset(200, 700), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(tester.getRect(ad), place);
      await CalendarPageHarness.dispose(tester);
    });

    testWidgets('${view.name} schedule: the ad scrolls between two hours', (
      tester,
    ) async {
      final page = await CalendarPageHarness.pump(
        tester,
        events: [
          pageEvent('before', _at(10)),
          // Noon is taken, so the ad is at 13:00.
          pageEvent('noon', _at(11, 30), length: const Duration(minutes: 90)),
          pageEvent('after', _at(14)),
        ],
        size: _phone,
        view: view,
        date: _day,
        configure: (settings) =>
            settings.copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule),
        ads: load,
      );
      final position = positionOf(tester, scroll);
      final top = tester.getRect(block('before')).top;
      double hoursBelow(String id) =>
          (tester.getRect(block(id)).top - top) / 64;
      expect(hoursBelow('noon'), 1.5);
      expect(hoursBelow('after'), closeTo(4 + AdBanner.height / 64, 0.001));
      expect(tester.getSize(block('noon')).height, 94);
      final place = tester.getRect(ad);
      expect(place.top, greaterThan(tester.getRect(block('noon')).bottom));
      expect(place.bottom, lessThan(tester.getRect(block('after')).top));

      // It moves with the hours and gives the ad up out of sight.
      position.jumpTo(position.pixels + 40);
      await tester.pumpAndSettle();
      expect(tester.getRect(ad).top, closeTo(place.top - 40, 0.001));
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(ad, findsNothing);
      await tester.pump(const Duration(minutes: 5));
      expect(requests, 1);
      position.jumpTo(9 * 64);
      await tester.pumpAndSettle();
      expect(ad, findsOneWidget);

      // A drop below the ad is at the hour drawn there, also from above it.
      Future<void> drag(String id, double dy) async {
        final gesture = await liftEvent(tester, tester.getCenter(block(id)));
        for (var i = 0; i < 4; i++) {
          await gesture.moveBy(Offset(0, dy / 4));
          await tester.pump();
        }
        await gesture.up();
        await tester.pumpAndSettle();
        await CalendarPageHarness.finishSaves(tester);
        await tester.pumpAndSettle();
      }

      await drag('after', 64);
      expect(page.events['after'].startAt, _at(15));
      await drag('before', 4 * 64 + AdBanner.height);
      expect(page.events['before'].startAt, _at(14));
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('hours without ads are where they were', (tester) async {
    await CalendarPageHarness.pump(
      tester,
      events: [pageEvent('before', _at(10)), pageEvent('after', _at(14))],
      size: _phone,
      view: CalendarViewMode.day,
      date: _day,
      configure: (settings) =>
          settings.copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule),
    );
    expect(
      tester.getRect(block('after')).top - tester.getRect(block('before')).top,
      4 * 64,
    );
    await CalendarPageHarness.dispose(tester);
  });

  test('the ad is at the free hour nearest noon', () {
    int? hour(List<(int, int)> busy) => switch (scheduleAdMinute(
      [_day],
      [
        for (final (index, (start, minutes)) in busy.indexed)
          pageEvent(
            '$index',
            _day.add(Duration(minutes: start)),
            length: Duration(minutes: minutes),
          ),
      ],
    )) {
      final minute? => minute ~/ 60,
      null => null,
    };
    expect(hour([]), 12);
    expect(hour([(660, 60), (720, 60)]), 12);
    expect(hour([(690, 60)]), 13);
    expect(hour([(690, 120)]), 11);
    // A block is drawn longer than ten minutes.
    expect(hour([(710, 10)]), 13);
    expect(hour([(0, 1440)]), isNull);
  });

  testWidgets('the timetable has the ad below its title', (tester) async {
    await CalendarPageHarness.pump(
      tester,
      events: const [],
      size: _phone,
      date: _day,
      configure: (settings) => settings.copyWith(
        academicProfile: const AcademicProfile(
          universityId: 'academyinfo:0000117',
          universityName: '상명대학교',
          schoolKind: 'fourYear',
          campus: '서울캠퍼스',
        ),
      ),
      ads: load,
    );
    await tester.tap(find.bySemanticsLabel('시간표'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(ad).top,
      greaterThan(
        tester
            .getRect(find.byKey(const ValueKey('timetable-term-picker')))
            .bottom,
      ),
    );
    expect(tester.takeException(), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the imogi list scrolls below its ad', (tester) async {
    await CalendarPageHarness.pump(
      tester,
      events: const [],
      size: _phone,
      date: _day,
      ads: load,
    );
    await tester.tap(find.byTooltip('잊모기'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(ad).bottom,
      lessThan(
        tester.getRect(find.byKey(const ValueKey('imogi-quick-add'))).top,
      ),
    );
    await CalendarPageHarness.dispose(tester);
  });

  for (final design in [DailyDesign.line, DailyDesign.scroll]) {
    testWidgets('${design.name} quick view: an ad every screen', (
      tester,
    ) async {
      await CalendarPageHarness.pump(
        tester,
        events: [
          for (var day = 1; day <= 31; day++)
            for (final hour in [9, 13])
              pageEvent('$day-$hour', _at(hour, 0, day)),
        ],
        size: _phone,
        date: _day,
        now: () => _at(8, 0, 1),
        configure: (settings) => settings.copyWith(
          design: design,
          appStartView: AppStartView.quickView,
        ),
        ads: load,
      );
      final list = find.descendant(
        of: find.byType(DesignQuickView),
        matching: find.byType(CustomScrollView),
      );
      final position = positionOf(tester, list.first);
      var seen = 0;
      for (var at = 0.0; at < position.maxScrollExtent; at += 200) {
        position.jumpTo(at);
        await tester.pumpAndSettle();
        // Every place that shows its middle has the ad, so never two do.
        // One that the bar covers has none.
        final shown = tester.getRect(list.first);
        final bar = CalendarLineBar.insetOf(
          tester.element(find.byType(CalendarLineBar)),
        );
        final view = Rect.fromLTRB(
          shown.left,
          shown.top,
          shown.right,
          shown.bottom - bar,
        );
        if (ad.evaluate().isNotEmpty) {
          expect(tester.getRect(ad).bottom, lessThanOrEqualTo(view.bottom));
        }
        final places = find
            .byType(AdBanner)
            .evaluate()
            .map((element) => element.renderObject! as RenderBox)
            .map((box) => box.localToGlobal(Offset.zero) & box.size)
            .where(
              (place) =>
                  view.contains(place.center) &&
                  place.bottom - 12 <= view.bottom,
            );
        expect(places.length, lessThanOrEqualTo(1));
        if (places.isNotEmpty) seen++;
        if (places.isNotEmpty) expect(ad, findsOneWidget);
      }
      expect(seen, greaterThan(3));
      expect(requests, 1);
      await CalendarPageHarness.dispose(tester);
    });
  }

  test('ads in a list are a screen apart', () {
    Set<int> rows(int count, {bool upward = false}) => quickViewAdRows(
      List.filled(count, 100),
      screen: 500,
      first: 0.4,
      upward: upward,
    );
    expect(rows(0), isEmpty);
    expect(rows(1), {0});
    expect(rows(12), {1, 6, 11});
    expect(rows(1, upward: true), isEmpty);
    expect(rows(12, upward: true), {2, 7});
  });

  for (final size in [_phone, const Size(834, 1194)]) {
    testWidgets('adding an event has ads in the form at ${size.width}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      Widget editor({required bool showAds}) => ProviderScope(
        overrides: [
          adsAllowedProvider.overrideWithValue(true),
          adLoaderProvider.overrideWithValue(load),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: EventEditorDialog(initialDate: _day, showAds: showAds),
          ),
        ),
      );
      await tester.pumpWidget(editor(showAds: false));
      await tester.pumpAndSettle();
      expect(requests, 0);

      await tester.pumpWidget(editor(showAds: true));
      await tester.pumpAndSettle();
      expect(ad, findsOneWidget);
      final first = tester.getRect(ad);
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -2000),
      );
      await tester.pumpAndSettle();
      expect(ad, findsOneWidget);
      expect(tester.getRect(ad), isNot(first));
      expect(requests, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('no ad is requested behind the event form', (tester) async {
    await CalendarPageHarness.pump(
      tester,
      events: const [],
      size: _phone,
      date: _day,
      ads: load,
    );
    final context = tester.element(find.byType(Scaffold).first);
    showDialog<void>(context: context, builder: (_) => const Dialog());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 5));
    expect(requests, 1);
    Navigator.of(context, rootNavigator: true).pop();
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(ad, findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });
}
