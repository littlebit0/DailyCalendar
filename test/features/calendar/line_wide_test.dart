import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:daily/features/calendar/widgets/calendar_side_bar.dart';
import 'package:daily/features/imogi/presentation/imogi_page.dart';
import 'package:daily/features/settings/presentation/design_settings_page.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

void main() {
  const desktop = Size(1280, 800);
  final sideBar = find.byType(CalendarSideBar);
  final panel = find.byKey(const ValueKey('event-details-date-label'));
  final events = [pageEvent('회의', DateTime(2026, 6, 17, 9))];

  Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    Size size = desktop,
    TargetPlatform platform = TargetPlatform.macOS,
    CalendarViewMode view = CalendarViewMode.month,
    double textScale = 1,
    EdgeInsets safeArea = EdgeInsets.zero,
  }) => CalendarPageHarness.pump(
    tester,
    events: events,
    size: size,
    platform: platform,
    view: view,
    date: DateTime(2026, 6, 17),
    textScale: textScale,
    safeArea: safeArea,
    configure: (settings) => settings.copyWith(
      design: DailyDesign.line,
      weekDayLayoutMode: WeekDayLayoutMode.schedule,
    ),
  );

  testWidgets('the side bar opens the pages and a date', (tester) async {
    final page = await pump(tester);
    expect(sideBar, findsOneWidget);
    expect(find.byType(CalendarLineBar), findsNothing);

    await tester.tap(find.byKey(const ValueKey('side-bar-imogi')));
    await tester.pumpAndSettle();
    expect(find.byType(ImogiPage), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('side-bar-day-2026-7-2')));
    await tester.pumpAndSettle();
    expect(find.byType(ImogiPage), findsNothing);
    expect(page.container.read(selectedDateProvider), DateTime(2026, 7, 2));
    expect(page.container.read(visibleMonthProvider), DateTime(2026, 7));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a category of the side bar hides its events', (tester) async {
    final page = await pump(tester);
    expect(find.text('회의'), findsWidgets);
    final category = page.container
        .read(appSettingsProvider)
        .categories
        .first
        .id;

    await tester.tap(find.byKey(ValueKey('side-bar-category-$category')));
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();
    expect(
      page.container.read(appSettingsProvider).hiddenCategoryIds,
      contains(category),
    );
    expect(find.text('회의'), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the hours of a week use the whole desktop window', (
    tester,
  ) async {
    await pump(tester);
    expect(panel, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('design-view-week')));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('an upright tablet shows the day below the month', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(834, 1194),
      platform: TargetPlatform.iOS,
      safeArea: const EdgeInsets.only(top: 24, bottom: 20),
    );
    expect(tester.getSize(sideBar).width, 88);
    expect(tester.getRect(sideBar).bottom, 1174);
    expect(tester.getRect(find.byType(EventDetailsPanel)).bottom, 1174);
    expect(
      tester.getRect(panel).top,
      greaterThan(
        tester.getRect(find.byKey(const ValueKey('day-cell-2026-6-17'))).bottom,
      ),
    );
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a narrow desktop window has the other pages in a menu', (
    tester,
  ) async {
    await pump(tester, size: const Size(640, 700));
    expect(sideBar, findsNothing);
    await tester.tap(find.byKey(const ValueKey('narrow-window-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('잊모기'));
    await tester.pumpAndSettle();
    expect(find.byType(ImogiPage), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('design-view-day')));
    await tester.pumpAndSettle();
    expect(find.byType(ImogiPage), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('settings keep their list beside the opened page', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await pump(tester);
    await tester.tap(find.text('설정'));
    await tester.pumpAndSettle();
    expect(find.byType(DesignSettingsPage), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('appearance-settings-navigation')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DesignSettingsPage), findsNothing);
    expect(
      find.byKey(const ValueKey('design-settings-navigation')),
      findsOneWidget,
    );

    ScaffoldMessenger.of(
      tester.element(find.byType(SettingsPage).first),
    ).showSnackBar(const SnackBar(content: Text('알림 문구')));
    await tester.pumpAndSettle();
    expect(find.text('알림 문구'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(sideBar, findsOneWidget);
    await CalendarPageHarness.dispose(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a settings page stays when the window gets narrow', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await pump(tester);
    await tester.tap(find.text('설정'));
    await tester.pumpAndSettle();
    final opened = tester.element(find.byType(DesignSettingsPage));

    tester.view.physicalSize = const Size(600, 800);
    await tester.pumpAndSettle();
    expect(opened.mounted, isTrue);
    expect(find.byType(DesignSettingsPage), findsNothing);
    await tester.tap(find.byKey(const ValueKey('design-settings-navigation')));
    await tester.pumpAndSettle();
    expect(find.byType(DesignSettingsPage), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    tester.view.physicalSize = desktop;
    await tester.pumpAndSettle();
    expect(find.byType(DesignSettingsPage), findsOneWidget);
    expect(opened.mounted, isTrue);

    tester.view.physicalSize = const Size(600, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsNothing);
    await CalendarPageHarness.dispose(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final size in const [
    desktop,
    Size(900, 600),
    Size(740, 360),
    Size(640, 480),
  ]) {
    for (final view in CalendarViewMode.values) {
      testWidgets('$view fits $size with large text', (tester) async {
        await pump(
          tester,
          size: size,
          view: view,
          textScale: 2,
          platform: size.height < 400
              ? TargetPlatform.android
              : TargetPlatform.macOS,
        );
        expect(tester.takeException(), isNull);
        await CalendarPageHarness.dispose(tester);
      });
    }
  }
}
