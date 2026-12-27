import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/calendar/presentation/calendar_month_view.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/calendar/widgets/calendar_month_grid.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

final _events = StateProvider<List<CalendarEvent>>((_) => const []);

CalendarEvent _event(String title) {
  final start = DateTime(2026, 8, 12, 10);
  return CalendarEvent(
    id: 'event',
    title: title,
    startAt: start,
    endAt: start.add(const Duration(hours: 1)),
    allDay: false,
    category: EventCategory.basic,
    colorValue: 0xff2563eb,
    createdAt: start,
    updatedAt: start,
  );
}

Future<ProviderContainer> _mount(WidgetTester tester) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1000, 800);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final settings = SettingsRepository(
    preferences: await SharedPreferences.getInstance(),
  );
  PackageInfo.setMockInitialValues(
    appName: 'Daily',
    packageName: 'daily.test',
    version: '3.5.2',
    buildNumber: '352',
    buildSignature: '',
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        appSettingsProvider.overrideWith(
          (_) => settings.load().copyWith(
            defaultCalendarView: CalendarViewMode.month,
          ),
        ),
        timetableStoreProvider.overrideWithValue(settings.timetableStore),
        eventsInRangeProvider.overrideWith(
          (ref, _) => Stream.value(ref.watch(_events)),
        ),
        googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
        selectedDateProvider.overrideWith((_) => DateTime(2026, 8, 12)),
        visibleMonthProvider.overrideWith((_) => DateTime(2026, 8)),
      ],
      child: MaterialApp(
        locale: const Locale('ko'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: DailyTheme.light().copyWith(platform: TargetPlatform.macOS),
        home: const MonthCalendarPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(
    tester.element(find.byType(MonthCalendarPage)),
  );
}

Future<void> _show(
  WidgetTester tester,
  ProviderContainer container,
  CalendarViewMode mode,
) async {
  container.read(calendarViewModeProvider.notifier).state = mode;
  await tester.pumpAndSettle();
}

Future<void> _unmount(WidgetTester tester) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox.shrink());
  debugDefaultTargetPlatformOverride = null;
}

State _grid(WidgetTester tester, DateTime month, {bool skipOffstage = true}) =>
    tester.state(
      find.byWidgetPredicate(
        (widget) => widget is CalendarMonthGrid && widget.month == month,
        skipOffstage: skipOffstage,
      ),
    );

