import 'dart:async';

import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/presentation/design_event_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_host.dart';

CalendarEvent _event(
  String title,
  DateTime start,
  DateTime end, {
  EventCategory category = EventCategory.basic,
  bool holiday = false,
}) => CalendarEvent(
  id: title,
  title: title,
  startAt: start,
  endAt: end,
  allDay: holiday,
  category: category,
  colorValue: category.colorValue,
  createdAt: start,
  updatedAt: start,
  holiday: holiday,
  readOnly: holiday,
);

void main() {
  const other = EventCategory(
    id: 'other',
    label: '동아리',
    colorValue: 0xff336699,
  );

  testWidgets('the quick view title counts exactly the listed events', (
    tester,
  ) async {
    final page = await pumpCalendarPage(
      tester,
      now: () => DateTime(2026, 12, 10, 8),
      size: const Size(800, 1600),
      change: (settings) => settings.copyWith(
        appStartView: AppStartView.quickView,
        categories: [...settings.categories, other],
      ),
      overrides: [
        visibleMonthProvider.overrideWith((_) => DateTime(2026, 12)),
        selectedDateProvider.overrideWith((_) => DateTime(2026, 12, 10)),
      ],
      events: (_) => Stream.value([
        _event('이어지는 여행', DateTime(2026, 11, 29, 9), DateTime(2026, 12, 1, 9)),
        _event('지난달 회의', DateTime(2026, 11, 30, 9), DateTime(2026, 12)),
        _event('종강', DateTime(2026, 12, 10, 9), DateTime(2026, 12, 10, 10)),
        _event(
          '공연',
          DateTime(2026, 12, 11, 9),
          DateTime(2026, 12, 11, 10),
          category: other,
        ),
        _event(
          '성탄절',
          DateTime(2026, 12, 25),
          DateTime(2026, 12, 26),
          holiday: true,
        ),
        _event('새해 모임', DateTime(2027, 1, 2, 9), DateTime(2027, 1, 2, 10)),
      ]),
    );

    void expectListed(List<String> titles, {int holidays = 1}) {
      // A holiday is listed too, but it is not counted.
      expect(
        find.byType(DesignEventRow),
        findsNWidgets(titles.length + holidays),
      );
      for (final title in titles) {
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('2026년 12월 · 일정 ${titles.length}개'), findsOneWidget);
    }

    expectListed(['이어지는 여행', '종강', '공연']);

    page.container.read(calendarSearchQueryProvider.notifier).state = '종강';
    await tester.pumpAndSettle();
    expectListed(['종강'], holidays: 0);

    page.container.read(calendarSearchQueryProvider.notifier).state = '';
    final notifier = page.container.read(appSettingsProvider.notifier);
    notifier.state = notifier.state.copyWith(hiddenCategoryIds: ['other']);
    await tester.pumpAndSettle();
    expectListed(['이어지는 여행', '종강']);
  });

  testWidgets('a completed row slides to the end of its day', (tester) async {
    List<CalendarEvent> events({required bool done}) => [
      for (var hour = 9; hour < 12; hour++)
        _event(
          '일정 $hour',
          DateTime(2026, 12, 10, hour),
          DateTime(2026, 12, 10, hour + 1),
        ).copyWith(completed: done && hour == 9),
    ];
    final stream = StreamController<List<CalendarEvent>>.broadcast();
    addTearDown(stream.close);
    await pumpCalendarPage(
      tester,
      change: (settings) =>
          settings.copyWith(appStartView: AppStartView.quickView),
      overrides: [
        visibleMonthProvider.overrideWith((_) => DateTime(2026, 12)),
        selectedDateProvider.overrideWith((_) => DateTime(2026, 12, 10)),
      ],
      events: (_) async* {
        yield events(done: false);
        yield* stream.stream;
      },
    );
    double top(int hour) => tester.getTopLeft(find.text('일정 $hour')).dy;
    final slots = [top(9), top(10), top(11)];

    stream.add(events(done: true));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(const Duration(milliseconds: 60));
    expect(top(9), inExclusiveRange(slots[0], slots[2]));
    expect(top(10), inExclusiveRange(slots[0], slots[1]));
    await tester.pumpAndSettle();
    expect([top(10), top(11), top(9)], slots);
  });
}
