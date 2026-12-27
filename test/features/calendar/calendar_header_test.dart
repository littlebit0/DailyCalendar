import 'dart:async';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/analytics/product_analytics.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/lms/lms_sync_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/calendar_page_harness.dart';
import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';

/// The calendar header: search, side bar month, LMS sync and filters.
void main() {
  setUpDailyApp();

  testWidgets('calendar search shows a failure with retry, not "no results"', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final repository = FakeEventRepository()..searchFailures = 1;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(repository),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('검색').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '제목, 메모, 장소 검색'),
      '회의',
    );
    // Typing starts the (debounced) search.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('검색하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
    expect(find.text('검색 결과가 없어요.'), findsNothing);

    await tester.tap(find.text('다시 시도'));
    await tester.pumpAndSettle();
    expect(repository.searchCalls, greaterThanOrEqualTo(2));
    expect(find.text('검색하지 못했어요. 다시 시도해 주세요.'), findsNothing);
    expect(find.text('검색 결과가 없어요.'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('side bar month follows the week start setting (#189)', (
    tester,
  ) async {
    const names = ['일', '월', '화', '수', '목', '금', '토'];
    for (final monday in [false, true]) {
      await CalendarPageHarness.pump(
        tester,
        events: const [],
        platform: TargetPlatform.macOS,
        size: const Size(1200, 800),
        date: DateTime(2026, 9, 16),
        configure: (settings) => settings.copyWith(weekStartsOnMonday: monday),
      );
      Offset day(int day) =>
          tester.getCenter(find.byKey(ValueKey('side-bar-day-2026-9-$day')));
      double name(String name) => tester
          .getCenter(
            find.descendant(
              of: find.byKey(const ValueKey('calendar-side-bar')),
              matching: find.text(name),
            ),
          )
          .dx;
      // 2026-09-13 is a Sunday: first of its row, or last of the row before.
      expect(day(13).dy, monday ? lessThan(day(14).dy) : day(14).dy);
      expect(day(20).dy, monday ? day(14).dy : greaterThan(day(14).dy));
      for (var index = 0; index < 7; index++) {
        expect(name(names[index]), closeTo(day(13 + index).dx, 1));
      }
      await CalendarPageHarness.dispose(tester);
    }
  });

  testWidgets('a mouse wheel scrolls the vertical months smoothly', (
    tester,
  ) async {
    await CalendarPageHarness.pump(
      tester,
      events: const [],
      platform: TargetPlatform.macOS,
      size: const Size(1200, 800),
      configure: (settings) =>
          settings.copyWith(monthNavigationMode: MonthNavigationMode.vertical),
    );
    final controller = tester
        .widget<ListView>(find.byKey(const ValueKey('continuous-month-scroll')))
        .controller!;
    final start = controller.offset;
    controller.position.pointerScroll(120);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(controller.offset, greaterThan(start));
    expect(controller.offset, lessThan(start + 120));
    await tester.pumpAndSettle();
    expect(controller.offset, closeTo(start + 120, 0.1));
    await CalendarPageHarness.dispose(tester);
  });

  group('calendar toolbar LMS sync button (#348)', () {
    Future<_ToolbarLms> pumpToolbar(
      WidgetTester tester, {
      required bool connected,
      bool needsLogin = false,
      bool? integrationEnabled,
      TargetPlatform platform = TargetPlatform.windows,
      Size size = const Size(1440, 900),
      Completer<void>? refreshWait,
      List<bool>? refreshes,
      String? savedLogin,
      List<bool>? driveSyncs,
      bool automaticRefreshing = false,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': CalendarViewMode.month.name,
      });
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      if (integrationEnabled != null) {
        await settings.saveGoogleAccount(
          const GoogleAccount(email: 'student@example.com'),
        );
        await settings.saveAcademicProfile(
          const AcademicProfile(
            universityId: 'institution:academyinfo:0000117',
            universityName: '상명대학교',
            schoolKind: 'fourYear',
          ).withLmsConnection(enabled: integrationEnabled),
          expectedGoogleEmail: 'student@example.com',
        );
      }
      final auth = FakeGoogleDriveAuthService();
      final events = FakeEventRepository();
      final notifications = FakeNotification();
      final drive = FakeGoogleDriveSyncService(
        authService: auth,
        eventRepository: events,
        notificationService: notifications,
        settingsRepository: settings,
        onSyncPending: () async => driveSyncs?.add(true),
      );
      late _ToolbarLms controller;
      // A successful school sign-in ends the lost-login state.
      var loginLost = needsLogin;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(notifications),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(events),
            googleDriveAuthServiceProvider.overrideWithValue(auth),
            googleDriveSyncServiceProvider.overrideWithValue(drive),
            lmsControllerProvider.overrideWith(
              (ref) => controller = _ToolbarLms(
                settings: ref.watch(settingsRepositoryProvider),
                repository: ref.watch(eventRepositoryProvider),
                commands: ref.watch(eventCommandServiceProvider),
                isConnected: () => connected,
                isNeedsLogin: () => loginLost,
                refreshWait: refreshWait,
                onRefresh: (force) {
                  refreshes?.add(force);
                  // The startup refresh is not forced and signs in nothing.
                  if (force) loginLost = false;
                },
                savedLogin: savedLogin,
              )..automaticRefreshing = automaticRefreshing,
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      return controller;
    }

    Future<void> finish(WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    }

    // The narrowest window allows 640; Windows counts its borders in that.
    for (final (platform, width) in [
      (TargetPlatform.windows, 624.0),
      (TargetPlatform.linux, 640.0),
    ]) {
      testWidgets('the whole toolbar fits the narrowest $platform (#1519)', (
        tester,
      ) async {
        addTearDown(tester.platformDispatcher.clearLocalesTestValue);
        for (final locale in const [
          Locale('ko'),
          Locale('en'),
          Locale('ja'),
          Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        ]) {
          tester.platformDispatcher.localesTestValue = [locale];
          await pumpToolbar(
            tester,
            connected: false,
            needsLogin: true,
            integrationEnabled: true,
            platform: platform,
            size: Size(width, 480),
          );
          expect(tester.takeException(), isNull, reason: '$locale');
          final sync = find.byIcon(Icons.sync_rounded);
          // Settings and search move into this menu in a narrow window.
          final menu = find.byKey(const ValueKey('narrow-window-menu'));
          for (final control in [
            sync,
            menu,
            for (final mode in CalendarViewMode.values)
              find.byKey(ValueKey('design-view-${mode.name}')),
          ]) {
            expect(control.hitTestable(), findsOneWidget, reason: '$locale');
            expect(tester.getRect(control).right, lessThanOrEqualTo(width));
          }
          final month = find.descendant(
            of: find.byKey(const ValueKey('calendar-period-button')),
            matching: find.text(
              '${DateFormat.MMMM(locale.toLanguageTag()).format(DateTime.now())} '
              '${DateTime.now().year}',
              findRichText: true,
            ),
          );
          expect(month, findsOneWidget, reason: '$locale');
          expect(tester.getRect(month).width, greaterThan(24));
          await finish(tester);
        }
      });
    }

    testWidgets('is hidden when the school is not connected', (tester) async {
      await pumpToolbar(tester, connected: false);
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets('is hidden after the user disconnected the school', (
      tester,
    ) async {
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: false,
      );
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets('is hidden while the school login holds', (tester) async {
      await pumpToolbar(tester, connected: true);
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets('is shown when a connected school needs a new login', (
      tester,
    ) async {
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
      );
      expect(find.byTooltip('지금 동기화'), findsOneWidget);
      await finish(tester);
    });

    testWidgets(
      'starts the school refresh only after the window is resumed (#829)',
      (tester) async {
        final refreshes = <bool>[];
        await pumpToolbar(tester, connected: true, refreshes: refreshes);
        // Before the first lifecycle message the private school browser has no
        // active window to run in.
        expect(tester.binding.lifecycleState, isNull);
        expect(refreshes, isEmpty);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(refreshes, isNotEmpty);
        expect(refreshes, everyElement(isFalse));
        await finish(tester);
      },
    );

    testWidgets('refreshes with force and reports completion', (tester) async {
      final refreshes = <bool>[];
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        refreshes: refreshes,
      );
      final before = refreshes.length;
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pumpAndSettle();
      expect(refreshes.skip(before), [true]);
      expect(find.text('동기화 완료'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('signs in with the saved login instead of a plain refresh', (
      tester,
    ) async {
      final refreshes = <bool>[];
      final driveSyncs = <bool>[];
      final controller = await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        savedLogin: 'student',
        refreshes: refreshes,
        driveSyncs: driveSyncs,
      );
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pumpAndSettle();
      expect(controller.retries, 1);
      expect(driveSyncs, [true]);
      await finish(tester);
    });

    testWidgets('reports an incomplete refresh instead of success', (
      tester,
    ) async {
      final controller = await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
      );
      controller.sync.lastResult = const LmsSyncResult(
        courses: 1,
        activities: 1,
        unscheduled: 0,
        added: 0,
        updated: 0,
        deleted: 0,
        unchanged: 1,
        unresolvedQuizStatuses: 1,
      );
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pumpAndSettle();
      expect(find.text('동기화 완료'), findsNothing);
      expect(find.text('학교 정보를 동기화했어요. 일부는 확인하지 못했어요.'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('keeps the compact phone toolbar inside its width', (
      tester,
    ) async {
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        platform: TargetPlatform.iOS,
        size: const Size(360, 800),
      );
      expect(
        find.byKey(const ValueKey('ios-calendar-toolbar')),
        findsOneWidget,
      );
      expect(find.byTooltip('지금 동기화'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('puts the iOS toolbar right below the safe area (#1307)', (
      tester,
    ) async {
      // Dynamic Island inset: the safe area already clears the status bar.
      tester.view.padding = const FakeViewPadding(top: 62);
      addTearDown(tester.view.resetPadding);
      for (final (platform, key) in [
        (TargetPlatform.iOS, 'ios-calendar-toolbar'),
        (TargetPlatform.android, 'android-calendar-toolbar'),
      ]) {
        await pumpToolbar(
          tester,
          connected: false,
          platform: platform,
          size: const Size(393, 852),
        );
        expect(tester.getTopLeft(find.byKey(ValueKey(key))).dy, 62);
        final period = tester.getRect(
          find.byKey(const ValueKey('calendar-period-button')),
        );
        expect(period.top, 62 + 4);
        expect(period.height, 44);
        for (final action in [
          tester.getRect(find.widgetWithText(TextButton, '오늘')),
          for (final tooltip in ['검색', '검색/필터', '설정'])
            tester.getRect(
              find.byWidgetPredicate(
                (widget) =>
                    widget is DailyIconAction && widget.tooltip == tooltip,
              ),
            ),
        ]) {
          expect(action.top, greaterThanOrEqualTo(62));
          expect(action.center.dy, closeTo(period.center.dy, 0.1));
        }
        await finish(tester);
      }
    });

    IconButton syncButton(WidgetTester tester) => tester.widget<IconButton>(
      find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is DailyIconAction && widget.tooltip == '지금 동기화',
        ),
        matching: find.byType(IconButton),
      ),
    );

    testWidgets('waits for an automatic recovery before it appears (#830)', (
      tester,
    ) async {
      final controller = await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
      );
      controller.setAutomaticRefreshing(true);
      await tester.pump();
      expect(find.byTooltip('지금 동기화'), findsNothing);
      // The recovery ended and the school still asks for a login.
      controller.setAutomaticRefreshing(false);
      await tester.pump();
      expect(find.byTooltip('지금 동기화'), findsOneWidget);
      expect(syncButton(tester).onPressed, isNotNull);
      await finish(tester);
    });

    testWidgets('never appears when an automatic recovery succeeds (#830)', (
      tester,
    ) async {
      final controller = await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        automaticRefreshing: true,
      );
      expect(find.byTooltip('지금 동기화'), findsNothing);
      controller.loginRecovered = true;
      controller.setAutomaticRefreshing(false);
      await tester.pump();
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets('stays disabled while the requested sync runs (#830)', (
      tester,
    ) async {
      final wait = Completer<void>();
      final refreshes = <bool>[];
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        refreshWait: wait,
        refreshes: refreshes,
      );
      final before = refreshes.length;
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pump();
      // The login state already cleared, but the user's request is running.
      expect(find.byTooltip('지금 동기화'), findsOneWidget);
      expect(syncButton(tester).onPressed, isNull);
      await tester.tap(find.byTooltip('지금 동기화'), warnIfMissed: false);
      await tester.pump();
      expect(refreshes.skip(before), [true]);
      wait.complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('지금 동기화'), findsNothing);
      await finish(tester);
    });

    testWidgets(
      'a sync of the previous school account does not hold the next one (#966)',
      (tester) async {
        final wait = Completer<void>();
        final controller = await pumpToolbar(
          tester,
          connected: false,
          needsLogin: true,
          integrationEnabled: true,
          refreshWait: wait,
        );
        await tester.tap(find.byTooltip('지금 동기화'));
        await tester.pump();
        expect(syncButton(tester).onPressed, isNull);

        final previous = controller.accountKey;
        final container = ProviderScope.containerOf(
          tester.element(find.byType(MonthCalendarPage)),
        );
        final settings = container.read(settingsRepositoryProvider);
        await settings.saveGoogleAccount(
          const GoogleAccount(email: 'next@example.com'),
        );
        await settings.saveAcademicProfile(
          const AcademicProfile(
            universityId: 'institution:academyinfo:0000117',
            universityName: '상명대학교',
            schoolKind: 'fourYear',
          ).withLmsConnection(enabled: true),
          expectedGoogleEmail: 'next@example.com',
        );
        container.read(appSettingsProvider.notifier).state = settings.load();
        // The next account's school also asks for a login.
        controller.needsLoginOverride = true;
        controller.setAutomaticRefreshing(false);
        await tester.pump();
        expect(controller.accountKey, isNot(previous));
        expect(syncButton(tester).onPressed, isNotNull);

        // The old result would describe the next account's state.
        wait.complete();
        await tester.pumpAndSettle();
        expect(find.text('학교에 연결하지 못했어요. 다시 시도해 주세요.'), findsNothing);
        expect(syncButton(tester).onPressed, isNotNull);
        await finish(tester);
      },
    );

    testWidgets('a refresh finishing after the screen is gone is harmless', (
      tester,
    ) async {
      final wait = Completer<void>();
      await pumpToolbar(
        tester,
        connected: false,
        needsLogin: true,
        integrationEnabled: true,
        refreshWait: wait,
      );
      await tester.tap(find.byTooltip('지금 동기화'));
      await tester.pump();
      await finish(tester);
      wait.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('filter sheet usage analytics (#153)', () {
    Future<(List<AnalyticsRecord>, _GatedSaveSettingsRepository)> pumpFilter(
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': CalendarViewMode.month.name,
      });
      final settingsRepository = _GatedSaveSettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final records = <AnalyticsRecord>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            productAnalyticsProvider.overrideWithValue(
              RecordingAnalytics(records),
            ),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      return (records, settingsRepository);
    }

    List<Object?> filterOutcomes(List<AnalyticsRecord> records) => [
      for (final record in records)
        if (record.name == AnalyticsEventName.featureUsed &&
            record.attributes['feature'] == 'filter')
          record.attributes['outcome'],
    ];

    Future<void> dismissSheet(WidgetTester tester) async {
      await tester.tapAt(const Offset(10, 10)); // the barrier
      await tester.pumpAndSettle();
    }

    testWidgets(
      'a switch dismissed before its save finishes is still applied',
      (tester) async {
        final (records, repository) = await pumpFilter(tester);
        await tester.tap(find.byIcon(Icons.tune_rounded).first);
        await tester.pumpAndSettle();
        repository.holdNextSave();
        // A failing expectation below must not leave the held save pending.
        addTearDown(repository.releaseSave);
        expect(repository.load().calendarDdayOnly, isFalse);
        await tester.tap(
          find.descendant(
            of: find.byType(SwitchListTile).first,
            matching: find.byType(Switch),
          ),
        );
        await tester.pump();
        await dismissSheet(tester); // the save has not completed yet
        expect(filterOutcomes(records), ['succeeded']);
        final heldSave = repository.heldSave;
        expect(heldSave, isNotNull);
        var saveFinished = false;
        unawaited(heldSave!.then((_) => saveFinished = true));
        await tester.pump();
        expect(saveFinished, isFalse);
        expect(repository.load().calendarDdayOnly, isFalse);
        repository.releaseSave();
        await tester.pumpAndSettle();
        expect(saveFinished, isTrue);
        expect(repository.load().calendarDdayOnly, isTrue);
        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('closing the sheet without a change is canceled', (
      tester,
    ) async {
      final (records, _) = await pumpFilter(tester);
      await tester.tap(find.byIcon(Icons.tune_rounded).first);
      await tester.pumpAndSettle();
      await dismissSheet(tester);
      expect(filterOutcomes(records), ['canceled']);
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets(
    'calendar filter save preserves a concurrent unrelated setting change',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': CalendarViewMode.month.name,
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = _ConcurrentCalendarSettingsRepository(
        preferences: preferences,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DailyApp)),
      );

      settingsRepository.injectThemeChangeBeforeNextSave();
      await tester.tap(find.byIcon(Icons.tune_rounded).first);
      await tester.pumpAndSettle();
      final ddaySwitch = find.descendant(
        of: find.byType(SwitchListTile).first,
        matching: find.byType(Switch),
      );
      expect(ddaySwitch, findsOneWidget);
      await tester.tap(ddaySwitch);
      await tester.pumpAndSettle();

      expect(settingsRepository.capturedChangedFrom, isNotNull);
      expect(settingsRepository.capturedChangedFrom!.calendarDdayOnly, isFalse);
      expect(settingsRepository.load().calendarDdayOnly, isTrue);
      expect(settingsRepository.load().themeMode, AppThemeMode.dark);
      expect(container.read(appSettingsProvider).themeMode, AppThemeMode.dark);

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _ConcurrentCalendarSettingsRepository extends SettingsRepository {
  _ConcurrentCalendarSettingsRepository({required super.preferences});

  var _injectThemeChange = false;
  AppSettings? capturedChangedFrom;

  void injectThemeChangeBeforeNextSave() {
    capturedChangedFrom = null;
    _injectThemeChange = true;
  }

  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) async {
    if (_injectThemeChange) {
      _injectThemeChange = false;
      capturedChangedFrom = changedFrom;
      final concurrentBase = load();
      await super.save(
        concurrentBase.copyWith(themeMode: AppThemeMode.dark),
        markSyncPending: false,
        changedFrom: concurrentBase,
      );
    }
    await super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }
}

/// A repository whose next save waits until [releaseSave] is called.
class _GatedSaveSettingsRepository extends SettingsRepository {
  _GatedSaveSettingsRepository({required super.preferences});

  // Kept until released so [releaseSave] can still reach a save already
  // waiting on it (#403).
  Completer<void>? _gate;
  bool _armed = false;

  /// The held save, set once it starts; completes after it is persisted.
  Future<void>? heldSave;

  void holdNextSave() {
    _gate = Completer<void>();
    _armed = true;
    heldSave = null;
  }

  void releaseSave() {
    final gate = _gate;
    _gate = null;
    _armed = false;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) {
    final gate = _gate;
    if (!_armed || gate == null) {
      return super.save(
        settings,
        markSyncPending: markSyncPending,
        changedFrom: changedFrom,
      );
    }
    _armed = false;
    return heldSave = gate.future.then(
      (_) => super.save(
        settings,
        markSyncPending: markSyncPending,
        changedFrom: changedFrom,
      ),
    );
  }
}

class _ToolbarLms extends LmsController {
  _ToolbarLms({
    required super.settings,
    required super.repository,
    required super.commands,
    required this.isConnected,
    required this.isNeedsLogin,
    required this.onRefresh,
    this.refreshWait,
    this.savedLogin,
  });
  final String? savedLogin;
  final bool Function() isConnected;
  final bool Function() isNeedsLogin;
  final void Function(bool force) onRefresh;
  final Completer<void>? refreshWait;
  @override
  bool get supported => true;
  @override
  bool get connected => isConnected();
  @override
  bool get needsLogin =>
      needsLoginOverride ?? (!loginRecovered && isNeedsLogin());
  @override
  String? get localLoginUsername => savedLogin;

  /// The login state of an account switched to during a test.
  bool? needsLoginOverride;

  /// The automatic recovery signed in again.
  var loginRecovered = false;
  @override
  Future<void> retryAutomaticLogin() async {
    onRefresh(true);
    retries += 1;
  }

  var retries = 0;
  @override
  Future<void> refresh({bool force = false}) async {
    onRefresh(force);
    await refreshWait?.future;
  }

  /// An automatic recovery the app started by itself, not the user.
  var automaticRefreshing = false;
  @override
  bool get refreshing => automaticRefreshing;

  void setAutomaticRefreshing(bool value) {
    automaticRefreshing = value;
    notifyListeners();
  }
}
