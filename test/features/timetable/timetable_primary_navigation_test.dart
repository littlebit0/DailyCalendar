import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/calendar/presentation/design_quick_view.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:daily/features/timetable/presentation/university_course_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../support/page_button.dart';

const _supportedProfile = AcademicProfile(
  universityId: 'academyinfo:0000117',
  universityName: '상명대학교',
  schoolKind: 'fourYear',
  campus: '서울캠퍼스',
);

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  TargetPlatform platform,
  Size size, {
  AcademicProfile? profile = _supportedProfile,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  SharedPreferences.setMockInitialValues({});
  final settings = SettingsRepository(
    preferences: await SharedPreferences.getInstance(),
  );
  final auth = _SilentAuth();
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
            weekDayLayoutMode: WeekDayLayoutMode.schedule,
          ),
        ),
        timetableStoreProvider.overrideWithValue(settings.timetableStore),
        eventsInRangeProvider.overrideWith(
          (_, _) => Stream.value(const <CalendarEvent>[]),
        ),
        googleDriveAuthServiceProvider.overrideWithValue(auth),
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

bool _wide() =>
    find.byKey(const ValueKey('calendar-side-bar')).evaluate().isNotEmpty;

/// The timetable of a supported school has its own header.
Future<void> _openTimetable(WidgetTester tester, {bool own = true}) async {
  await tester.tap(pageButton('시간표'));
  await tester.pumpAndSettle();
  expect(
    find.byKey(
      ValueKey(own ? 'timetable-term-picker' : 'timetable-primary-title'),
    ),
    findsOneWidget,
  );
  expect(find.byType(BackButton), findsNothing);
  if (_wide()) expect(pageButton('설정').hitTestable(), findsOneWidget);
  expect(find.byKey(const ValueKey('calendar-period-button')), findsNothing);
  expect(tester.takeException(), isNull);
}

