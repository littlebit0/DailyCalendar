import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_host.dart';

void main() {
  final day = DateTime(2026, 5, 6);
  final event = CalendarEvent(
    id: 'shown',
    title: '되살아난 일정',
    startAt: DateTime(2026, 5, 6, 9),
    endAt: DateTime(2026, 5, 6, 10),
    allDay: false,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: day,
    updatedAt: day,
  );

  for (final (name, view, size, quick) in [
    ('month', CalendarViewMode.month, const Size(400, 860), false),
    ('week', CalendarViewMode.week, const Size(400, 860), false),
    ('day', CalendarViewMode.day, const Size(400, 860), false),
    (
      'month with the day sidebar',
      CalendarViewMode.month,
      const Size(1440, 900),
      false,
    ),
    ('quick view', CalendarViewMode.month, const Size(400, 860), true),
  ]) {
    testWidgets('$name offers a retry when events cannot be read', (
      tester,
    ) async {
      var broken = true;
      await pumpCalendarPage(
        tester,
        size: size,
        change: (settings) => settings.copyWith(
          appStartView: quick ? AppStartView.quickView : null,
        ),
        events: (_) => broken
            ? Stream.error(StateError('no such table: events'))
            : Stream.value([event]),
        overrides: [
          visibleMonthProvider.overrideWith((_) => DateTime(2026, 5)),
          selectedDateProvider.overrideWith((_) => day),
          calendarViewModeProvider.overrideWith((_) => view),
        ],
      );
      expect(find.textContaining('no such table'), findsNothing);
      expect(find.text('일정을 불러오지 못했어요. 다시 시도해 주세요.'), findsWidgets);
      expect(find.text('되살아난 일정'), findsNothing);

      broken = false;
      while (find.text('다시 시도').hitTestable().evaluate().isNotEmpty) {
        await tester.tap(find.text('다시 시도').hitTestable().first);
        await tester.pumpAndSettle();
      }
      expect(find.text('일정을 불러오지 못했어요. 다시 시도해 주세요.'), findsNothing);
      expect(find.textContaining('되살아난 일정'), findsWidgets);
    });
  }
}
