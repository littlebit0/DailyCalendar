import 'dart:async';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/calendar/calendar_event_ordering.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:daily/features/calendar/widgets/calendar_month_grid.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/events/presentation/event_completion_action.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';
import '../../support/page_button.dart';

/// The month view in the app.
void main() {
  setUpDailyApp();

  for (final system in [1.0, 1.35, 2.0, 3.1]) {
    testWidgets('phone month calendar applies device text size $system', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = system;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
        'appTextSize': AppTextSize.large.name,
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);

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

      final context = tester.element(
        find.byKey(const ValueKey('android-calendar-toolbar')),
      );
      expect(
        MediaQuery.textScalerOf(context).scale(10),
        closeTo(10 * (system > 1.3 ? 1.3 : system), 1e-9),
      );
      expect(tester.takeException(), isNull);

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test('Android and Windows expose the adjacent-month date setting', () {
    expect(supportsAdjacentMonthDateSetting(TargetPlatform.android), isTrue);
    expect(supportsAdjacentMonthDateSetting(TargetPlatform.windows), isTrue);
    expect(supportsAdjacentMonthDateSetting(TargetPlatform.linux), isTrue);
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets('$platform daily date placement and calendar holiday colors', (
      tester,
    ) async {
      tester.view.physicalSize = platform == TargetPlatform.macOS
          ? const Size(1440, 900)
          : const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = platform;
      try {
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'defaultCalendarView': 'day',
        });
        final preferences = await SharedPreferences.getInstance();
        final repository = SettingsRepository(preferences: preferences);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(repository),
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
        final desktop = platform == TargetPlatform.macOS;
        Color? numberColor(Finder day, DateTime date) => tester
            .widget<Text>(
              find
                  .descendant(of: day, matching: find.text('${date.day}'))
                  .hitTestable()
                  .first,
            )
            .style!
            .color;
        final base = container.read(appSettingsProvider);
        final settings = base.copyWith(
          categories: [
            for (final category in base.categories)
              category.id == EventCategory.holiday.id
                  ? category.copyWith(colorValue: 0xff10b981)
                  : category,
          ],
        );
        for (final dark in [false, true]) {
          for (final (date, weekday, color) in [
            (
              DateTime(2026, 9, 5),
              '토요일',
              dark ? const Color(0xff60a5fa) : const Color(0xff2563eb),
            ),
            (
              DateTime(2026, 9, 6),
              '일요일',
              dark ? const Color(0xfff87171) : const Color(0xffb91c1c),
            ),
            (DateTime(2026, 3, 2), '월요일', const Color(0xff10b981)),
          ]) {
            container.read(selectedDateProvider.notifier).state = date;
            container.read(visibleMonthProvider.notifier).state = DateTime(
              date.year,
              date.month,
            );
            await tester.pumpAndSettle();
            container.read(appSettingsProvider.notifier).state = settings
                .copyWith(
                  themeMode: dark ? AppThemeMode.dark : AppThemeMode.light,
                  weekDayLayoutMode: WeekDayLayoutMode.list,
                );
            await tester.pumpAndSettle();
            // The strip above the day, or the month in the side bar.
            final dayCell = find.byKey(
              ValueKey(
                '${desktop ? 'side-bar-day' : 'week-strip'}'
                '-${date.year}-${date.month}-${date.day}',
              ),
            );
            expect(numberColor(dayCell, date), color);
            container.read(appSettingsProvider.notifier).state = container
                .read(appSettingsProvider)
                .copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule);
            await tester.pumpAndSettle();
            expect(numberColor(dayCell, date), color);
            final text = tester.widget<Text>(
              find.descendant(
                of: find.byKey(const ValueKey('calendar-period-button')),
                matching: find.byType(Text),
              ),
            );
            expect(
              text.textSpan!.toPlainText(),
              '${date.month}월 ${date.day}일 '
              '${date.year == DateTime.now().year ? '' : '${date.year} · '}'
              '$weekday',
            );
            expect(text.style!.color, isNot(color));
            expect(
              find.byKey(
                ValueKey(
                  'schedule-day-header-${date.year}-${date.month}-${date.day}',
                ),
              ),
              findsNothing,
            );
            if (desktop) {
              final sidebarLabel = tester.widget<Text>(
                find.byKey(const ValueKey('event-details-date-label')),
              );
              expect(sidebarLabel.data, contains(weekday));
              expect(sidebarLabel.style!.color, isNot(color));
            }
            expect(tester.takeException(), isNull);
          }
        }
        container.read(calendarViewModeProvider.notifier).state =
            CalendarViewMode.week;
        container.read(selectedDateProvider.notifier).state = DateTime(
          2026,
          3,
          2,
        );
        container.read(appSettingsProvider.notifier).state = settings.copyWith(
          weekDayLayoutMode: WeekDayLayoutMode.list,
        );
        await tester.pumpAndSettle();
        expect(
          desktop
              ? tester
                    .widget<Text>(
                      find
                          .byKey(const ValueKey('week-list-weekday-2026-3-2'))
                          .hitTestable()
                          .first,
                    )
                    .style!
                    .color
              : numberColor(
                  find.byKey(const ValueKey('week-day-panel-2026-3-2')),
                  DateTime(2026, 3, 2),
                ),
          const Color(0xff10b981),
        );
        container.read(appSettingsProvider.notifier).state = settings.copyWith(
          weekDayLayoutMode: WeekDayLayoutMode.schedule,
        );
        await tester.pumpAndSettle();
        expect(
          numberColor(
            find.byKey(const ValueKey('schedule-day-header-2026-3-2')),
            DateTime(2026, 3, 2),
          ),
          const Color(0xff10b981),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets(
      '$platform completing toggles only its event across calendar and detail entries',
      (tester) async {
        tester.view.physicalSize =
            platform == TargetPlatform.macOS ||
                platform == TargetPlatform.windows
            ? const Size(1440, 900)
            : const Size(393, 852);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
        final preferences = await SharedPreferences.getInstance();
        final settings = SettingsRepository(preferences: preferences);
        final date = DateTime(2026, 9, 7);
        CalendarEvent event(String id, {bool allDay = false}) => CalendarEvent(
          id: id,
          title: '동일 제목',
          startAt: date.add(Duration(hours: allDay ? 0 : 9)),
          endAt: date.add(Duration(hours: allDay ? 24 : 10)),
          allDay: allDay,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: date,
          updatedAt: date,
        );
        final repository = _CompletionEventRepository([
          event('double-first'),
          event('double-other'),
          event('double-all-day', allDay: true),
        ]);
        addTearDown(() => unawaited(repository.close()));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settings),
              notificationServiceProvider.overrideWithValue(FakeNotification()),
              syncServiceProvider.overrideWithValue(FakeSync()),
              eventRepositoryProvider.overrideWithValue(repository),
              eventCommandServiceProvider.overrideWithValue(
                EventCommandService(
                  repository: repository,
                  settingsRepository: settings,
                  notificationService: FakeNotification(),
                  syncService: FakeSync(),
                ),
              ),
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
        container.read(visibleMonthProvider.notifier).state = DateTime(2026, 9);
        container.read(selectedDateProvider.notifier).state = date;
        await tester.pumpAndSettle();
        Finder action(String id, {Finder? within}) {
          final finder = find.byWidgetPredicate(
            (w) => w is EventCompletionAction && w.event.id == id,
          );
          return (within == null
                  ? finder
                  : find.descendant(of: within, matching: finder))
              .hitTestable()
              .first;
        }

        final desktop =
            platform == TargetPlatform.macOS ||
            platform == TargetPlatform.windows;

        /// Double-taps [target], or taps the circle of a row in a list.
        Future<void> toggle(
          Finder target,
          String id,
          bool expected, {
          bool circle = false,
        }) async {
          final kind =
              platform == TargetPlatform.macOS ||
                  platform == TargetPlatform.windows
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch;
          await tester.tap(target, kind: kind);
          if (!circle) {
            await tester.pump(const Duration(milliseconds: 60));
            await tester.tap(target, kind: kind);
          }
          await tester.pumpAndSettle();
          expect((await repository.findById(id))!.completed, expected);
          expect((await repository.findById('double-other'))!.completed, false);
          expect(
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_EventDetailSheet',
            ),
            findsNothing,
          );
        }

        Finder circleOf(String id, {required Finder within}) => find
            .descendant(
              of: within,
              matching: find.byKey(ValueKey('event-complete-$id')),
            )
            .hitTestable()
            .first;

        for (final (mode, layout) in [
          (CalendarViewMode.month, WeekDayLayoutMode.list),
          (CalendarViewMode.week, WeekDayLayoutMode.list),
          (CalendarViewMode.day, WeekDayLayoutMode.list),
          (CalendarViewMode.week, WeekDayLayoutMode.schedule),
          (CalendarViewMode.day, WeekDayLayoutMode.schedule),
        ]) {
          // Rows of these lists have a circle instead of the double tap.
          final rows =
              layout == WeekDayLayoutMode.list &&
              (mode == CalendarViewMode.day ||
                  mode == CalendarViewMode.week && !desktop);
          container.read(calendarViewModeProvider.notifier).state = mode;
          container.read(appSettingsProvider.notifier).state = container
              .read(appSettingsProvider)
              .copyWith(weekDayLayoutMode: layout);
          await tester.pumpAndSettle();
          final region = find.byKey(
            ValueKey('${mode.name}-pointer-navigation'),
          );
          await toggle(
            rows
                ? circleOf('double-first', within: region)
                : action('double-first', within: region),
            'double-first',
            true,
            circle: rows,
          );
          expect(
            find.byType(BottomSheet),
            findsNothing,
            reason: '$mode/$layout completing must not open day details',
          );
          await toggle(
            rows
                ? circleOf('double-first', within: region)
                : action('double-first', within: region),
            'double-first',
            false,
            circle: rows,
          );
          if (layout == WeekDayLayoutMode.schedule) {
            await toggle(
              action('double-all-day', within: region),
              'double-all-day',
              true,
            );
            await toggle(
              action('double-all-day', within: region),
              'double-all-day',
              false,
            );
          }
        }
        container.read(calendarViewModeProvider.notifier).state =
            CalendarViewMode.month;
        await tester.pumpAndSettle();
        // One tap still selects the day.
        await tester.tap(
          action(
            'double-first',
            within: find.byKey(const ValueKey('month-pointer-navigation')),
          ),
        );
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        for (final completed in [true, false]) {
          await toggle(
            circleOf('double-first', within: find.byType(EventDetailsPanel)),
            'double-first',
            completed,
            circle: true,
          );
        }
        if (find.byType(BottomSheet).evaluate().isNotEmpty) {
          await tester.tapAt(const Offset(15, 150));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('검색').first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '동일 제목');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        // A wide window lists the results above the calendar, a phone on a page.
        final results = desktop
            ? find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_InlineSearchPanel',
              )
            : find.byKey(const ValueKey('design-search-page'));
        for (final completed in [true, false]) {
          await toggle(
            desktop
                ? action('double-first', within: results)
                : circleOf('double-first', within: results),
            'double-first',
            completed,
            circle: !desktop,
          );
        }
        expect(find.byType(TextField), findsWidgets);
        await tester.tap(
          desktop ? find.byTooltip('검색 닫기').first : find.text('닫기'),
        );
        await tester.pumpAndSettle();
        await tester.tap(pageButton('빠른 보기'));
        await tester.pumpAndSettle();
        for (final completed in [true, false]) {
          await toggle(
            circleOf(
              'double-first',
              within: find.byKey(const ValueKey('quick-todo-double-first')),
            ),
            'double-first',
            completed,
            circle: true,
          );
        }
        await tester.tap(
          find.byKey(const ValueKey('quick-todo-open-double-first')),
        );
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_EventDetailSheet',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'completion gesture preserves protected records and retries failed saves',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final date = DateTime(2026, 9, 7, 9);
      final event = CalendarEvent(
        id: 'protected-completion',
        title: '일정',
        startAt: date,
        endAt: date.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: date,
        updatedAt: date,
      );
      final repository = _CompletionEventRepository([event]);
      addTearDown(() => unawaited(repository.close()));
      final container = ProviderContainer(
        overrides: [
          universityRegionsFromAsset(),
          eventRepositoryProvider.overrideWithValue(repository),
          eventCommandServiceProvider.overrideWithValue(
            EventCommandService(
              repository: repository,
              settingsRepository: settings,
              notificationService: FakeNotification(),
              syncService: FakeSync(),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      var opened = 0;
      Future<void> show(CalendarEvent displayed) => tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: EventCompletionAction(
                  event: displayed,
                  builder: (onDoubleTap) => GestureDetector(
                    onTap: () => opened++,
                    onDoubleTap: onDoubleTap,
                    child: const SizedBox(
                      width: 200,
                      height: 80,
                      child: Text('일정'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> doubleTap() async {
        await tester.tap(find.text('일정'));
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tap(find.text('일정'));
        await tester.pumpAndSettle();
      }

      for (final protected in [
        event.copyWith(readOnly: true),
        event.copyWith(holiday: true),
        event.copyWith(systemEvent: true),
      ]) {
        await show(protected);
        await doubleTap();
        expect((await repository.findById(event.id))!.completed, false);
      }
      expect(opened, 6);
      await repository.save(event.copyWith(readOnly: true));
      await show(event);
      await doubleTap();
      expect((await repository.findById(event.id))!.completed, false);
      await repository.save(event.copyWith(deletedAt: date));
      await doubleTap();
      expect((await repository.findById(event.id))!.completed, false);
      await repository.save(event.copyWith(completed: true));
      await doubleTap();
      expect(
        (await repository.findById(event.id))!.completed,
        false,
        reason: 'Toggle the current record, not stale search completion state',
      );
      repository.failNextSave = true;
      await doubleTap();
      expect((await repository.findById(event.id))!.completed, false);
      expect(find.byType(SnackBar), findsOneWidget);
      await doubleTap();
      expect((await repository.findById(event.id))!.completed, true);
      expect(opened, 6);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'completion gesture changes only the selected recurring occurrence',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final date = DateTime(2026, 9, 7, 9);
      final source = CalendarEvent(
        id: 'series-completion',
        title: '반복 일정',
        startAt: date,
        endAt: date.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: date,
        updatedAt: date,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      final occurrence = source.copyWith(
        occurrenceId: 'series-completion@2026-09-08',
        startAt: date.add(const Duration(days: 1)),
        endAt: date.add(const Duration(days: 1, hours: 1)),
      );
      final repository = _CompletionEventRepository([source]);
      addTearDown(() => unawaited(repository.close()));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            eventRepositoryProvider.overrideWithValue(repository),
            eventCommandServiceProvider.overrideWithValue(
              EventCommandService(
                repository: repository,
                settingsRepository: settings,
                notificationService: FakeNotification(),
                syncService: FakeSync(),
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: EventCompletionAction(
                  event: occurrence,
                  builder: (onDoubleTap) => GestureDetector(
                    onDoubleTap: onDoubleTap,
                    child: const Text('반복 일정'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('반복 일정'));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.text('반복 일정'));
      await tester.pumpAndSettle();
      final series = (await repository.findById(source.id))!;
      expect(series.completed, false);
      expect(series.recurrence.excludedDates, [DateTime(2026, 9, 8)]);
      final detached = (await repository.search(
        '반복 일정',
      )).singleWhere((e) => e.id != source.id);
      expect(detached.completed, true);
      expect(detached.startAt, occurrence.startAt);
      expect(detached.occurrenceId, isNull);
      expect(detached.recurrence.isRepeating, false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('macOS event feedback follows the month and sidebar surfaces', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final now = DateTime.now();
    final event = CalendarEvent(
      id: 'adaptive-feedback-event',
      title: '표면에 맞는 일정',
      startAt: DateTime(now.year, now.month, 12, 9),
      endAt: DateTime(now.year, now.month, 12, 10),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            PendingSaveStreamingEventRepository([event]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    final calendarSurface = find.byKey(
      const ValueKey('calendar-content-repaint-boundary'),
    );
    final calendarEvent = find
        .descendant(
          of: calendarSurface,
          matching: find.byKey(
            const ValueKey('calendar-month-event-drag-adaptive-feedback-event'),
          ),
        )
        .first;
    final sidebar = find.byKey(const ValueKey('calendar-event-sidebar'));
    expect(calendarEvent, findsOneWidget);
    expect(sidebar, findsOneWidget);

    final gesture = await tester.startGesture(
      tester.getCenter(calendarEvent),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 360));
    final feedback = find.byKey(
      const ValueKey('calendar-event-drag-feedback-adaptive-feedback-event'),
    );
    expect(feedback, findsOneWidget);
    final monthFeedbackSize = tester.getSize(feedback);

    await gesture.moveTo(tester.getCenter(sidebar));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 85));
    expect(
      tester.getSize(feedback).height,
      greaterThan(monthFeedbackSize.height),
    );
    expect(tester.getSize(feedback).height, lessThan(76));
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.getSize(feedback), const Size(328, 76));
    await gesture.moveTo(tester.getCenter(calendarEvent));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 85));
    expect(
      tester.getSize(feedback).height,
      greaterThan(monthFeedbackSize.height),
    );
    expect(tester.getSize(feedback).height, lessThan(76));
    await tester.pump(const Duration(milliseconds: 220));
    expect(tester.getSize(feedback), monthFeedbackSize);

    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(feedback, findsNothing);

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('dragging a multi-day event by one of its days (#1365)', () {
    // Monday to Wednesday, and Friday to Tuesday across two week rows.
    final trip = _multiDayEvent('trip', DateTime(2026, 9, 14), 3);
    final crossWeek = _multiDayEvent('cross-week', DateTime(2026, 9, 18), 5);

    Future<(List<CalendarEvent>, SettingsRepository)> pumpApp(
      WidgetTester tester, {
      required TargetPlatform platform,
      required Size size,
      required List<CalendarEvent> events,
      required int selectedDay,
      String view = 'month',
      String layout = 'list',
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': view,
        'weekDayLayoutMode': layout,
        'calendarShowHolidays': false,
      });
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final repository = StreamingEventRepository(events);
      // Records the drop's save without the app's follow-up work.
      final commands = GatedSaveCommands(repository, settings)..gate.complete();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            visibleMonthProvider.overrideWith((ref) => DateTime(2026, 9)),
            selectedDateProvider.overrideWith(
              (ref) => DateTime(2026, 9, selectedDay),
            ),
            eventRepositoryProvider.overrideWithValue(repository),
            eventCommandServiceProvider.overrideWithValue(commands),
            googleDriveAuthServiceProvider.overrideWithValue(
              FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      return (commands.saved, settings);
    }

    Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
      final gesture = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(to);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(activeCalendarEventDrag.value, isNull);
    }

    Future<void> close(WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    }

    Finder monthCell(int day) =>
        find.byKey(ValueKey('day-cell-2026-9-$day')).hitTestable().first;

    void expectSpan(CalendarEvent event, int first, int endExclusive) {
      expect(event.startAt, DateTime(2026, 9, first));
      expect(event.endAt, DateTime(2026, 9, endExclusive));
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      for (final day in [14, 15, 16]) {
        testWidgets('$platform list of day $day only changes its order', (
          tester,
        ) async {
          final other = _multiDayEvent('other', DateTime(2026, 9, day), 1);
          final (saved, settings) = await pumpApp(
            tester,
            platform: platform,
            size: platform == TargetPlatform.iOS
                ? const Size(393, 852)
                : const Size(1440, 900),
            events: [trip, other],
            selectedDay: day,
          );
          if (platform == TargetPlatform.iOS) {
            // The middle of the cell may be under the line of the event.
            final cell = find
                .byKey(ValueKey('day-cell-2026-9-$day'))
                .hitTestable(at: const Alignment(0, -0.9))
                .first;
            await tester.tapAt(
              tester.getRect(cell).topCenter + const Offset(0, 4),
            );
            await tester.pumpAndSettle();
          }
          final source = find.byKey(const ValueKey('event-drag-trip'));
          final target = find.byKey(const ValueKey('event-drag-other'));

          final inPlace = tester.getCenter(source);
          await drag(tester, inPlace, inPlace);
          expect(saved, isEmpty);

          final sourceRect = tester.getRect(source);
          final targetRect = tester.getRect(target);
          final below = targetRect.top > sourceRect.top;
          await drag(
            tester,
            sourceRect.center,
            Offset(
              targetRect.center.dx,
              below ? targetRect.bottom - 2 : targetRect.top + 2,
            ),
          );
          expect(saved, isEmpty);
          final orders = settings.load().calendarManualEventOrders;
          expect(orders.keys, ['2026-09-$day']);
          expect(
            orders.values.single.eventKeys,
            below ? ['other', 'trip'] : ['trip', 'other'],
          );
          await close(tester);
        });
      }
    }

    testWidgets('month bar moves by the days between grab and drop', (
      tester,
    ) async {
      final (saved, settings) = await pumpApp(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1440, 900),
        events: [trip, crossWeek],
        selectedDay: 1,
      );
      Offset at(String id, int day) => Offset(
        tester.getCenter(monthCell(day)).dx,
        tester
            .getCenter(
              find.byKey(
                ValueKey(
                  'event-span-$id-2026-9-${day - DateTime(2026, 9, day).weekday % 7}',
                ),
              ),
            )
            .dy,
      );

      for (final day in [14, 15, 16]) {
        await drag(tester, at('trip', day), at('trip', day));
      }
      // The very edge of a day still belongs to the cell it is dropped on.
      final edge = Offset(
        tester.getRect(monthCell(15)).left + 1,
        at('trip', 15).dy,
      );
      await drag(tester, edge, edge);
      await drag(tester, at('cross-week', 21), at('cross-week', 21));
      expect(saved, isEmpty);

      final orders = settings.load().calendarManualEventOrders;
      await drag(tester, at('trip', 15), tester.getCenter(monthCell(16)));
      expectSpan(saved.removeLast(), 15, 18);
      // The 15th still shows the event, so its order is not rewritten.
      expect(
        settings.load().calendarManualEventOrders['2026-09-15']!.updatedAt,
        orders['2026-09-15']!.updatedAt,
      );
      await drag(tester, at('trip', 16), tester.getCenter(monthCell(15)));
      expectSpan(saved.removeLast(), 13, 16);
      await drag(tester, at('trip', 14), tester.getCenter(monthCell(16)));
      expectSpan(saved.removeLast(), 16, 19);
      // Grabbed on the second week row, then on the first.
      await drag(tester, at('cross-week', 21), tester.getCenter(monthCell(23)));
      expectSpan(saved.removeLast(), 20, 25);
      await drag(tester, at('cross-week', 19), tester.getCenter(monthCell(21)));
      expectSpan(saved.removeLast(), 20, 25);
      expect(saved, isEmpty);

      // The preview shows the days the drop would save.
      final gesture = await tester.startGesture(at('trip', 15));
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(tester.getCenter(monthCell(16)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      final preview = tester.getRect(
        find.byKey(const ValueKey('event-span-trip-2026-9-13-preview')),
      );
      expect(preview.left, closeTo(tester.getRect(monthCell(15)).left, 6));
      expect(preview.right, closeTo(tester.getRect(monthCell(17)).right, 6));
      await gesture.cancel();
      await tester.pumpAndSettle();
      await close(tester);
    });

    testWidgets('week list moves by the days between grab and drop', (
      tester,
    ) async {
      final (saved, _) = await pumpApp(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1440, 900),
        events: [trip],
        selectedDay: 15,
        view: 'week',
      );
      Offset at(int day) => tester.getCenter(
        find.byKey(ValueKey('week-event-drag-trip@2026-09-$day')),
      );
      for (final day in [14, 15, 16]) {
        await drag(tester, at(day), at(day));
      }
      expect(saved, isEmpty);
      await drag(
        tester,
        at(15),
        tester.getCenter(
          find.byKey(const ValueKey('week-day-panel-2026-9-17')),
        ),
      );
      expectSpan(saved.single, 16, 19);
      await close(tester);
    });

    testWidgets('all-day row moves by the days between grab and drop', (
      tester,
    ) async {
      final (saved, _) = await pumpApp(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1440, 900),
        events: [trip],
        selectedDay: 15,
        view: 'week',
        layout: 'schedule',
      );
      Offset at(int day) => Offset(
        tester
            .getCenter(find.byKey(ValueKey('schedule-day-header-2026-9-$day')))
            .dx,
        tester
            .getCenter(find.byKey(const ValueKey('schedule-all-day-span-trip')))
            .dy,
      );
      for (final day in [14, 15, 16]) {
        await drag(tester, at(day), at(day));
      }
      expect(saved, isEmpty);
      await drag(tester, at(15), at(16));
      expectSpan(saved.removeLast(), 15, 18);
      // The date header above the row is a drop target too.
      await drag(
        tester,
        at(16),
        tester.getCenter(
          find.byKey(const ValueKey('schedule-day-header-2026-9-18')),
        ),
      );
      expectSpan(saved.single, 16, 19);
      await close(tester);
    });

    testWidgets('day schedule keeps the dates of an event dropped in place', (
      tester,
    ) async {
      final (saved, _) = await pumpApp(
        tester,
        platform: TargetPlatform.iOS,
        size: const Size(393, 852),
        events: [trip],
        selectedDay: 15,
        view: 'day',
        layout: 'schedule',
      );
      final center = tester.getCenter(
        find.byKey(const ValueKey('schedule-lasting-drag-trip')),
      );
      await drag(tester, center, center);
      expect(saved, isEmpty);
      await close(tester);
    });

    testWidgets('sidebar row dropped on its own day of the schedule stays', (
      tester,
    ) async {
      final night = _multiDayEvent('night', DateTime(2026, 9, 14), 1).copyWith(
        startAt: DateTime(2026, 9, 14, 22),
        endAt: DateTime(2026, 9, 15, 6),
        allDay: false,
      );
      final (saved, _) = await pumpApp(
        tester,
        // An upright tablet has the day below the hours of the week.
        platform: TargetPlatform.iOS,
        size: const Size(834, 1194),
        events: [night],
        selectedDay: 15,
        view: 'week',
        layout: 'schedule',
      );
      final source = tester.getCenter(
        find.byKey(const ValueKey('event-drag-night')),
      );
      Offset column(int day) => Offset(
        tester
            .getCenter(find.byKey(ValueKey('schedule-day-header-2026-9-$day')))
            .dx,
        tester
            .getCenter(find.byKey(const ValueKey('schedule-time-scroll')).first)
            .dy,
      );
      await drag(tester, source, column(15));
      expect(saved, isEmpty);
      await drag(tester, source, column(16));
      expect(saved.single.startAt, DateTime(2026, 9, 15, 22));
      expect(saved.single.endAt, DateTime(2026, 9, 16, 6));
      await close(tester);
    });
  });

  testWidgets('swiping the monthly calendar moves to the next month', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);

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
    final startMonth = container.read(visibleMonthProvider);

    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(
      container.read(visibleMonthProvider),
      DateTime(startMonth.year, startMonth.month + 1),
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'vertical month drag skips blanks and continues into the next month',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 754);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          monthNavigationMode: MonthNavigationMode.vertical,
        ),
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
      container.read(selectedDateProvider.notifier).state = DateTime(
        2026,
        8,
        31,
      );
      container.read(visibleMonthProvider.notifier).state = DateTime(2026, 8);
      await tester.pumpAndSettle();

      final list = find.byKey(const ValueKey('continuous-month-scroll'));
      await tester.drag(list, const Offset(0, -360));
      await tester.pumpAndSettle();

      final august = find.byKey(const ValueKey('continuous-month-2026-8'));
      final september = find.byKey(const ValueKey('continuous-month-2026-9'));
      final august31 = find.descendant(
        of: august,
        matching: find.byKey(const ValueKey('day-cell-2026-8-31')),
      );
      final september2 = find.descendant(
        of: september,
        matching: find.byKey(const ValueKey('day-cell-2026-9-2')),
      );
      expect(august31, findsOneWidget);
      expect(september2, findsOneWidget);

      final drag = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await drag.down(tester.getCenter(august31));
      await drag.moveTo(tester.getCenter(september2));
      await tester.pump();
      final rangedGrids = tester
          .widgetList<CalendarMonthGrid>(find.byType(CalendarMonthGrid))
          .where(
            (grid) =>
                grid.externalRangeStart != null &&
                grid.externalRangeEnd != null,
          )
          .toList();
      expect(rangedGrids, isNotEmpty);
      expect(rangedGrids.first.externalRangeStart, DateTime(2026, 8, 31));
      expect(rangedGrids.first.externalRangeEnd, DateTime(2026, 9, 2));
      expect(
        find.byKey(const ValueKey('selected-range-2026-8-30')),
        findsWidgets,
      );
      await drag.up();
      await tester.pumpAndSettle();

      expect(find.byType(EventEditorDialog), findsOneWidget);
      final editor = tester.widget<EventEditorDialog>(
        find.byType(EventEditorDialog),
      );
      expect(editor.initialDate, DateTime(2026, 8, 31));
      expect(editor.initialEndDate, DateTime(2026, 9, 2));

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('vertical month position stays fixed while search opens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 754);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'defaultCalendarView': 'month',
    });
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    await settingsRepository.save(
      settingsRepository.load().copyWith(
        monthNavigationMode: MonthNavigationMode.vertical,
      ),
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

    ListView monthList() => tester.widget<ListView>(
      find.byKey(const ValueKey('continuous-month-scroll')),
    );

    final initialList = monthList();
    initialList.controller!.jumpTo(
      initialList.controller!.offset + initialList.itemExtent! * 2.25,
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DailyApp)),
    );
    final monthBeforeSearch = container.read(visibleMonthProvider);
    final settledList = monthList();
    final itemExtentBefore = settledList.itemExtent!;
    final logicalOffsetBefore =
        settledList.controller!.offset / settledList.itemExtent!;

    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();

    final resizedList = monthList();
    final logicalOffsetAfter =
        resizedList.controller!.offset / resizedList.itemExtent!;
    expect(container.read(visibleMonthProvider), monthBeforeSearch);
    expect(resizedList.itemExtent, itemExtentBefore);
    expect(logicalOffsetAfter, closeTo(logicalOffsetBefore, 0.01));

    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'vertical month scroll is not pulled back by mid-scroll rebuilds',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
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
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          monthNavigationMode: MonthNavigationMode.vertical,
        ),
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
      container.read(selectedDateProvider.notifier).state = DateTime(
        2026,
        8,
        10,
      );
      container.read(visibleMonthProvider.notifier).state = DateTime(2026, 8);
      await tester.pumpAndSettle();

      final listFinder = find.byKey(const ValueKey('continuous-month-scroll'));
      final controller = tester.widget<ListView>(listFinder).controller!;
      final itemExtent = tester.widget<ListView>(listFinder).itemExtent!;
      final startOffset = controller.offset;

      // Hold a drag across several months, then let the page rebuild while the
      // finger is still down (as async event loads or a caught fling do).
      final gesture = await tester.startGesture(tester.getCenter(listFinder));
      for (var i = 0; i < 30; i += 1) {
        await gesture.moveBy(Offset(0, -itemExtent / 10));
        await tester.pump(const Duration(milliseconds: 8));
      }
      final draggedOffset = controller.offset;
      expect(draggedOffset - startOffset, greaterThan(itemExtent * 2.5));

      (tester.element(find.byType(MonthCalendarPage)) as StatefulElement)
          .markNeedsBuild();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.offset, closeTo(draggedOffset, 1));

      await gesture.moveBy(Offset(0, -itemExtent / 10));
      await tester.pump();
      expect(controller.offset, greaterThan(draggedOffset));
      await gesture.up();
      await tester.pumpAndSettle();
      final settledMonth = container.read(visibleMonthProvider);
      expect(settledMonth.isAfter(DateTime(2026, 10)), isTrue);

      // An explicit request (Today) for the last reported month still stops a
      // fling that is carrying the calendar into later months.
      await tester.fling(listFinder, Offset(0, -itemExtent), 4000);
      await tester.pump(const Duration(milliseconds: 50));
      container.read(selectedDateProvider.notifier).state = DateTime(
        settledMonth.year,
        settledMonth.month,
        2,
      );
      await tester.pumpAndSettle();
      expect(container.read(visibleMonthProvider), settledMonth);
      final settledList = tester.widget<ListView>(listFinder);
      final settledPages = settledList.controller!.offset / itemExtent;
      expect(settledPages, closeTo(settledPages.roundToDouble(), 0.001));

      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'month grid drop orders the day by the rows shown under a search (#860)',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
      });
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, 10);
      CalendarEvent eventOn(DateTime day, String id, String title, int hour) =>
          CalendarEvent(
            id: id,
            title: title,
            startAt: DateTime(day.year, day.month, day.day, hour),
            endAt: DateTime(day.year, day.month, day.day, hour + 1),
            allDay: false,
            category: EventCategory.basic,
            colorValue: EventCategory.basic.colorValue,
            createdAt: now,
            updatedAt: now,
          );
      final shownFirst = eventOn(day, 'search-drop-shown', '팀 회의', 9);
      final moving = eventOn(day, 'search-drop-moving', '이동 회의', 10);
      // Filtered out by the search, so the drop must not order it.
      final hiddenTarget = eventOn(day, 'search-drop-hidden', '점심 약속', 8);
      final eventRepository = RecordingStreamingEventRepository([
        shownFirst,
        moving,
        hiddenTarget,
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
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
      container.read(calendarSearchQueryProvider.notifier).state = '회의';
      await tester.pumpAndSettle();

      final flag = find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'event-span-${moving.id}-',
                ),
          )
          .hitTestable();
      expect(flag, findsOneWidget);
      final shownFlag = find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'event-span-${shownFirst.id}-',
                ),
          )
          .hitTestable();
      final shownRect = tester.getRect(shownFlag);
      final gesture = await tester.startGesture(tester.getCenter(flag));
      await tester.pump(const Duration(milliseconds: 360));
      await gesture.moveTo(Offset(shownRect.center.dx, shownRect.top + 1));
      await tester.pump(const Duration(milliseconds: 150));
      await gesture.moveBy(const Offset(0, 1));
      await tester.pump(const Duration(milliseconds: 150));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(eventRepository.savedEvents, isEmpty);
      // The hidden row keeps its time slot instead of being pinned by a
      // drop the user made without seeing it.
      expect(
        container
            .read(appSettingsProvider)
            .calendarManualEventOrders[calendarDateKey(day)]
            ?.eventKeys,
        [moving.id, shownFirst.id],
      );

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('canceling an event drag restores the lifted event in place', (
    tester,
  ) async {
    final now = DateTime.now();
    final event = CalendarEvent(
      id: 'cancel-drag-event',
      title: '취소 복귀 일정',
      startAt: now,
      endAt: now.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              child: CalendarEventDraggable(
                key: const ValueKey('cancel-event-drag'),
                event: event,
                child: const Material(
                  child: SizedBox(
                    height: 64,
                    child: Center(child: Text('취소 복귀 일정')),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final draggable = find.byKey(const ValueKey('cancel-event-drag'));
    final gesture = await tester.startGesture(tester.getCenter(draggable));
    await tester.pump(const Duration(milliseconds: 350));

    final feedback = find.byKey(
      const ValueKey('calendar-event-drag-feedback-cancel-drag-event'),
    );
    expect(feedback, findsOneWidget);
    expect(
      tester
          .widget<Opacity>(
            find.descendant(of: draggable, matching: find.byType(Opacity)),
          )
          .opacity,
      0,
    );

    await gesture.moveBy(const Offset(120, -80));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(feedback, findsNothing);
    expect(find.text('취소 복귀 일정'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _CompletionEventRepository extends StreamingEventRepository {
  _CompletionEventRepository(super.events);
  final _changes = StreamController<void>.broadcast();
  bool failNextSave = false;
  Future<void> close() => _changes.close();

  @override
  Future<void> save(CalendarEvent event) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('save failed');
    }
    final index = storedEvents.indexWhere((e) => e.id == event.id);
    if (index < 0) {
      storedEvents.add(event);
    } else {
      storedEvents[index] = event;
    }
    _changes.add(null);
  }

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {
    for (final event in events) {
      await save(event);
    }
  }

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> incoming, {
    required RestoredEventResolver resolve,
  }) async {
    final next = {for (final event in storedEvents) event.id: event};
    final mutations = <EventRestoreMutation>[];
    for (final event in incoming) {
      final previous = next[event.id];
      final current = resolve(previous, event);
      next[current.id] = current;
      mutations.add(EventRestoreMutation(previous: previous, current: current));
    }
    if (failNextSave) {
      failNextSave = false;
      throw StateError('save failed');
    }
    storedEvents
      ..clear()
      ..addAll(next.values);
    _changes.add(null);
    return mutations;
  }

  @override
  Future<List<CalendarEvent>> search(String query) async =>
      storedEvents.where((e) => e.title.contains(query)).toList();

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime start,
    DateTime end,
  ) async* {
    List<CalendarEvent> snapshot() => storedEvents
        .where(
          (e) =>
              e.deletedAt == null &&
              e.startAt.isBefore(end) &&
              e.endAt.isAfter(start),
        )
        .toList();
    yield snapshot();
    await for (final _ in _changes.stream) {
      yield snapshot();
    }
  }
}

CalendarEvent _multiDayEvent(String id, DateTime start, int days) =>
    CalendarEvent(
      id: id,
      title: id,
      startAt: start,
      endAt: DateTime(start.year, start.month, start.day + days),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 9, 1),
      updatedAt: DateTime(2026, 9, 1),
    );