Future<void> _chooseView(WidgetTester tester, CalendarViewMode mode) async {
  if (_wide()) {
    await tester.tap(pageButton('캘린더'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('design-view-${mode.name}')));
  } else {
    await tester.tap(find.byTooltip('캘린더'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip(switch (mode) {
        CalendarViewMode.week => '주간',
        CalendarViewMode.month => '월간',
        CalendarViewMode.day => '일간',
      }),
    );
  }
  await tester.pumpAndSettle();
}

void main() {
  for (final (platform, size) in [
    (TargetPlatform.macOS, const Size(1000, 800)),
    (TargetPlatform.windows, const Size(1000, 800)),
    (TargetPlatform.linux, const Size(1000, 800)),
    (TargetPlatform.iOS, const Size(393, 852)),
    (TargetPlatform.android, const Size(393, 852)),
    (TargetPlatform.iOS, const Size(1024, 768)),
    (TargetPlatform.android, const Size(1024, 768)),
  ]) {
    testWidgets(
      '$platform $size timetable keeps views, quick view and settings reachable',
      (tester) async {
        final container = await _mount(tester, platform, size);
        final initialDate = container.read(selectedDateProvider);
        for (final mode in CalendarViewMode.values) {
          await _openTimetable(tester);
          expect(find.byKey(const ValueKey('timetable-page')), findsOneWidget);
          await _chooseView(tester, mode);
          expect(container.read(calendarViewModeProvider), mode);
          expect(container.read(selectedDateProvider), initialDate);
          expect(find.byKey(const ValueKey('timetable-page')), findsNothing);
          expect(
            find.byKey(const ValueKey('calendar-period-button')),
            findsOneWidget,
          );
        }

        await _openTimetable(tester);
        if (!_wide()) {
          await tester.tap(find.byTooltip('캘린더'));
          await tester.pumpAndSettle();
        }
        await tester.tap(pageButton('빠른 보기'));
        await tester.pumpAndSettle();
        expect(find.byType(DesignQuickView), findsOneWidget);
        expect(find.byKey(const ValueKey('timetable-page')), findsNothing);

        // A phone has the settings on the other pages.
        final wide = _wide();
        if (wide) await _openTimetable(tester);
        await tester.tap(pageButton('설정'));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsPage), findsOneWidget);
        Navigator.of(tester.element(find.byType(SettingsPage))).pop();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('timetable-page')),
          wide ? findsOneWidget : findsNothing,
        );
        expect(pageButton('설정').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  for (final profile in <AcademicProfile?>[
    null,
    const AcademicProfile(
      universityId: 'other-university',
      universityName: '다른 대학교',
      schoolKind: 'fourYear',
    ),
  ]) {
    testWidgets('academic gate still allows leaving timetable: $profile', (
      tester,
    ) async {
      final container = await _mount(
        tester,
        TargetPlatform.macOS,
        const Size(900, 700),
        profile: profile,
      );
      await _openTimetable(tester, own: false);
      expect(find.byKey(const ValueKey('timetable-page')), findsNothing);
      await _chooseView(tester, CalendarViewMode.month);
      expect(container.read(calendarViewModeProvider), CalendarViewMode.month);
      expect(
        find.byKey(const ValueKey('calendar-period-button')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final (profile, university, campus) in const [
    (
      AcademicProfile(
        universityId: 'institution:academyinfo:0000082',
        universityName: '단국대학교',
        schoolKind: 'fourYear',
        campusId: 'academyinfo:0002726',
      ),
      'dku',
      'cheonan',
    ),
    (
      AcademicProfile(
        universityId: 'institution:academyinfo:0000023',
        universityName: '전남대학교',
        schoolKind: 'fourYear',
        campusId: 'academyinfo:0000024',
      ),
      'jnu',
      'yeosu',
    ),
  ]) {
    testWidgets('search route follows the saved $university profile', (
      tester,
    ) async {
      await _mount(
        tester,
        TargetPlatform.macOS,
        const Size(1000, 800),
        profile: profile,
      );
      await _openTimetable(tester);
      await tester.tap(find.byKey(const ValueKey('timetable-search')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final search = tester.widget<UniversityCoursePage>(
        find.byType(UniversityCoursePage),
      );
      expect(search.university, university);
      expect(search.initialCampus, campus);
      expect(find.byKey(const ValueKey('calendar-side-bar')), findsNothing);
      expect(find.byType(BackButton), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('timetable-term-picker')),
        findsOneWidget,
      );
      expect(pageButton('설정').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets(
    'timetable header keeps compact geometry across resize and text scale',
    (tester) async {
      await _mount(tester, TargetPlatform.macOS, const Size(1000, 800));
      await _openTimetable(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in [
        const Size(600, 500),
        const Size(900, 390),
        const Size(1440, 900),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final term = tester.getRect(
          find.byKey(const ValueKey('timetable-term-picker')),
        );
        for (final key in ['timetable-search', 'timetable-menu']) {
          final action = find.byKey(ValueKey(key));
          expect(action.hitTestable(), findsOneWidget);
          expect(tester.getRect(action).left, greaterThanOrEqualTo(term.right));
          expect(tester.getRect(action).right, lessThanOrEqualTo(size.width));
          expect(
            tester.getCenter(action).dy,
            moreOrLessEquals(term.center.dy, epsilon: 1),
          );
        }
        expect(term.height, lessThan(76));
        // A window too narrow for the side bar lists the pages in a menu.
        for (final page
            in _wide()
                ? [pageButton('설정'), pageButton('빠른 보기')]
                : [find.byKey(const ValueKey('narrow-window-menu'))]) {
          expect(page.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('desktop actions stay in reach for every primary view', (
    tester,
  ) async {
    await _mount(tester, TargetPlatform.macOS, const Size(1440, 900));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    void expectReachable() {
      final own = find
          .byKey(const ValueKey('timetable-page'))
          .evaluate()
          .isNotEmpty;
      final actions = [
        pageButton('설정'),
        pageButton('시간표'),
        pageButton('잊모기'),
        pageButton('빠른 보기'),
        if (own) ...[
          find.byKey(const ValueKey('timetable-search')),
          find.byKey(const ValueKey('timetable-menu')),
        ] else ...[
          find.byTooltip('이전'),
          find.byTooltip('다음'),
          find.text('오늘').first,
        ],
      ];
      for (final action in actions) {
        expect(action.hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }

    for (final scale in [1.0, 1.8]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      for (final size in [
        const Size(720, 500),
        const Size(900, 390),
        const Size(1440, 900),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        for (final mode in CalendarViewMode.values) {
          await _openTimetable(tester);
          expectReachable();
          await _chooseView(tester, mode);
          expectReachable();
        }
        await tester.tap(pageButton('빠른 보기'));
        await tester.pumpAndSettle();
        expectReachable();
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });
}
