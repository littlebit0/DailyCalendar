import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/calendar/widgets/calendar_month_grid.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

final _event = CalendarEvent(
  id: 'dragged',
  title: '끄는 일정',
  startAt: DateTime(2026, 5, 6, 9),
  endAt: DateTime(2026, 5, 6, 10),
  allDay: false,
  category: EventCategory.basic,
  colorValue: EventCategory.basic.colorValue,
  createdAt: DateTime(2026, 5),
  updatedAt: DateTime(2026, 5),
);

/// A parent that rebuilds itself on both drag callbacks, as the page does.
class _Parent extends StatefulWidget {
  const _Parent();

  @override
  State<_Parent> createState() => _ParentState();
}

class _ParentState extends State<_Parent> {
  bool showsGrid = true;
  bool dragging = false;
  bool interacting = false;

  void hideGrid() => setState(() => showsGrid = false);

  @override
  Widget build(BuildContext context) => showsGrid
      ? CalendarMonthGrid(
          month: DateTime(2026, 5),
          selectedDate: DateTime(2026, 5, 6),
          events: [_event],
          weekStartsOnMonday: true,
          showLunarDates: false,
          onDateSelected: (_) {},
          onEventDropped: (_, _, _) async {},
          onEventDragStateChanged: (value) => setState(() => dragging = value),
          onEventDragInteractionStateChanged: (value) =>
              setState(() => interacting = value),
        )
      : const SizedBox();
}

void main() {
  Future<TestGesture> startDrag(WidgetTester tester) async {
    final gesture = await tester.startGesture(
      tester.getCenter(
        find.byKey(const ValueKey('event-span-dragged-2026-5-4')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    return gesture;
  }

  testWidgets('removing the grid mid-drag resets both drag states', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: _Parent())));
    final gesture = await startDrag(tester);
    final parent = tester.state<_ParentState>(find.byType(_Parent));
    expect((parent.dragging, parent.interacting), (true, true));

    parent.hideGrid();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect((parent.dragging, parent.interacting), (false, false));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect((parent.dragging, parent.interacting), (false, false));
  });

  testWidgets('switching the calendar view mid-drag throws nothing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 860);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily.test',
      version: '4.2.0',
      buildNumber: '420',
      buildSignature: '',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          appSettingsProvider.overrideWith((_) => settings.load()),
          timetableStoreProvider.overrideWithValue(settings.timetableStore),
          visibleMonthProvider.overrideWith((_) => DateTime(2026, 5)),
          selectedDateProvider.overrideWith((_) => DateTime(2026, 5, 6)),
          eventsInRangeProvider.overrideWith((_, _) => Stream.value([_event])),
          googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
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
          theme: DailyTheme.light(),
          home: const MonthCalendarPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MonthCalendarPage)),
    );
    container.read(calendarViewModeProvider.notifier).state =
        CalendarViewMode.month;
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('끄는 일정').first),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();

    container.read(calendarViewModeProvider.notifier).state =
        CalendarViewMode.day;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(CalendarMonthGrid), findsNothing);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
