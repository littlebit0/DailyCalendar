import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/ads/ads_allowed.dart';
import 'package:daily/features/ads/day_list_ad.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/calendar_page_harness.dart';

const _ad = ValueKey('ad');
const _label = ValueKey('day-list-ad-label');
final _day = DateTime(2026, 12, 28);

void main() {
  setUpAll(() => initializeDateFormatting('ko'));

  late SettingsRepository settings;
  var requests = 0;
  var disposed = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    requests = disposed = 0;
  });

  Future<LoadedAd?> load() async {
    requests++;
    return LoadedAd(
      child: const ColoredBox(key: _ad, color: Colors.black),
      dispose: () => disposed++,
    );
  }

  Widget app(Widget body, {bool? allowed = true, AdLoader? loader}) =>
      ProviderScope(
        overrides: [
          if (allowed != null) adsAllowedProvider.overrideWithValue(allowed),
          adLoaderProvider.overrideWithValue(loader ?? load),
        ],
        child: MaterialApp(home: Scaffold(body: body)),
      );

  Widget panel({bool? allowed = true}) => ProviderScope(
    overrides: [
      if (allowed != null) adsAllowedProvider.overrideWithValue(allowed),
      adLoaderProvider.overrideWithValue(load),
      settingsRepositoryProvider.overrideWithValue(settings),
      eventsInRangeProvider.overrideWith(
        (ref, range) => Stream.value(const <CalendarEvent>[]),
      ),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: EventDetailsPanel(date: _day, events: const []),
      ),
    ),
  );

  testWidgets('a day list ends with a marked ad', (tester) async {
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    expect(find.byKey(_ad), findsOneWidget);
    expect(tester.getSize(find.byKey(_ad)), DayListAd.size);
    expect(find.byKey(_label), findsOneWidget);
  });

  testWidgets('nobody sees or requests an ad unless it is allowed', (
    tester,
  ) async {
    // null: the subscription check is not connected.
    for (final allowed in [false, null]) {
      await tester.pumpWidget(panel(allowed: allowed));
      await tester.pumpAndSettle();
      expect(find.byKey(_label), findsNothing);
      expect(requests, 0);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('desktop has no ads', (tester) async {
    await tester.pumpWidget(app(const DayListAd()));
    await tester.pumpAndSettle();
    expect(find.byKey(_ad), findsNothing);
    expect(requests, 0);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('the ad goes at once when it is no longer allowed', (
    tester,
  ) async {
    await tester.pumpWidget(app(const DayListAd()));
    await tester.pumpAndSettle();
    expect(find.byKey(_ad), findsOneWidget);
    await tester.pumpWidget(app(const DayListAd(), allowed: false));
    await tester.pump();
    expect(find.byKey(_ad), findsNothing);
    expect(disposed, 1);
  });

  testWidgets('no ad leaves no gap and is not asked for again at once', (
    tester,
  ) async {
    Future<LoadedAd?> none() async {
      requests++;
      return null;
    }

    for (final day in [1, 2]) {
      await tester.pumpWidget(
        app(
          Column(children: [DayListAd(key: ValueKey(day))]),
          loader: none,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(DayListAd)).height, 0);
    }
    expect(requests, 1);
  });

  testWidgets('on a phone the opened day has the ad, not the month behind it', (
    tester,
  ) async {
    await CalendarPageHarness.pump(
      tester,
      events: const [],
      size: const Size(390, 844),
      date: _day,
      ads: load,
    );
    // Until then it is above the month.
    final above = tester.getRect(find.byKey(_ad).hitTestable());

    await tester.tap(
      find.byKey(const ValueKey('day-number-2026-12-28')).hitTestable().first,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(_ad).hitTestable()).top,
      greaterThan(above.bottom),
    );

    // Turning the day keeps the ad.
    await tester.fling(
      find.byKey(const ValueKey('day-sheet-swipe-navigator')),
      const Offset(-300, 0),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_ad), findsOneWidget);
    expect(requests, 1);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('in the day view the ad is on the day in sight', (tester) async {
    await CalendarPageHarness.pump(
      tester,
      events: const [],
      size: const Size(390, 844),
      view: CalendarViewMode.day,
      date: _day,
      configure: (settings) =>
          settings.copyWith(weekDayLayoutMode: WeekDayLayoutMode.list),
      ads: load,
    );
    expect(find.byKey(_ad).hitTestable(), findsOneWidget);

    for (final dx in [-300.0, 300.0, 300.0]) {
      await tester.fling(find.byType(PageView).last, Offset(dx, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.byKey(_ad).hitTestable(), findsOneWidget);
    }
    expect(requests, 1);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a day opened from the month has the ad in sight, however long '
      'its list is', (tester) async {
    await CalendarPageHarness.pump(
      tester,
      events: [
        for (var i = 0; i < 20; i++)
          CalendarEvent(
            id: 'e$i',
            title: 'Event $i',
            startAt: _day.add(Duration(hours: 9, minutes: i)),
            endAt: _day.add(Duration(hours: 10, minutes: i)),
            allDay: false,
            category: EventCategory.basic,
            colorValue: EventCategory.basic.colorValue,
            createdAt: _day,
            updatedAt: _day,
          ),
      ],
      size: const Size(390, 844),
      date: _day,
      safeArea: const EdgeInsets.only(bottom: 34),
      ads: load,
    );
    await tester.tap(
      find.byKey(const ValueKey('day-number-2026-12-28')).hitTestable().first,
    );
    await tester.pumpAndSettle();
    final ad = find.byKey(_ad).hitTestable();
    expect(ad, findsOneWidget);
    final place = tester.getRect(ad);
    expect(place.bottom, lessThanOrEqualTo(844 - 34));

    // The list scrolls above it, to its last event.
    final last = find.byKey(const ValueKey('event-open-e19'));
    for (var i = 0; i < 4; i++) {
      await tester.fling(
        find.byKey(const ValueKey('day-sheet-swipe-navigator')),
        const Offset(0, -500),
        3000,
      );
      await tester.pumpAndSettle();
    }
    expect(tester.getRect(ad), place);
    expect(tester.getRect(last).bottom, lessThan(place.top));

    // Pulling the sheet closed leaves no room for the ad on the way.
    final sheet = find.byKey(const ValueKey('day-sheet-swipe-navigator'));
    for (var i = 0; i < 12 && sheet.evaluate().isNotEmpty; i++) {
      await tester.fling(sheet, const Offset(0, 300), 1500);
      await tester.pumpAndSettle();
    }
    expect(sheet, findsNothing);
    expect(tester.takeException(), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('turning the week list keeps its ad', (tester) async {
    await CalendarPageHarness.pump(
      tester,
      events: const [],
      size: const Size(390, 1600),
      view: CalendarViewMode.week,
      date: _day,
      configure: (settings) =>
          settings.copyWith(weekDayLayoutMode: WeekDayLayoutMode.list),
      ads: load,
    );
    expect(find.byKey(_ad).hitTestable(), findsOneWidget);
    await tester.fling(find.byType(PageView).last, const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.byKey(_ad).hitTestable(), findsOneWidget);
    expect(requests, 1);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a new ad comes every minute while a list has it', (
    tester,
  ) async {
    var none = false;
    Widget list({bool shown = true}) => app(
      TickerMode(enabled: shown, child: const DayListAd()),
      loader: () async {
        if (!none) return load();
        requests++;
        return null;
      },
    );
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 59));
    expect((requests, disposed), (1, 0));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect((requests, disposed), (2, 1));
    expect(find.byKey(_ad), findsOneWidget);

    // Without a new one the ad stays.
    none = true;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect((requests, disposed), (3, 1));
    expect(find.byKey(_ad), findsOneWidget);

    // Out of sight nothing is requested, until the list is back.
    await tester.pumpWidget(list(shown: false));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 5));
    expect(requests, 3);
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    expect(requests, 4);

    // Nor while the app is in the background.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(minutes: 5));
    expect(requests, 4);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(requests, 5);
  });

  testWidgets('at the end of a list the ad waits above the bar of a phone', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        AdsClearOf(
          bottom: 80,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 80),
            children: const [SizedBox(height: 480), DayListAd()],
          ),
        ),
      ),
    );
    final slot = find.byType(DayListAd);
    final heights = <double>{};
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (i > 4) heights.add(tester.getSize(slot).height);
      expect(find.byKey(_ad), findsNothing);
    }
    // Its space stays, to be scrolled up.
    expect(heights, {100});
    expect(requests, 1);

    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_ad)).bottom, lessThanOrEqualTo(520));
    expect(tester.getSize(slot).height, 100);
  });

  testWidgets('a list too narrow for the ad has none', (tester) async {
    await tester.pumpWidget(
      app(const Center(child: SizedBox(width: 300, child: DayListAd()))),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_ad), findsNothing);
    expect(requests, 0);
  });

  testWidgets('the lists share one ad: the last one up has it', (tester) async {
    Widget lists({bool second = false, bool secondShown = true}) => app(
      Column(
        children: [
          const DayListAd(key: ValueKey('first')),
          if (second)
            TickerMode(
              enabled: secondShown,
              child: const DayListAd(key: ValueKey('second')),
            ),
        ],
      ),
    );
    Finder adIn(String list) => find.descendant(
      of: find.byKey(ValueKey(list)),
      matching: find.byKey(_ad),
    );

    await tester.pumpWidget(lists());
    await tester.pumpAndSettle();
    expect(adIn('first'), findsOneWidget);

    await tester.pumpWidget(lists(second: true));
    await tester.pumpAndSettle();
    expect(adIn('first'), findsNothing);
    expect(adIn('second'), findsOneWidget);

    // Kept but hidden, as a calendar page is after leaving it.
    await tester.pumpWidget(lists(second: true, secondShown: false));
    await tester.pumpAndSettle();
    expect(adIn('first'), findsOneWidget);

    await tester.pumpWidget(lists(second: true));
    await tester.pumpAndSettle();
    expect(adIn('second'), findsOneWidget);

    await tester.pumpWidget(lists());
    await tester.pumpAndSettle();
    expect(adIn('first'), findsOneWidget);
    expect(requests, 1);
    expect(disposed, 0);
  });
}
