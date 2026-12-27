import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_host.dart';

void main() {
  testWidgets('a quick view completion circle names its action and event', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    CalendarEvent event(String id, String title, {bool completed = false}) =>
        CalendarEvent(
          id: id,
          title: title,
          startAt: DateTime(2026, 5, 6, 9),
          endAt: DateTime(2026, 5, 6, 10),
          allDay: false,
          category: EventCategory.basic,
          colorValue: EventCategory.basic.colorValue,
          createdAt: DateTime(2026, 5),
          updatedAt: DateTime(2026, 5),
          completed: completed,
        );
    await pumpCalendarPage(
      tester,
      change: (settings) =>
          settings.copyWith(appStartView: AppStartView.quickView),
      overrides: [
        visibleMonthProvider.overrideWith((_) => DateTime(2026, 5)),
        selectedDateProvider.overrideWith((_) => DateTime(2026, 5, 6)),
      ],
      events: (_) => Stream.value([
        event('open', '자료구조 과제'),
        event('done', '교재 구입', completed: true),
      ]),
    );

    void expectName(String id, String name, {required bool checked}) => expect(
      tester.getSemantics(find.byKey(ValueKey('event-complete-$id'))),
      isSemantics(
        label: name,
        isButton: true,
        hasCheckedState: true,
        isChecked: checked,
      ),
    );
    expectName('open', '완료, 자료구조 과제', checked: false);
    expectName('done', '미완료로 되돌리기, 교재 구입', checked: true);
    semantics.dispose();
  });
}