void main() {
  final august = DateTime(2026, 8);

  testWidgets('the month comes back as it was, with what changed meanwhile', (
    tester,
  ) async {
    final container = await _mount(tester);
    container.read(_events.notifier).state = [_event('먼저')];
    await tester.pumpAndSettle();
    final grid = _grid(tester, august);
    expect(find.text('먼저'), findsWidgets);

    await _show(tester, container, CalendarViewMode.week);
    expect(find.byType(CalendarMonthGrid), findsNothing);
    expect(_grid(tester, august, skipOffstage: false), same(grid));

    container.read(_events.notifier).state = [_event('나중')];
    await tester.pumpAndSettle();
    await _show(tester, container, CalendarViewMode.month);
    expect(_grid(tester, august), same(grid));
    expect(
      find.descendant(
        of: find.byType(CalendarMonthGrid),
        matching: find.text('나중'),
      ),
      findsOneWidget,
    );
    expect(find.text('먼저'), findsNothing);
    await _unmount(tester);
  });

  testWidgets('a hidden month takes no focus and is not read aloud', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final container = await _mount(tester);
    final day = find.semantics.byLabel(RegExp('8월 20일.*일정 없음'));
    expect(day, findsOne);
    await _show(tester, container, CalendarViewMode.day);
    expect(day, findsNothing);
    final cell = tester.element(
      find.byKey(const ValueKey('day-cell-2026-8-20'), skipOffstage: false),
    );
    expect(Focus.of(cell).canRequestFocus, isFalse);
    expect(TickerMode.valuesOf(cell).enabled, isFalse);
    await _unmount(tester);
    semantics.dispose();
  });

  testWidgets('another month opens at once', (tester) async {
    final container = await _mount(tester);
    await _show(tester, container, CalendarViewMode.week);
    container.read(selectedDateProvider.notifier).state = DateTime(2026, 11, 3);
    container.read(visibleMonthProvider.notifier).state = DateTime(2026, 11);
    await tester.pumpAndSettle();
    container.read(calendarViewModeProvider.notifier).state =
        CalendarViewMode.month;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is CalendarMonthGrid && widget.month == DateTime(2026, 11),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(container.read(visibleMonthProvider), DateTime(2026, 11));
    expect(find.byKey(const ValueKey('day-cell-2026-11-3')), findsOneWidget);
    await _unmount(tester);
  });

  for (final mode in MonthNavigationMode.values) {
    testWidgets('another month opens alone, then its neighbors: ${mode.name}', (
      tester,
    ) async {
      final container = await _mount(tester);
      container.read(appSettingsProvider.notifier).state = container
          .read(appSettingsProvider)
          .copyWith(monthNavigationMode: mode);
      await tester.pumpAndSettle();
      Set<int> months() => tester
          .widgetList<CalendarMonthGrid>(
            find.byType(CalendarMonthGrid, skipOffstage: false),
          )
          .map((grid) => grid.month.month)
          .toSet();

      await _show(tester, container, CalendarViewMode.week);
      container.read(selectedDateProvider.notifier).state = DateTime(
        2026,
        11,
        3,
      );
      container.read(visibleMonthProvider.notifier).state = DateTime(2026, 11);
      await tester.pumpAndSettle();
      container.read(calendarViewModeProvider.notifier).state =
          CalendarViewMode.month;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(months(), {11});
      await tester.pumpAndSettle();
      expect(months(), {10, 11, 12});
      await _unmount(tester);
    });

    testWidgets('a scroll while a month opens shows the next: ${mode.name}', (
      tester,
    ) async {
      final container = await _mount(tester);
      container.read(appSettingsProvider.notifier).state = container
          .read(appSettingsProvider)
          .copyWith(monthNavigationMode: mode);
      await _show(tester, container, CalendarViewMode.week);
      container.read(visibleMonthProvider.notifier).state = DateTime(2026, 11);
      await tester.pumpAndSettle();
      container.read(calendarViewModeProvider.notifier).state =
          CalendarViewMode.month;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(MonthPageView)),
      );
      final away = mode == MonthNavigationMode.vertical
          ? const Offset(0, -60)
          : const Offset(-60, 0);
      await gesture.moveBy(away);
      await gesture.moveBy(away);
      await tester.pump();
      expect(_grid(tester, DateTime(2026, 12), skipOffstage: false), isNotNull);
      await gesture.up();
      await tester.pumpAndSettle();
      await _unmount(tester);
    });
  }

  testWidgets('picking a date builds only the weeks of the two dates', (
    tester,
  ) async {
    await _mount(tester);
    final built = <DateTime>{};
    var cells = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      final widget = element.widget;
      final key = widget.key;
      if (key is ValueKey<String> && key.value.startsWith('day-cell-')) {
        cells++;
        final [year, month, day] = key.value
            .substring('day-cell-'.length)
            .split('-')
            .map(int.parse)
            .toList();
        built.add(DateTime(year, month, day));
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.tap(find.byKey(const ValueKey('day-cell-2026-8-20')));
    await tester.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    expect(cells, greaterThan(0));
    expect(built, contains(DateTime(2026, 8, 20)));
    expect(built, contains(DateTime(2026, 8, 12)));
    expect(
      built.where(
        (day) =>
            day.isBefore(DateTime(2026, 8, 9)) ||
            day.isAfter(DateTime(2026, 8, 23)),
      ),
      isEmpty,
    );
    await _unmount(tester);
  });
}
