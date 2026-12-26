import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<EventDraft>> open(
    WidgetTester tester,
    DateTime day, {
    bool existing = true,
  }) async {
    final saved = <EventDraft>[];
    final event = CalendarEvent(
      id: 'anniversary',
      title: '기념일',
      startAt: day,
      endAt: DateTime(day.year, day.month, day.day, 23, 59),
      allDay: true,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: day,
      updatedAt: day,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final draft = await showDialog<EventDraft>(
                  context: context,
                  builder: (_) => EventEditorDialog(
                    initialDate: day,
                    initialAllDay: true,
                    event: existing ? event : null,
                  ),
                );
                if (draft != null) saved.add(draft);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return saved;
  }

  /// The date button below [label].
  Finder dateButton(String label) => find.byIcon(
    label == '시작일'
        ? Icons.calendar_today_outlined
        : Icons.event_available_outlined,
  );

  CalendarDatePicker picker(WidgetTester tester) =>
      tester.widget(find.byType(CalendarDatePicker));

  testWidgets('a new yearly event can start in 1998', (tester) async {
    final saved = await open(tester, DateTime(2026, 5, 28), existing: false);
    await tester.enterText(find.byType(TextField).first, '결혼기념일');
    await tester.tap(dateButton('시작일'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '10/03/1998');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(dateButton('종료일'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '10/03/1998');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('반복 없음'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('반복 없음'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('매년').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    final draft = saved.single;
    expect(draft.startAt, DateTime(1998, 10, 3));
    expect(draft.endAt.year, 1998);
    expect(draft.recurrence.frequency, RecurrenceFrequency.yearly);
  });

  for (final day in [DateTime(1995), DateTime(1880, 3, 2), DateTime(2150)]) {
    for (final label in ['시작일', '종료일']) {
      testWidgets('$label opens on the stored date ${day.year}', (
        tester,
      ) async {
        await open(tester, day);
        await tester.tap(dateButton(label));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(picker(tester).initialDate, day);
        if (day.year == 1995) {
          await tester.tap(find.byIcon(Icons.chevron_left));
          await tester.pumpAndSettle();
          expect(find.text('December 1994'), findsOneWidget);
        }
      });
    }
  }
}
