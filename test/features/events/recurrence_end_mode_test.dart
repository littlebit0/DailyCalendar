import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The end the user moved away from must not be saved (#1377).
void main() {
  Future<RecurrenceRule> saveWithEnd(
    WidgetTester tester, {
    required RecurrenceRule from,
    required String shown,
    required String picked,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final start = DateTime(2026, 10, 1, 9);
    final event = CalendarEvent(
      id: 'repeat',
      title: '운동',
      startAt: start,
      endAt: start.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: start,
      updatedAt: start,
      recurrence: from,
    );
    EventDraft? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => saved = await showDialog<EventDraft>(
                context: context,
                builder: (_) =>
                    EventEditorDialog(initialDate: start, event: event),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(shown));
    await tester.pumpAndSettle();
    await tester.tap(find.text(shown));
    await tester.pumpAndSettle();
    await tester.tap(find.text(picked).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('저장').last);
    await tester.pumpAndSettle();
    return saved!.recurrence;
  }

  final until = RecurrenceRule(
    frequency: RecurrenceFrequency.weekly,
    until: DateTime(2026, 12, 31),
  );

  testWidgets('an end date is dropped for no end', (tester) async {
    final saved = await saveWithEnd(
      tester,
      from: until,
      shown: '날짜 정하기',
      picked: '종료 없음',
    );
    expect(saved.frequency, RecurrenceFrequency.weekly);
    expect(saved.until, isNull);
    expect(saved.count, isNull);
  });

  testWidgets('an end date is dropped for a number of times', (tester) async {
    final saved = await saveWithEnd(
      tester,
      from: until,
      shown: '날짜 정하기',
      picked: '횟수 정하기',
    );
    expect(saved.until, isNull);
    expect(saved.count, 10);
  });

  testWidgets('a number of times is dropped for no end', (tester) async {
    final saved = await saveWithEnd(
      tester,
      from: const RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        count: 5,
      ),
      shown: '횟수 정하기',
      picked: '종료 없음',
    );
    expect(saved.count, isNull);
    expect(saved.until, isNull);
  });
}
