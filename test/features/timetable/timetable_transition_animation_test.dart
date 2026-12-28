import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/timetable/presentation/timetable_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/page_button.dart';

const _profile = AcademicProfile(
  universityId: 'academyinfo:0000117',
  universityName: '상명대학교',
  schoolKind: 'fourYear',
);

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

final _switcher = find.byKey(const ValueKey('calendar-content-switcher'));
final _toolbar = find.byWidgetPredicate(
  (widget) => <Key>{
    const ValueKey('macos-calendar-toolbar'),
    const ValueKey('ios-calendar-toolbar'),
    const ValueKey('android-calendar-toolbar'),
  }.contains(widget.key),
);

Future<ProviderContainer> _mount(
  WidgetTester tester,
  TargetPlatform platform, {
  AcademicProfile? profile = _profile,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = switch (platform) {
    TargetPlatform.iOS || TargetPlatform.android => const Size(393, 852),
    _ => const Size(1000, 800),
  };
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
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
            academicProfile: profile,
            defaultCalendarView: CalendarViewMode.month,
            weekDayLayoutMode: WeekDayLayoutMode.schedule,
          ),
        ),
        timetableStoreProvider.overrideWithValue(settings.timetableStore),
        eventsInRangeProvider.overrideWith(
          (_, _) => Stream.value(const <CalendarEvent>[]),
        ),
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
        theme: DailyTheme.light().copyWith(platform: platform),
        home: const MonthCalendarPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(
    tester.element(find.byType(MonthCalendarPage)),
  );
}

Future<void> _unmount(WidgetTester tester) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox.shrink());
  debugDefaultTargetPlatformOverride = null;
}

Future<void> _choose(WidgetTester tester, CalendarLineBarItem item) async {
  final label = const {
    CalendarLineBarItem.week: '주간',
    CalendarLineBarItem.month: '월간',
    CalendarLineBarItem.day: '일간',
    CalendarLineBarItem.quickView: '빠른 보기',
    CalendarLineBarItem.timetable: '시간표',
  }[item]!;
  if (find.byKey(const ValueKey('calendar-bottom-bar')).evaluate().isNotEmpty) {
    if (item == CalendarLineBarItem.timetable) {
      await tester.tap(find.byTooltip(label));
    } else {
      await openView(tester, label);
    }
    return;
  }
  if (!item.isView) {
    await tester.tap(pageButton(label));
    return;
  }
  // The calendar opens in the view it was left in.
  await tester.tap(pageButton('캘린더'));
  await tester.pump();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(MonthCalendarPage)),
  );
  if (container.read(calendarViewModeProvider).name != item.name) {
    await tester.tap(find.byKey(ValueKey('design-view-${item.name}')));
  }
}

List<SlideTransition> _slides(WidgetTester tester) => tester
    .widgetList<SlideTransition>(
      find.descendant(of: _switcher, matching: find.byType(SlideTransition)),
    )
    .where((slide) => slide.child?.key is ValueKey<CalendarLineBarItem>)
    .toList();

/// The timetable is after the calendar in the side bar, and before it in the
/// bar of a phone.
int _timetableSide() =>
    find.byKey(const ValueKey('calendar-bottom-bar')).evaluate().isEmpty
    ? 1
    : -1;

/// Along the way the pages move: down the side bar, or across the bar.
double _offset(WidgetTester tester, CalendarLineBarItem item) {
  final offset = _slides(
    tester,
  ).singleWhere((slide) => slide.child?.key == ValueKey(item)).position.value;
  final column = find
      .byKey(const ValueKey('calendar-side-bar'))
      .evaluate()
      .isNotEmpty;
  expect(column ? offset.dx : offset.dy, 0);
  return column ? offset.dy : offset.dx;
}

void _assertToolbarOutsideMotion(WidgetTester tester, Rect original) {
  expect(find.descendant(of: _switcher, matching: _toolbar), findsNothing);
  // The timetable has its own header, and a page without the day list beside it
  // is wider.
  if (_toolbar.evaluate().isEmpty) return;
  final current = tester.getRect(_toolbar);
  expect(current.topLeft, original.topLeft);
}

