import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

void main() {
  final events = [
    pageEvent('회의', DateTime(2026, 6, 17, 9)),
    pageEvent('기념일', DateTime(2026, 6, 18), allDay: true),
    pageEvent(
      '여행',
      DateTime(2026, 6, 16),
      length: const Duration(days: 4),
      allDay: true,
    ),
  ];
  final details = find.byWidgetPredicate(
    (widget) => widget is EventDetailsPanel && widget.initialEvent != null,
  );

  Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    required DailyDesign design,
    required CalendarViewMode view,
    required WeekDayLayoutMode layout,
    required bool wide,
  }) => CalendarPageHarness.pump(
    tester,
    events: events,
    size: wide ? const Size(1280, 860) : const Size(402, 874),
    platform: wide ? TargetPlatform.macOS : TargetPlatform.iOS,
    view: view,
    date: DateTime(2026, 6, 17),
    now: () => DateTime(2026, 6, 17, 8),
    configure: (settings) => settings.copyWith(
      design: design,
      calendarTopScreen: CalendarTopScreen.off,
      weekDayLayoutMode: layout,
    ),
  );

  Future<void> tapEvent(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    // A single tap waits for a second one, which completes the event.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  for (final design in DailyDesign.values) {
    for (final wide in [false, true]) {
      for (final view in [CalendarViewMode.week, CalendarViewMode.day]) {
        testWidgets(
          '${design.name} ${view.name} schedule, wide $wide: an event opens itself',
          (tester) async {
            await pump(
              tester,
              design: design,
              view: view,
              layout: WeekDayLayoutMode.schedule,
              wide: wide,
            );
            final timeline = find.byKey(const ValueKey('schedule-timeline'));
            for (final title in [
              '회의',
              if (view == CalendarViewMode.week) '기념일',
              '여행',
            ]) {
              await tapEvent(
                tester,
                find
                    .descendant(
                      of: timeline,
                      matching: find.textContaining(title),
                    )
                    .first,
              );
              expect(details, findsOneWidget, reason: title);
              expect(
                tester.widget<EventDetailsPanel>(details).initialEvent!.title,
                title,
              );
              Navigator.of(tester.element(details)).pop();
              await tester.pumpAndSettle();
            }
            await CalendarPageHarness.dispose(tester);
          },
        );
      }
    }
  }

  testWidgets('an event of the wide week list opens itself', (tester) async {
    await pump(
      tester,
      design: DailyDesign.line,
      view: CalendarViewMode.week,
      layout: WeekDayLayoutMode.list,
      wide: true,
    );
    await tapEvent(
      tester,
      find.byWidgetPredicate(
        (widget) =>
            widget is Text && (widget.data?.startsWith('회의  ') ?? false),
      ),
    );
    expect(tester.widget<EventDetailsPanel>(details).initialEvent!.id, '회의');
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('an empty hour still opens its day', (tester) async {
    final harness = await pump(
      tester,
      design: DailyDesign.line,
      view: CalendarViewMode.week,
      layout: WeekDayLayoutMode.schedule,
      wide: false,
    );
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('schedule-timeline'))),
    );
    await tester.pumpAndSettle();
    expect(details, findsNothing);
    expect(find.byType(EventDetailsPanel), findsOneWidget);
    expect(harness.container.read(selectedDateProvider).weekday, 3);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a canceled edit or delete leaves the event open', (
    tester,
  ) async {
    await pump(
      tester,
      design: DailyDesign.line,
      view: CalendarViewMode.week,
      layout: WeekDayLayoutMode.schedule,
      wide: false,
    );
    await tapEvent(tester, find.textContaining('회의').first);
    for (final action in ['수정', '삭제']) {
      await tester.tap(
        find.descendant(of: details, matching: find.byTooltip(action)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(details, findsOneWidget, reason: action);
    }
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a deleted event does not stay open', (tester) async {
    final harness = await pump(
      tester,
      design: DailyDesign.line,
      view: CalendarViewMode.week,
      layout: WeekDayLayoutMode.schedule,
      wide: false,
    );
    await tapEvent(tester, find.textContaining('회의').first);
    await tester.tap(
      find.descendant(of: details, matching: find.byTooltip('삭제')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('삭제')),
    );
    await tester.pump();
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();
    expect(() => harness.events['회의'], throwsA(isA<TypeError>()));
    expect(details, findsNothing);
    await CalendarPageHarness.dispose(tester);
  });
}
