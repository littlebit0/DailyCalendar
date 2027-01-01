import 'package:daily/app/daily_app.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';

/// The day schedule sheet in the app.
void main() {
  setUpDailyApp();

  for (final (platform, themeMode) in [
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android])
      for (final mode in [AppThemeMode.light, AppThemeMode.dark])
        (platform, mode),
  ]) {
    testWidgets(
      '$platform $themeMode day schedule sheet expands from header and empty space',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'defaultCalendarView': 'month',
        });
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(preferences: preferences);

        await settingsRepository.save(
          settingsRepository.load().copyWith(themeMode: themeMode),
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
        final month = container.read(visibleMonthProvider);
        final dayCell = find
            .byWidgetPredicate((widget) {
              final key = widget.key;
              return key is ValueKey<String> &&
                  key.value.startsWith(
                    'day-cell-${month.year}-${month.month}-',
                  );
            })
            .hitTestable()
            .first;
        expect(dayCell, findsOneWidget);

        await tester.tap(dayCell);
        await tester.pumpAndSettle();

        final sheet = tester.widget<DraggableScrollableSheet>(
          find.byType(DraggableScrollableSheet),
        );
        expect(sheet.initialChildSize, 0.68);
        // Touch platforms close by dragging below the 0.4 small stage.
        expect(sheet.minChildSize, 0);
        expect(sheet.snapSizes, const [0.4, 0.68]);
        expect(sheet.maxChildSize, 0.96);
        expect(sheet.snap, isTrue);
        expect(sheet.shouldCloseOnMinExtent, isTrue);
        final bottomSheet = tester.widget<BottomSheet>(
          find.byType(BottomSheet),
        );
        expect(
          bottomSheet.backgroundColor,
          themeMode == AppThemeMode.dark
              ? const Color(0xff1c1c1e)
              : Colors.white,
        );
        expect((bottomSheet.shape! as RoundedRectangleBorder).side.width, 0.5);
        expect(
          find.byKey(const ValueKey('day-sheet-drag-handle')),
          findsOneWidget,
        );
        final controller = sheet.controller!;
        for (final fromHeader in [true, false]) {
          controller.jumpTo(0.4);
          await tester.pumpAndSettle();
          final panelRect = tester.getRect(find.byType(EventDetailsPanel));
          final point = fromHeader
              ? tester.getCenter(
                  find.byKey(const ValueKey('event-details-date-label')),
                )
              : Offset(panelRect.left + 8, panelRect.bottom - 25);
          await tester.dragFrom(point, const Offset(0, -180));
          await tester.pumpAndSettle();
          expect(controller.size, greaterThan(0.4));
        }
        controller.jumpTo(sheet.initialChildSize);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EventDetailsPanel>(find.byType(EventDetailsPanel))
              .scrollController,
          isNotNull,
        );

        final selectedDate = container.read(selectedDateProvider);
        final targetDay = selectedDate.day == 1 ? 2 : 1;
        final targetCell = find.byKey(
          ValueKey('day-cell-${month.year}-${month.month}-$targetDay'),
        );
        expect(targetCell, findsOneWidget);

        await tester.tapAt(tester.getCenter(targetCell));
        await tester.pumpAndSettle();

        expect(find.byType(EventDetailsPanel), findsNothing);
        expect(container.read(selectedDateProvider), selectedDate);

        // One long downward drag from the large stage closes the sheet.
        await tester.tap(dayCell);
        await tester.pumpAndSettle();
        final reopened = tester
            .widget<DraggableScrollableSheet>(
              find.byType(DraggableScrollableSheet),
            )
            .controller!;
        reopened.jumpTo(0.96);
        await tester.pumpAndSettle();
        final gesture = await tester.startGesture(
          tester.getCenter(
            find.byKey(const ValueKey('event-details-date-label')),
          ),
        );
        final screenHeight =
            tester.view.physicalSize.height / tester.view.devicePixelRatio;
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(Offset(0, screenHeight * .6 / 20));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byType(EventDetailsPanel), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  for (final (platform, navigationMode) in [
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android])
      for (final mode in MonthNavigationMode.values) (platform, mode),
  ]) {
    testWidgets(
      '$platform $navigationMode day sheet reveals the whole month and restores after a drag',
      (tester) async {
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({
          'onboardingCompleted': true,
          'defaultCalendarView': 'month',
          'monthNavigationMode': navigationMode.name,
        });
        final preferences = await SharedPreferences.getInstance();
        final settingsRepository = SettingsRepository(preferences: preferences);
        final now = DateTime.now();
        final sourceDate = DateTime(now.year, now.month, 2);
        final targetDate = DateTime(now.year, now.month);
        final coveredDate = DateTime(now.year, now.month, 28);
        final event = CalendarEvent(
          id: 'sheet-month-drag-event',
          title: '월간 이동 일정',
          startAt: DateTime(
            sourceDate.year,
            sourceDate.month,
            sourceDate.day,
            9,
          ),
          endAt: DateTime(
            sourceDate.year,
            sourceDate.month,
            sourceDate.day,
            10,
          ),
          allDay: false,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: now,
          updatedAt: now,
        );
        final earlierEvent = event.copyWith(
          id: 'sheet-earlier-event',
          title: '앞 일정',
          startAt: event.startAt.subtract(const Duration(hours: 2)),
          endAt: event.endAt.subtract(const Duration(hours: 2)),
        );
        final eventRepository = PendingSaveStreamingEventRepository([
          earlierEvent,
          event,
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

        final sourceCell = find
            .byKey(
              ValueKey(
                'day-cell-${sourceDate.year}-${sourceDate.month}-${sourceDate.day}',
              ),
            )
            .hitTestable(at: const Alignment(0, -0.8))
            .first;
        final targetCell = find
            .byKey(
              ValueKey(
                'day-cell-${targetDate.year}-${targetDate.month}-${targetDate.day}',
              ),
            )
            // A holiday on the first covers the middle of the cell.
            .hitTestable(at: const Alignment(0, -0.8))
            .first;
        expect(sourceCell, findsOneWidget);
        expect(targetCell, findsOneWidget);
        final targetRect = tester.getRect(targetCell);
        final coveredCell = find
            .byKey(
              ValueKey('day-cell-${coveredDate.year}-${coveredDate.month}-28'),
            )
            .hitTestable()
            .first;
        final coveredCellRect = tester.getRect(coveredCell);
        final calendar = find.byKey(
          const ValueKey('calendar-content-repaint-boundary'),
        );
        final calendarRect = tester.getRect(calendar);

        await tester.tapAt(
          tester.getRect(sourceCell).topCenter + const Offset(0, 4),
        );
        await tester.pumpAndSettle();

        final eventDrag = find.byKey(
          const ValueKey('event-drag-sheet-month-drag-event'),
        );
        expect(eventDrag, findsOneWidget);
        final originalEventSize = tester.getSize(eventDrag);
        final initialSheetHeight = tester
            .getSize(find.byType(EventDetailsPanel))
            .height;
        var gesture = await tester.startGesture(tester.getCenter(eventDrag));
        await tester.pump(const Duration(milliseconds: 350));

        final feedback = find.byKey(
          const ValueKey('calendar-event-drag-feedback-sheet-month-drag-event'),
        );
        expect(feedback, findsOneWidget);
        expect(
          find.byWidgetPredicate((widget) => widget is DragTarget),
          findsWidgets,
        );
        expect(tester.getSize(feedback), originalEventSize);
        final originalOpacity = tester.widget<Opacity>(
          find.descendant(of: eventDrag, matching: find.byType(Opacity)),
        );
        expect(originalOpacity.opacity, 0);
        await gesture.moveBy(const Offset(12, 8));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), originalEventSize);
        expect(
          find.byKey(const ValueKey('calendar-event-source-feedback')),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byType(EventDetailsPanel)).height,
          initialSheetHeight,
        );
        final sheetBounds = tester.getRect(find.byType(BottomSheet));
        expect(sheetBounds.contains(coveredCellRect.center), isTrue);
        // The sheet reaches into the first week, or, below the month name of
        // the vertical list, over all of it.
        final targetVisible = targetRect.top + 16 < sheetBounds.top;
        expect(targetVisible, navigationMode == MonthNavigationMode.horizontal);
        final targetPosition = Offset(
          targetRect.center.dx,
          targetVisible ? targetRect.top + 8 : sheetBounds.top - 16,
        );
        await gesture.moveTo(
          Offset(sheetBounds.center.dx, sheetBounds.top + 8),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), originalEventSize);
        expect(
          tester.getSize(find.byType(EventDetailsPanel)).height,
          initialSheetHeight,
        );
        expect(
          find
              .byKey(
                ValueKey(
                  'event-drop-target-${targetDate.year}-${targetDate.month}-${targetDate.day}',
                ),
              )
              .hitTestable(at: const Alignment(0, -0.8)),
          targetVisible ? findsOneWidget : findsNothing,
        );

        await gesture.moveTo(targetPosition);
        await tester.pump();
        expect(tester.getSize(feedback), originalEventSize);
        await tester.pump(const Duration(milliseconds: 85));
        expect(tester.getSize(feedback), originalEventSize);
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          tester.getSize(find.byType(EventDetailsPanel)).height,
          initialSheetHeight,
        );
        expect(tester.getRect(calendar), calendarRect);
        expect(tester.getRect(coveredCell), coveredCellRect);
        expect(
          tester.getTopLeft(find.byType(BottomSheet)).dy,
          greaterThanOrEqualTo(
            calendarRect.bottom -
                CalendarLineBar.insetOf(
                  tester.element(find.byType(CalendarLineBar)),
                ),
          ),
        );
        expect(feedback, findsOneWidget);
        expect(
          find.byKey(const ValueKey('calendar-event-source-feedback')),
          findsOneWidget,
        );
        expect(tester.getSize(feedback), originalEventSize);
        final compactSize = tester.getSize(feedback);
        await gesture.moveTo(coveredCellRect.center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), compactSize);
        expect(tester.getRect(calendar), calendarRect);
        expect(
          find
              .byKey(
                ValueKey(
                  'event-drop-target-${coveredDate.year}-${coveredDate.month}-28',
                ),
              )
              .hitTestable(),
          findsOneWidget,
        );
        final returnPosition = tester.getCenter(find.byType(BottomSheet));
        await gesture.moveTo(returnPosition);
        await tester.pump();
        expect(tester.getSize(feedback), compactSize);
        await tester.pump(const Duration(milliseconds: 85));
        final growingSize = tester.getSize(feedback);
        expect(growingSize, originalEventSize);
        expect(
          tester.getCenter(feedback),
          offsetMoreOrLessEquals(returnPosition),
        );
        expect(
          find.descendant(of: feedback, matching: find.text(event.title)),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), originalEventSize);
        expect(tester.getRect(find.byType(BottomSheet)), sheetBounds);
        expect(
          find.byKey(const ValueKey('calendar-event-source-feedback')),
          findsOneWidget,
        );
        expect(eventRepository.savedEvents, isEmpty);

        final earlierDrag = find.byKey(
          const ValueKey('event-drag-sheet-earlier-event'),
        );
        final earlierRect = tester.getRect(earlierDrag);
        await gesture.moveTo(
          Offset(earlierRect.center.dx, earlierRect.top + 2),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), originalEventSize);
        await gesture.moveBy(const Offset(0, 1));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          container
              .read(appSettingsProvider)
              .calendarManualEventOrders
              .values
              .single
              .eventKeys
              .where({event.id, earlierEvent.id}.contains),
          [event.id, earlierEvent.id],
        );
        expect(eventRepository.savedEvents, isEmpty);
        expect(tester.getRect(find.byType(BottomSheet)), sheetBounds);

        gesture = await tester.startGesture(tester.getCenter(eventDrag));
        await tester.pump(const Duration(milliseconds: 350));
        await gesture.moveTo(targetPosition);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 85));
        expect(tester.getSize(feedback), originalEventSize);
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(feedback), compactSize);
        await gesture.cancel();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(eventRepository.savedEvents, isEmpty);
        expect(tester.getRect(find.byType(BottomSheet)), sheetBounds);
        expect(feedback, findsNothing);

        final dropGesture = await tester.startGesture(
          tester.getCenter(eventDrag),
        );
        await tester.pump(const Duration(milliseconds: 350));
        await dropGesture.moveTo(targetPosition);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        await dropGesture.moveTo(coveredCellRect.center);
        await tester.pump();
        await dropGesture.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getRect(find.byType(BottomSheet)), sheetBounds);

        expect(eventRepository.savedEvents, hasLength(1));
        expect(
          find.byKey(
            ValueKey(
              'event-drop-target-${targetDate.year}-${targetDate.month}-${targetDate.day}',
            ),
          ),
          findsNothing,
        );
        final saved = eventRepository.savedEvents.single;
        expect(saved.startAt, DateTime(now.year, now.month, 28, 9));
        expect(saved.endAt, DateTime(now.year, now.month, 28, 10));

        await tester.tapAt(targetPosition);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(EventDetailsPanel), findsNothing);
        expect(container.read(selectedDateProvider), sourceDate);

        await tester.tap(coveredCell);
        await tester.pump();
        expect(container.read(selectedDateProvider), coveredDate);

        eventRepository.completeSave();
        await tester.pumpAndSettle();

        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets(
    'day schedule sheet swipes to the previous and next day across a month boundary (#693)',
    (tester) async {
      final now = DateTime.now();
      final lastDay = DateTime(now.year, now.month + 1, 0);
      final nextDay = DateTime(now.year, now.month + 1, 1);
      final container = await _pumpDaySheetSwipeApp(tester, lastDay, nextDay);
      final panel = find.byType(EventDetailsPanel);
      Finder inPanel(String text) =>
          find.descendant(of: panel, matching: find.text(text));

      await tester.tap(
        find
            .byKey(
              ValueKey(
                'day-number-${lastDay.year}-${lastDay.month}-${lastDay.day}',
              ),
            )
            .hitTestable()
            .first,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<EventDetailsPanel>(panel).date, lastDay);
      expect(inPanel('월말 일정'), findsOneWidget);

      // Left swipe: next day, crossing into the next month without reopening.
      await tester.drag(
        find.byKey(const ValueKey('event-details-date-label')),
        const Offset(-200, 0),
      );
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(tester.widget<EventDetailsPanel>(panel).date, nextDay);
      expect(container.read(selectedDateProvider), nextDay);
      expect(
        container.read(visibleMonthProvider),
        DateTime(nextDay.year, nextDay.month),
      );
      expect(inPanel('월초 일정'), findsOneWidget);
      expect(inPanel('월말 일정'), findsNothing);

      // Right swipes: back to the month end, then to an empty earlier day.
      for (final expected in [
        lastDay,
        DateTime(lastDay.year, lastDay.month, lastDay.day - 1),
      ]) {
        await tester.drag(
          find.byKey(const ValueKey('event-details-date-label')),
          const Offset(200, 0),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<EventDetailsPanel>(panel).date, expected);
        expect(container.read(selectedDateProvider), expected);
      }
      expect(inPanel('월말 일정'), findsNothing);
      expect(inPanel('월초 일정'), findsNothing);
      expect(inPanel('일정이 없어요.'), findsOneWidget);

      // A short horizontal nudge below both thresholds keeps the date.
      await tester.timedDrag(
        find.byKey(const ValueKey('event-details-date-label')),
        const Offset(-30, 0),
        const Duration(milliseconds: 600),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<EventDetailsPanel>(panel).date,
        DateTime(lastDay.year, lastDay.month, lastDay.day - 1),
      );

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a day sheet closes once the widened window shows the sidebar (#966)',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 860);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now();
      final lastDay = DateTime(now.year, now.month + 1, 0);
      final nextDay = DateTime(now.year, now.month + 1, 1);
      await _pumpDaySheetSwipeApp(tester, lastDay, nextDay);
      await tester.tap(
        find
            .byKey(
              ValueKey(
                'day-number-${lastDay.year}-${lastDay.month}-${lastDay.day}',
              ),
            )
            .hitTestable()
            .first,
      );
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('day-sheet-swipe-navigator'));
      expect(sheet, findsOneWidget);

      tester.view.physicalSize = const Size(1400, 1000);
      await tester.pumpAndSettle();
      // Only the sidebar lists the day now; the sheet would repeat it.
      expect(sheet, findsNothing);
      expect(find.byType(EventDetailsPanel), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'day schedule sheet slides with the finger and in the swipe direction (#788)',
    (tester) async {
      final now = DateTime.now();
      final lastDay = DateTime(now.year, now.month + 1, 0);
      final nextDay = DateTime(now.year, now.month + 1, 1);
      await _pumpDaySheetSwipeApp(tester, lastDay, nextDay);
      final panel = find.byType(EventDetailsPanel);
      final label = find.byKey(const ValueKey('event-details-date-label'));
      DateTime shownDate() =>
          tester.widget<EventDetailsPanel>(panel.first).date;
      Finder beside(int delta) => find.descendant(
        of: find.byKey(ValueKey('day-sheet-swipe-beside-$delta')),
        matching: panel,
      );
      double offset() => tester
          .widget<Transform>(
            find.byKey(const ValueKey('day-sheet-swipe-offset')),
          )
          .transform
          .getTranslation()
          .x;

      await tester.tap(
        find
            .byKey(
              ValueKey(
                'day-number-${lastDay.year}-${lastDay.month}-${lastDay.day}',
              ),
            )
            .hitTestable()
            .first,
      );
      await tester.pumpAndSettle();
      expect(shownDate(), lastDay);
      expect(offset(), 0);
      // Both neighbouring days are already loading, so a swipe does not
      // flash a loading indicator while the new day's query starts.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(EventDetailsPanel)),
      );
      for (final day in [
        DateTime(lastDay.year, lastDay.month, lastDay.day - 1),
        nextDay,
      ]) {
        expect(
          container.exists(
            eventsInRangeProvider(
              CalendarRange(day, DateTime(day.year, day.month, day.day + 1)),
            ),
          ),
          isTrue,
          reason: '$day',
        );
      }

      // While dragging, the content follows the finger.
      final gesture = await tester.startGesture(tester.getCenter(label));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(-10, 0));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(offset(), lessThan(-20));
      // The next day is right beside it, and only that one (#1885).
      expect(tester.widget<EventDetailsPanel>(beside(1)).date, nextDay);
      expect(
        tester.getTopLeft(beside(1)).dx,
        moreOrLessEquals(tester.getTopRight(panel.first).dx),
      );
      expect(tester.getSize(beside(1)), tester.getSize(panel.first));
      expect(panel, findsNWidgets(2));
      // Back below the thresholds: released slowly, it returns in place.
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(8, 0));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(shownDate(), lastDay);
      expect(offset(), 0);

      // Released, it goes on the same way until the next day is in place.
      expect(panel, findsOneWidget);
      // Where the left edge of [day] is on the screen.
      double left(DateTime day) => tester
          .getTopLeft(
            find.byWidgetPredicate(
              (widget) => widget is EventDetailsPanel && widget.date == day,
            ),
          )
          .dx;
      final place = left(lastDay);
      Future<void> expectOneMove(DateTime day, int direction) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        final positions = [left(day)];
        while (shownDate() != day) {
          await tester.pump(const Duration(milliseconds: 16));
          positions.add(left(day));
        }
        expect(positions.length, greaterThan(5));
        for (var i = 1; i < positions.length; i++) {
          expect(
            (positions[i] - positions[i - 1]) * direction,
            greaterThanOrEqualTo(0),
            reason: '$positions',
          );
        }
        expect(positions.last, place);
        await tester.pumpAndSettle();
        expect(shownDate(), day);
        expect(offset(), 0);
        expect(panel, findsOneWidget);
      }

      await tester.drag(label, const Offset(-200, 0));
      await expectOneMove(nextDay, -1);

      // Accessibility "previous day" moves the other way.
      final semantics = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('day-sheet-swipe-navigator')),
              matching: find.byType(Semantics),
            )
            .first,
      );
      final actions = semantics.properties.customSemanticsActions!;
      void previous() =>
          actions.entries.firstWhere((e) => e.key.label == '이전 날').value();
      previous();
      await expectOneMove(lastDay, 1);

      // A gesture canceled during the move (vertical scroll won the arena)
      // still completes the requested day change.
      await tester.drag(label, const Offset(-200, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(shownDate(), lastDay);
      tester
          .widget<GestureDetector>(
            find.byKey(const ValueKey('day-sheet-swipe-navigator')),
          )
          .onHorizontalDragCancel!();
      await tester.pumpAndSettle();
      expect(shownDate(), nextDay);
      expect(offset(), 0);
      previous();
      await tester.pumpAndSettle();
      expect(shownDate(), lastDay);

      // A new drag during the move takes the days over where they are, and
      // each swipe counts once.
      await tester.drag(label, const Offset(-200, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final before = left(nextDay);
      expect(before, greaterThan(place));
      final again = await tester.startGesture(
        tester.getCenter(find.byType(BottomSheet)),
      );
      await again.moveBy(const Offset(-30, 0));
      await tester.pump();
      expect(shownDate(), nextDay);
      expect(left(nextDay), inInclusiveRange(before - 31, before));
      await again.moveBy(const Offset(-100, 0));
      await again.up();
      await tester.pumpAndSettle();
      expect(shownDate(), DateTime(nextDay.year, nextDay.month, 2));
      expect(offset(), 0);
      for (final day in [nextDay, lastDay]) {
        previous();
        await tester.pumpAndSettle();
        expect(shownDate(), day);
      }

      // Reduce motion: the date changes at once without sliding.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      await tester.drag(label, const Offset(-200, 0));
      await tester.pump();
      expect(shownDate(), nextDay);
      expect(offset(), 0);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<ProviderContainer> _pumpDaySheetSwipeApp(
  WidgetTester tester,
  DateTime lastDay,
  DateTime nextDay,
) async {
  SharedPreferences.setMockInitialValues({
    'onboardingCompleted': true,
    'defaultCalendarView': 'month',
  });
  final preferences = await SharedPreferences.getInstance();
  final settingsRepository = SettingsRepository(preferences: preferences);
  final now = DateTime.now();
  CalendarEvent event(String id, String title, DateTime day) => CalendarEvent(
    id: id,
    title: title,
    startAt: DateTime(day.year, day.month, day.day, 9),
    endAt: DateTime(day.year, day.month, day.day, 10),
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
          StreamingEventRepository([
            event('month-end', '월말 일정', lastDay),
            event('month-start', '월초 일정', nextDay),
          ]),
        ),
        googleDriveAuthServiceProvider.overrideWithValue(
          FakeGoogleDriveAuthService(),
        ),
      ],
      child: const DailyApp(),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(DailyApp)));
}