Future<void> _assertMoving(
  WidgetTester tester, {
  required CalendarLineBarItem from,
  required CalendarLineBarItem to,
  required int direction,
  required Rect toolbar,
  required Element switcherElement,
}) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
  expect(tester.element(_switcher), same(switcherElement));
  _assertToolbarOutsideMotion(tester, toolbar);
  Rect? toolbarRect() =>
      _toolbar.evaluate().isEmpty ? null : tester.getRect(_toolbar);
  final destinationToolbar = toolbarRect();
  final incoming = _offset(tester, to);
  final outgoing = _offset(tester, from);
  expect(incoming * direction, inExclusiveRange(0, 1));
  expect(outgoing * -direction, inExclusiveRange(0, 1));
  await tester.pump(const Duration(milliseconds: 45));
  expect(_offset(tester, to).abs(), lessThan(incoming.abs()));
  expect(_offset(tester, from).abs(), greaterThan(outgoing.abs()));
  expect(toolbarRect(), destinationToolbar);
  await tester.pumpAndSettle();
  final settled = _slides(tester);
  expect(settled, hasLength(1));
  expect(settled.single.child?.key, ValueKey(to));
  expect(settled.single.position.value, Offset.zero);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets(
    'Mac quick/timetable transitions update each high-refresh tick without repainting content',
    (tester) async {
      await _mount(tester, TargetPlatform.macOS);
      for (final destination in [
        CalendarLineBarItem.quickView,
        CalendarLineBarItem.timetable,
        CalendarLineBarItem.quickView,
      ]) {
        await _choose(tester, destination);
        await tester.pump();
        await tester.pump(const Duration(microseconds: 8333));
        final incoming = _slides(
          tester,
        ).singleWhere((s) => s.child?.key == ValueKey(destination));
        expect(incoming.child, isA<RepaintBoundary>());
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byWidget(incoming.child!),
        );
        final painted = boundary.debugSymmetricPaintCount;
        var previous = _offset(tester, destination).abs();
        for (var tick = 0; tick < 8; tick++) {
          await tester.pump(const Duration(microseconds: 8333));
          final current = _offset(tester, destination).abs();
          expect(current, lessThan(previous));
          previous = current;
        }
        expect(
          boundary.debugSymmetricPaintCount,
          painted,
          reason:
              'Slide movement reuses painted content instead of painting the full surface at120Hz',
        );
        await tester.pumpAndSettle();
      }
      await _unmount(tester);
    },
  );

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets(
      '$platform timetable slides both ways with quick, week, month and day',
      (tester) async {
        final container = await _mount(tester, platform);
        final selectedDate = container.read(selectedDateProvider);
        final switcherElement = tester.element(_switcher);
        final toolbar = tester.getRect(_toolbar);
        for (final other in [
          CalendarLineBarItem.quickView,
          CalendarLineBarItem.week,
          CalendarLineBarItem.month,
          CalendarLineBarItem.day,
        ]) {
          await _choose(tester, other);
          await tester.pumpAndSettle();
          await _choose(tester, CalendarLineBarItem.timetable);
          await _assertMoving(
            tester,
            from: other,
            to: CalendarLineBarItem.timetable,
            direction: _timetableSide(),
            toolbar: toolbar,
            switcherElement: switcherElement,
          );
          expect(find.byType(TimetablePage), findsOneWidget);
          await _choose(tester, other);
          await _assertMoving(
            tester,
            from: CalendarLineBarItem.timetable,
            to: other,
            direction: -_timetableSide(),
            toolbar: toolbar,
            switcherElement: switcherElement,
          );
          expect(find.byType(TimetablePage), findsNothing);
          expect(container.read(selectedDateProvider), selectedDate);
        }
        await _unmount(tester);
      },
    );
  }

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    for (final profile in <AcademicProfile?>[
      null,
      const AcademicProfile(
        universityId: 'unsupported',
        universityName: '다른 대학교',
        schoolKind: 'fourYear',
      ),
    ]) {
      testWidgets('$platform academic gate slides in and out for $profile', (
        tester,
      ) async {
        await _mount(tester, platform, profile: profile);
        final switcherElement = tester.element(_switcher);
        final toolbar = tester.getRect(_toolbar);
        await _choose(tester, CalendarLineBarItem.timetable);
        await _assertMoving(
          tester,
          from: CalendarLineBarItem.month,
          to: CalendarLineBarItem.timetable,
          direction: _timetableSide(),
          toolbar: toolbar,
          switcherElement: switcherElement,
        );
        expect(
          find.byKey(const ValueKey('academic-profile-open')),
          findsOneWidget,
        );
        expect(find.byType(TimetablePage), findsNothing);
        final back = platform == TargetPlatform.macOS
            ? CalendarLineBarItem.quickView
            : CalendarLineBarItem.month;
        await _choose(tester, back);
        await _assertMoving(
          tester,
          from: CalendarLineBarItem.timetable,
          to: back,
          direction: -_timetableSide(),
          toolbar: toolbar,
          switcherElement: switcherElement,
        );
        expect(
          find.byKey(const ValueKey('academic-profile-open')),
          findsNothing,
        );
        await _unmount(tester);
      });
    }
  }

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('$platform rapid reversal settles on a single timetable', (
      tester,
    ) async {
      await _mount(tester, platform);
      final switcherElement = tester.element(_switcher);
      final toolbar = tester.getRect(_toolbar);
      for (final item in [
        CalendarLineBarItem.timetable,
        CalendarLineBarItem.quickView,
        CalendarLineBarItem.timetable,
        CalendarLineBarItem.day,
        CalendarLineBarItem.timetable,
      ]) {
        await _choose(tester, item);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 45));
        expect(tester.element(_switcher), same(switcherElement));
        _assertToolbarOutsideMotion(tester, toolbar);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpAndSettle();
      expect(_slides(tester), hasLength(1));
      expect(
        _slides(tester).single.child?.key,
        const ValueKey(CalendarLineBarItem.timetable),
      );
      expect(_slides(tester).single.position.value, Offset.zero);
      expect(find.byType(TimetablePage), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      await _unmount(tester);
    });
  }

  testWidgets('resizing across toolbar layouts preserves timetable identity', (
    tester,
  ) async {
    await _mount(tester, TargetPlatform.android);
    await _choose(tester, CalendarLineBarItem.timetable);
    await tester.pumpAndSettle();
    final toolbar = Offset.zero & tester.view.physicalSize;
    final switcherElement = tester.element(_switcher);
    final timetableState = tester.state(find.byType(TimetablePage));
    for (final size in [const Size(1100, 800), const Size(393, 852)]) {
      tester.view.physicalSize = size;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.element(_switcher), same(switcherElement));
      expect(tester.state(find.byType(TimetablePage)), same(timetableState));
      expect(_slides(tester), hasLength(1));
      expect(
        _slides(tester).single.child?.key,
        const ValueKey(CalendarLineBarItem.timetable),
      );
      expect(_slides(tester).single.position.value, Offset.zero);
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
    }
    await _choose(tester, CalendarLineBarItem.month);
    await _assertMoving(
      tester,
      from: CalendarLineBarItem.timetable,
      to: CalendarLineBarItem.month,
      direction: -_timetableSide(),
      toolbar: toolbar,
      switcherElement: switcherElement,
    );
    await _unmount(tester);
  });
}
