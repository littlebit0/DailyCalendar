import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// #1442: the all-day switch keeps the days the event covers.
void main() {
  CalendarEvent event(DateTime start, DateTime end, {bool allDay = false}) =>
      CalendarEvent(
        id: 'event',
        title: '여행',
        startAt: start,
        endAt: end,
        allDay: allDay,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: start,
        updatedAt: start,
      );

  Future<EventDraft?> save(
    WidgetTester tester,
    CalendarEvent? source, {
    required int toggles,
    bool templateMode = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    EventDraft? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                saved = await showDialog<EventDraft>(
                  context: context,
                  builder: (_) => EventEditorDialog(
                    initialDate: source?.startAt ?? DateTime(2026, 3, 1),
                    initialTitle: '여행',
                    event: source,
                    templateMode: templateMode,
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    for (var i = 0; i < toggles; i++) {
      await tester.tap(find.widgetWithText(SwitchListTile, '종일'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    return saved;
  }

  final oneDay = event(
    DateTime(2026, 3, 1),
    DateTime(2026, 3, 2),
    allDay: true,
  );
  final threeDays = event(
    DateTime(2026, 3, 1),
    DateTime(2026, 3, 4),
    allDay: true,
  );
  final untilMidnight = event(DateTime(2026, 3, 1, 22), DateTime(2026, 3, 2));
  final pastMidnight = event(
    DateTime(2026, 3, 1, 22),
    DateTime(2026, 3, 2, 0, 0, 30),
  );
  final untilOne = event(DateTime(2026, 3, 1, 22), DateTime(2026, 3, 2, 1));

  final cases = <(String, CalendarEvent?, DateTime, DateTime)>[
    (
      'one all-day date',
      oneDay,
      DateTime(2026, 3, 1, 9),
      DateTime(2026, 3, 1, 10),
    ),
    (
      'three all-day dates',
      threeDays,
      DateTime(2026, 3, 1, 9),
      DateTime(2026, 3, 3, 10),
    ),
    (
      'an event ending at midnight',
      untilMidnight,
      DateTime(2026, 3, 1),
      DateTime(2026, 3, 2),
    ),
    (
      'an event ending the next morning',
      untilOne,
      DateTime(2026, 3, 1),
      DateTime(2026, 3, 3),
    ),
    ('a new event', null, DateTime(2026, 3, 1), DateTime(2026, 3, 2)),
  ];
  testWidgets('an imported end seconds after midnight keeps its last day', (
    tester,
  ) async {
    final draft = await save(tester, pastMidnight, toggles: 1);
    expect(draft?.startAt, DateTime(2026, 3, 1));
    expect(draft?.endAt, DateTime(2026, 3, 3));
  });
  for (final templateMode in [false, true]) {
    for (final (name, source, start, end) in cases) {
      if (templateMode && source == null) continue;
      testWidgets('switches $name once (template: $templateMode)', (
        tester,
      ) async {
        final draft = await save(
          tester,
          source,
          toggles: 1,
          templateMode: templateMode,
        );
        expect(draft?.allDay, !(source?.allDay ?? false));
        expect(draft?.startAt, start);
        expect(draft?.endAt, end);
      });
      testWidgets('switches $name back (template: $templateMode)', (
        tester,
      ) async {
        final draft = await save(
          tester,
          source,
          toggles: 2,
          templateMode: templateMode,
        );
        expect(draft?.allDay, source?.allDay ?? false);
        expect(draft?.startAt, source?.startAt ?? DateTime(2026, 3, 1, 9));
        expect(draft?.endAt, source?.endAt ?? DateTime(2026, 3, 1, 10));
      });
    }
  }
}
