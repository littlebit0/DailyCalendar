import 'package:daily/core/di/app_providers.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../support/event_command_harness.dart';

/// #1439: completing an occurrence stores it as its own event, and the open
/// detail sheet goes on with that event.
void main() {
  setUpAll(() => initializeDateFormatting('ko'));
  final first = DateTime(2027, 3, 17, 9);
  final day = DateTime(2027, 3, 18, 9);

  Future<EventCommandHarness> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final harness = await EventCommandHarness.create();
    await harness.repository.save(
      harnessEvent(
        'series',
        first,
        title: '운동',
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          count: 5,
        ),
      ),
    );
    final occurrence = await harness.occurrence('series', day);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(harness.settings),
          eventRepositoryProvider.overrideWithValue(harness.repository),
          eventCommandServiceProvider.overrideWithValue(harness.commands),
        ],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: EventDetailsPanel(
              date: day,
              events: [occurrence],
              initialEvent: occurrence,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return harness;
  }

  Future<void> toggle(WidgetTester tester) async {
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            '${widget.key}'.contains('event-detail-todo-') &&
            widget is FilledButton,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapTooltip(WidgetTester tester, String tooltip) async {
    await tester.tap(find.byTooltip(tooltip));
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).last);
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  Future<List<int>> days(EventCommandHarness harness) async => [
    for (final CalendarEvent event in await harness.repository.eventsInRange(
      DateTime(2027, 3),
      DateTime(2027, 4),
    ))
      event.startAt.day,
  ];

  for (final undone in [false, true]) {
    final name = undone ? 'completing and undoing' : 'completing';
    testWidgets('delete after $name removes that occurrence', (tester) async {
      final harness = await open(tester);
      await toggle(tester);
      if (undone) await toggle(tester);
      await tapTooltip(tester, '삭제');
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pumpAndSettle();
      // It is a single event now, so no range question appears.
      expect(find.text('이 일정만'), findsNothing);
      expect(await days(harness), [17, 19, 20, 21]);
    });

    testWidgets('edit after $name is stored on that occurrence', (
      tester,
    ) async {
      final harness = await open(tester);
      await toggle(tester);
      if (undone) await toggle(tester);
      await tapTooltip(tester, '수정');
      final editor = find.byType(EventEditorDialog);
      await tester.enterText(
        find.descendant(of: editor, matching: find.byType(TextField)).first,
        '필라테스',
      );
      await tester.pump();
      await tapText(tester, '저장');
      expect(find.text('이 일정만'), findsNothing);
      expect(await harness.titlesOn(day), [undone ? '필라테스' : '필라테스*']);
      expect(await days(harness), [17, 18, 19, 20, 21]);
      expect(await harness.titlesOn(DateTime(2027, 3, 19)), ['운동']);
    });
  }

  testWidgets('repeated completion never adds an occurrence', (tester) async {
    final harness = await open(tester);
    for (var i = 0; i < 5; i++) {
      await toggle(tester);
      expect(await harness.titlesOn(day), [i.isEven ? '운동*' : '운동']);
    }
    expect(await days(harness), [17, 18, 19, 20, 21]);
  });

  for (final (scope, left) in [
    ('이 일정만', [17, 19, 20, 21]),
    ('이 일정과 이후 일정', [17]),
    ('전체 삭제', <int>[]),
  ]) {
    testWidgets('delete without completing still offers $scope', (
      tester,
    ) async {
      final harness = await open(tester);
      await tapTooltip(tester, '삭제');
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pumpAndSettle();
      await tapText(tester, scope);
      expect(await days(harness), left);
    });
  }
}
