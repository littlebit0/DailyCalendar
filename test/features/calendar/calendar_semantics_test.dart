import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import '../../support/calendar_page_harness.dart';

/// #1368: screen readers hear which day a cell is and what it holds.
void main() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  String name(DateTime day) => DateFormat.MMMMEEEEd('ko').format(day);

  Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    CalendarViewMode view = CalendarViewMode.month,
    bool lunar = false,
    DateTime? date,
  }) => CalendarPageHarness.pump(
    tester,
    size: const Size(393, 852),
    view: view,
    date: date,
    events: [
      pageEvent('회의', (date ?? today).add(const Duration(hours: 9))),
      pageEvent('운동', (date ?? today).add(const Duration(hours: 12))),
    ],
    configure: (settings) => settings.copyWith(showLunarDates: lunar),
  );

  Matcher dayButton(String label, {required bool selected}) => isSemantics(
    label: label,
    isButton: true,
    hasSelectedState: true,
    isSelected: selected,
    hasTapAction: true,
  );

  testWidgets('a month cell tells its date, today, events and selection', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester);
    final label = '${name(today)}, 오늘, 일정 2개';
    expect(
      tester.getSemantics(find.bySemanticsLabel(label)),
      dayButton(label, selected: true),
    );
    final other = DateTime(today.year, today.month, today.day == 15 ? 16 : 15);
    final otherLabel = '${name(other)}, 일정 없음';
    expect(
      tester.getSemantics(find.bySemanticsLabel(otherLabel)),
      dayButton(otherLabel, selected: false),
    );
    handle.dispose();
    await CalendarPageHarness.dispose(tester);
  });

  for (final next in [false, true]) {
    testWidgets('an overnight event counts where it is shown, '
        'following days: $next', (tester) async {
      final handle = tester.ensureSemantics();
      final start = DateTime(2026, 9, 16, 23);
      await CalendarPageHarness.pump(
        tester,
        size: const Size(393, 852),
        view: CalendarViewMode.month,
        date: DateTime(2026, 9, 10),
        events: [
          pageEvent('야간 근무', start).copyWith(
            endAt: start.add(const Duration(hours: 8)),
            showOvernightOnFollowingDays: next,
          ),
        ],
        configure: (settings) => settings.copyWith(showLunarDates: false),
      );
      expect(find.bySemanticsLabel('9월 16일 수요일, 일정 1개'), findsOneWidget);
      expect(
        find.bySemanticsLabel('9월 17일 목요일, ${next ? '일정 1개' : '일정 없음'}'),
        findsOneWidget,
      );
      handle.dispose();
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('the same day of the next month sounds different', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester, date: DateTime(2026, 9, 16));
    expect(find.bySemanticsLabel('9월 1일 화요일, 일정 없음'), findsOneWidget);
    expect(find.bySemanticsLabel('10월 1일 목요일, 일정 없음'), findsOneWidget);
    handle.dispose();
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the lunar date is still read, now with its meaning', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester, lunar: true, date: DateTime(2026, 9, 16));
    expect(
      find.bySemanticsLabel(RegExp(r'^9월 16일 수요일, 음력 \S+, 일정 2개$')),
      findsOneWidget,
    );
    handle.dispose();
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a cell and its event bars are separate targets', (tester) async {
    final handle = tester.ensureSemantics();
    final day = DateTime(2026, 9, 16);
    await pump(tester, date: day);
    // The bar keeps its own node with its own tap action.
    final bar = tester.getSemantics(
      find.descendant(
        of: find.byWidgetPredicate(
          (widget) =>
              widget is CalendarEventDraggable && widget.event.id == '회의',
        ),
        matching: find.textContaining('회의', findRichText: true),
      ),
    );
    expect(bar.label, contains('회의'));
    expect(bar.label, isNot(contains('9월')));
    expect(bar.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    // Activating the cell opens the day, as a tap does.
    final cell = tester.getSemantics(
      find.bySemanticsLabel('9월 17일 목요일, 일정 없음'),
    );
    tester.binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.tap,
        nodeId: cell.id,
        viewId: tester.view.viewId,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<EventDetailsPanel>(find.byType(EventDetailsPanel)).date.day,
      17,
    );
    handle.dispose();
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a day of the week strip tells its date, today and selection', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    Finder stripDay(String label) => find.descendant(
      of: find.byKey(const ValueKey('calendar-week-strip')),
      matching: find.bySemanticsLabel(label),
    );
    final other = today.weekday == DateTime.wednesday
        ? DateTime(today.year, today.month, today.day + 1)
        : DateTime(
            today.year,
            today.month,
            // The week shown starts on Sunday.
            today.day + DateTime.wednesday - today.weekday % 7,
          );
    final todayLabel = '${name(today)}, 오늘, 일정 2개';
    final otherLabel = '${name(other)}, 일정 없음';
    for (final view in [CalendarViewMode.week, CalendarViewMode.day]) {
      await pump(tester, view: view);
      expect(
        tester.getSemantics(stripDay(todayLabel)),
        // The week shows all its days; only the day view shows a chosen one.
        dayButton(todayLabel, selected: view == CalendarViewMode.day),
      );
      expect(
        tester.getSemantics(stripDay(otherLabel)),
        dayButton(otherLabel, selected: false),
      );
      await CalendarPageHarness.dispose(tester);
    }
    handle.dispose();
  });

  testWidgets('the bottom menu tells its buttons and the current view', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester);
    SemanticsNode button(String label) => tester.getSemantics(
      find.descendant(
        of: find.byKey(const ValueKey('calendar-bottom-bar')),
        matching: find.bySemanticsLabel(label),
      ),
    );
    expect(button('월간'), dayButton('월간', selected: true));
    expect(button('주간'), dayButton('주간', selected: false));
    expect(button('빠른 보기'), dayButton('빠른 보기', selected: false));

    tester.binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.tap,
        nodeId: button('주간').id,
        viewId: tester.view.viewId,
      ),
    );
    await tester.pumpAndSettle();
    expect(button('주간'), dayButton('주간', selected: true));
    expect(button('월간'), dayButton('월간', selected: false));
    handle.dispose();
    await CalendarPageHarness.dispose(tester);
  });
}
