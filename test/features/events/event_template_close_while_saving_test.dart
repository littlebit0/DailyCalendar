import 'dart:async';

import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// #1441: closing the editor while a template is being saved.
void main() {
  final template = EventTemplate(
    id: 't1',
    name: '저녁 운동',
    title: '운동',
    startMinutes: 19 * 60,
    endMinutes: 20 * 60,
    categoryId: EventCategory.basic.id,
  );

  Future<void> open(
    WidgetTester tester, {
    Future<void> Function(EventTemplate, DateTime)? onQuickAdd,
    Future<void> Function(EventDraft)? onSaveTemplate,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<EventDraft>(
                context: context,
                builder: (_) => EventEditorDialog(
                  initialDate: DateTime(2026, 10, 30),
                  initialTitle: '운동',
                  templates: [template],
                  onQuickAdd: onQuickAdd,
                  onSaveTemplate: onSaveTemplate,
                ),
              ),
              child: const Text('달력'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('달력'));
    await tester.pumpAndSettle();
  }

  final closers = <String, Future<void> Function(WidgetTester)>{
    'cancel': (tester) => tester.tap(find.text('취소'), warnIfMissed: false),
    'barrier': (tester) => tester.tapAt(const Offset(5, 5)),
    'escape': (tester) => tester.sendKeyEvent(LogicalKeyboardKey.escape),
    'back': (tester) => tester.binding.handlePopRoute(),
  };

  for (final MapEntry(key: name, value: close) in closers.entries) {
    for (final delay in [0, 40, 140, 1000]) {
      testWidgets('$name during a quick add finishing after ${delay}ms', (
        tester,
      ) async {
        final save = Completer<void>();
        await open(tester, onQuickAdd: (_, _) => save.future);
        await tester.tap(find.text('저녁 운동'));
        await tester.pump();

        await close(tester);
        await tester.pump();
        await tester.pump(Duration(milliseconds: delay));
        expect(find.byType(EventEditorDialog), findsOneWidget);

        save.complete();
        await tester.pumpAndSettle();
        expect(find.byType(EventEditorDialog), findsNothing);
        expect(find.text('달력'), findsOneWidget);
        expect(find.byType(SnackBar), findsOneWidget);
      });
    }

    testWidgets('$name while saving as a template', (tester) async {
      final save = Completer<void>();
      await open(tester, onSaveTemplate: (_) => save.future);
      await tester.tap(find.text('템플릿으로 저장'));
      await tester.pump();

      await close(tester);
      await tester.pumpAndSettle();
      expect(find.byType(EventEditorDialog), findsOneWidget);

      save.complete();
      await tester.pumpAndSettle();
      expect(find.byType(EventEditorDialog), findsOneWidget);
    });

    testWidgets('$name closes the editor after a failed quick add', (
      tester,
    ) async {
      await open(
        tester,
        onQuickAdd: (_, _) async => throw StateError('disk full'),
      );
      await tester.tap(find.text('저녁 운동'));
      await tester.pumpAndSettle();
      expect(find.text('템플릿으로 일정을 추가하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);

      await close(tester);
      await tester.pumpAndSettle();
      expect(find.byType(EventEditorDialog), findsNothing);
      expect(find.text('달력'), findsOneWidget);
    });
  }

  testWidgets('a save finishing under another route closes only the editor', (
    tester,
  ) async {
    final save = Completer<void>();
    await open(tester, onQuickAdd: (_, _) => save.future);
    await tester.tap(find.text('저녁 운동'));
    await tester.pump();
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(EventEditorDialog)),
        builder: (_) => const AlertDialog(content: Text('업데이트 안내')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    save.complete();
    await tester.pumpAndSettle();
    expect(find.byType(EventEditorDialog), findsNothing);
    expect(find.text('업데이트 안내'), findsOneWidget);
    expect(find.text('달력'), findsOneWidget);
  });
}
