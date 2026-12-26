import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:daily/features/events/presentation/event_template_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// #1535: the holiday category is not a choice for a personal event.
void main() {
  const categories = [EventCategory.holiday, EventCategory.basic];

  Future<List<EventDraft?>> open(
    WidgetTester tester, {
    CalendarEvent? event,
  }) async {
    final closed = <EventDraft?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async => closed.add(
                await showDialog<EventDraft>(
                  context: context,
                  builder: (_) => EventEditorDialog(
                    initialDate: DateTime(2026, 10, 30),
                    event: event,
                    categories: categories,
                  ),
                ),
              ),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    return closed;
  }

  DropdownButton<EventCategory> menu(WidgetTester tester) =>
      tester.widget(find.byType(DropdownButton<EventCategory>));

  testWidgets('a new event starts from the first unlocked category', (
    tester,
  ) async {
    await open(tester);
    expect(menu(tester).items!.map((item) => item.value), [
      EventCategory.basic,
    ]);
    expect(menu(tester).value, EventCategory.basic);
  });

  testWidgets('an event saved as a holiday can move to another category', (
    tester,
  ) async {
    final start = DateTime(2026, 10, 30, 9);
    final closed = await open(
      tester,
      event: CalendarEvent(
        id: 'mine',
        title: '약속',
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.holiday,
        colorValue: EventCategory.holiday.colorValue,
        holiday: true,
        createdAt: start,
        updatedAt: start,
      ),
    );
    expect(menu(tester).value, isNull);
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(closed, isEmpty);

    await tester.ensureVisible(find.byType(DropdownButton<EventCategory>));
    await tester.tap(find.byType(DropdownButton<EventCategory>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('기본').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(closed.single!.category, EventCategory.basic);
  });

  testWidgets('a holiday template is not added right away', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    late WidgetRef host;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(settings)],
        child: Consumer(
          builder: (_, ref, _) {
            host = ref;
            return const SizedBox();
          },
        ),
      ),
    );
    await expectLater(
      createEventFromTemplate(
        host,
        EventTemplate(
          id: 't',
          name: '쉬는 날',
          title: '쉬는 날',
          startMinutes: 9 * 60,
          endMinutes: 10 * 60,
          categoryId: EventCategory.holiday.id,
        ),
        DateTime(2026, 10, 30),
      ),
      throwsA(
        isA<EventTemplateUnavailable>().having(
          (error) => error.message,
          'message',
          contains('공휴일 분류'),
        ),
      ),
    );
  });
}
