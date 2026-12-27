import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/presentation/timetable_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// #1443: closing an editor asks before it throws typed input away.
void main() {
  final course = TimetableClass(
    id: 'c',
    title: '자료구조',
    academicYear: 2026,
    semester: '2',
    meetings: const [
      ClassMeeting(id: 'm', weekday: 1, startMinute: 540, endMinute: 600),
    ],
  );

  Future<void> open(
    WidgetTester tester,
    Future<void> Function(BuildContext) show, {
    Locale locale = const Locale('ko'),
  }) async {
    await tester.binding.setSurfaceSize(const Size(600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => show(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> showEvent(BuildContext context) => showDialog<EventDraft>(
    context: context,
    builder: (_) => EventEditorDialog(initialDate: DateTime(2026, 3, 1)),
  );
  Future<void> showClass(BuildContext context, {TimetableClass? value}) async {
    final store = TimetableStore(await SharedPreferences.getInstance());
    if (context.mounted) await showClassEditor(context, store, course: value);
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> back(WidgetTester tester) => tester.binding.handlePopRoute();
  final editors =
      <
        String,
        (
          Future<void> Function(BuildContext),
          Finder,
          Finder,
          Map<String, Future<void> Function(WidgetTester)>,
        )
      >{
        'event editor': (
          showEvent,
          find.byType(EventEditorDialog),
          find.byType(TextField).first,
          {
            'back': back,
            'barrier': (tester) => tester.tapAt(const Offset(3, 3)),
            'escape': (tester) =>
                tester.sendKeyEvent(LogicalKeyboardKey.escape),
            'cancel': (tester) => tester.tap(find.text('취소')),
          },
        ),
        'class editor': (
          showClass,
          find.byKey(const ValueKey('class-editor-popup')),
          find.byKey(const ValueKey('class-title')),
          {'back': back, 'close': (tester) => tester.tap(find.byTooltip('닫기'))},
        ),
      };

  for (final MapEntry(key: name, value: (show, editor, title, closers))
      in editors.entries) {
    for (final MapEntry(key: closer, value: close) in closers.entries) {
      testWidgets('$closer asks before closing a changed $name', (
        tester,
      ) async {
        await open(tester, show);
        await tester.enterText(title, '회의');
        await tester.pump();
        await close(tester);
        await tester.pumpAndSettle();
        expect(find.text('입력한 내용을 버릴까요?'), findsOneWidget);

        await tester.tap(find.text('계속 편집'));
        await tester.pumpAndSettle();
        expect(editor, findsOneWidget);
        expect(find.text('회의'), findsOneWidget);

        await close(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.text('버리기'));
        await tester.pumpAndSettle();
        expect(editor, findsNothing);
        expect(find.text('open'), findsOneWidget);
      });

      testWidgets('$closer closes an unchanged $name at once', (tester) async {
        await open(tester, show);
        // Typing and removing it again leaves nothing to lose.
        await tester.enterText(title, '회의');
        await tester.enterText(title, '');
        await tester.pump();
        await close(tester);
        await tester.pumpAndSettle();
        expect(find.text('입력한 내용을 버릴까요?'), findsNothing);
        expect(editor, findsNothing);
        expect(find.text('open'), findsOneWidget);
      });
    }
  }

  testWidgets('a switch counts as a change of the event editor', (
    tester,
  ) async {
    await open(tester, showEvent);
    await tester.tap(find.widgetWithText(SwitchListTile, '종일'));
    await tester.pumpAndSettle();
    await back(tester);
    await tester.pumpAndSettle();
    expect(find.text('입력한 내용을 버릴까요?'), findsOneWidget);
    await tester.tap(find.text('계속 편집'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, '종일'));
    await tester.pumpAndSettle();
    await back(tester);
    await tester.pumpAndSettle();
    expect(find.byType(EventEditorDialog), findsNothing);
  });

  testWidgets('what a turned off repeat leaves behind is no change', (
    tester,
  ) async {
    await open(tester, showEvent);
    Future<void> pick(String field, String value) async {
      final menu = find.ancestor(
        of: find.text(field),
        matching: find.byWidgetPredicate(
          (widget) => widget is DropdownButtonFormField,
        ),
      );
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text(value).last);
      await tester.pumpAndSettle();
    }

    await pick('반복', '매주');
    await pick('반복 종료', '횟수 정하기');
    await pick('반복 종료', '날짜 정하기');
    await back(tester);
    await tester.pumpAndSettle();
    expect(find.text('입력한 내용을 버릴까요?'), findsOneWidget);
    await tester.tap(find.text('계속 편집'));
    await tester.pumpAndSettle();

    await pick('반복', '반복 없음');
    await back(tester);
    await tester.pumpAndSettle();
    expect(find.text('입력한 내용을 버릴까요?'), findsNothing);
    expect(find.byType(EventEditorDialog), findsNothing);
  });

  testWidgets('a removed or recolored class counts as a change', (
    tester,
  ) async {
    await open(tester, (context) => showClass(context, value: course));
    final color = find.byIcon(Icons.circle).first;
    await tester.ensureVisible(color);
    await tester.tap(color);
    await tester.pumpAndSettle();
    await back(tester);
    await tester.pumpAndSettle();
    expect(find.text('입력한 내용을 버릴까요?'), findsOneWidget);
  });

  for (final (locale, question) in [
    (const Locale('en'), 'Discard what you entered?'),
    (const Locale('ja'), '入力した内容を破棄しますか？'),
    (const Locale('zh', 'TW'), '要捨棄輸入的內容嗎？'),
  ]) {
    testWidgets('the question is translated to $locale', (tester) async {
      await open(tester, showEvent, locale: locale);
      await tester.enterText(find.byType(TextField).first, 'x');
      await back(tester);
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
    });
  }
}
