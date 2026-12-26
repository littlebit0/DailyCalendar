import 'dart:async';

import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:daily/features/timetable/presentation/timetable_page.dart';
import 'package:daily/features/timetable/presentation/timetable_term_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Holds the write of every dialog action until [gate] completes.
class _SlowStore extends TimetableStore {
  _SlowStore(super.preferences);
  Completer<void>? gate;

  Future<void> _wait() async => gate?.future;

  @override
  Future<void> save(TimetableClass value) async {
    await _wait();
    await super.save(value);
  }

  @override
  Future<void> remove(String id) async {
    await _wait();
    await super.remove(id);
  }

  @override
  Future<void> setOverride(
    String classId,
    String meetingId,
    DateTime date,
    LectureMode? mode,
  ) async {
    await _wait();
    await super.setOverride(classId, meetingId, date, mode);
  }

  @override
  Future<void> selectTerm(int year, String semester) async {
    await _wait();
    await super.selectTerm(year, semester);
  }

  @override
  Future<void> createTerm(
    int year,
    String semester, {
    String? name,
    required TimetablePeriod period,
  }) async {
    await _wait();
    await super.createTerm(year, semester, name: name, period: period);
  }

  @override
  Future<void> setTermPeriod(
    int year,
    String semester,
    TimetablePeriod period,
  ) async {
    await _wait();
    await super.setTermPeriod(year, semester, period);
  }
}

/// #1515: a dialog closed while it saves must not take the page below with it.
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
  final period = TimetablePeriod(
    start: DateTime(2026, 9, 1),
    end: DateTime(2026, 12, 21),
  );

  Future<_SlowStore> open(
    WidgetTester tester,
    Future<void> Function(BuildContext, TimetableStore) show,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = _SlowStore(await SharedPreferences.getInstance());
    await store.createTerm(2026, '2', period: period);
    await store.save(course);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('ko'),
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
                onPressed: () => show(context, store),
                child: const Text('시간표'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('시간표'));
    await tester.pumpAndSettle();
    return store;
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pump();
  }

  Finder key(String value) => find.byKey(ValueKey(value));

  /// The dialog, how it opens, and what starts its save.
  final dialogs =
      <
        String,
        (
          Finder,
          Future<void> Function(BuildContext, TimetableStore),
          Future<void> Function(WidgetTester),
        )
      >{
        'term picker': (
          key('timetable-term-list'),
          showTimetablePicker,
          (tester) => tap(tester, key('timetable-term-2026-2')),
        ),
        'term period': (
          key('timetable-term-form'),
          (context, store) =>
              showTimetablePeriodEditor(context, store, 2026, '2'),
          (tester) => tap(tester, key('timetable-term-save')),
        ),
        'class editor save': (
          key('class-editor-popup'),
          (context, store) => showClassEditor(context, store, course: course),
          (tester) => tap(tester, key('class-save')),
        ),
        'class delete': (
          key('class-editor-popup'),
          (context, store) => showClassEditor(context, store, course: course),
          (tester) async {
            await tap(tester, find.byTooltip('삭제').first);
            await tester.pumpAndSettle();
            await tester.tap(find.widgetWithText(FilledButton, '삭제'));
            await tester.pump(const Duration(milliseconds: 400));
          },
        ),
        'occurrence mode': (
          key('occurrence-mode-dialog'),
          (context, store) => showOccurrenceMode(
            context,
            store,
            course,
            meeting: course.meetings.first,
            date: DateTime(2026, 9, 7),
          ),
          (tester) => tap(tester, key('occurrence-mode-save')),
        ),
      };
  final closers = <String, Future<void> Function(WidgetTester)>{
    'back': (tester) => tester.binding.handlePopRoute(),
    'barrier': (tester) => tester.tapAt(const Offset(3, 3)),
    'escape': (tester) => tester.sendKeyEvent(LogicalKeyboardKey.escape),
  };

  for (final MapEntry(key: name, value: (dialog, show, save))
      in dialogs.entries) {
    for (final MapEntry(key: closer, value: close) in closers.entries) {
      testWidgets('$closer does not close the $name while it saves', (
        tester,
      ) async {
        for (final delay in [0, 100, 400]) {
          final store = await open(tester, show);
          final gate = store.gate = Completer<void>();
          await save(tester);
          await close(tester);
          await tester.pump();
          await tester.pump(Duration(milliseconds: delay));
          expect(dialog, findsOneWidget);

          gate.complete();
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
          expect(find.text('시간표'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    testWidgets('a failed save leaves the $name open and closable', (
      tester,
    ) async {
      final store = await open(tester, show);
      final gate = store.gate = Completer<void>();
      await save(tester);
      gate.completeError(StateError('disk full'));
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(find.text('시간표'), findsOneWidget);
    });
  }

  for (final delay in [0, 40, 100, 200, 400]) {
    testWidgets('dragging the term picker away ${delay}ms before the save ends '
        'keeps the page', (tester) async {
      final store = await open(tester, showTimetablePicker);
      final gate = store.gate = Completer<void>();
      await tap(tester, key('timetable-term-2026-2'));
      await tester.fling(find.text('시간표 선택'), const Offset(0, 500), 2000);
      await tester.pump();
      await tester.pump(Duration(milliseconds: delay));
      gate.complete();
      await tester.pumpAndSettle();
      expect(key('timetable-term-list'), findsNothing);
      expect(find.text('시간표'), findsOneWidget);
    });
  }

  testWidgets('a created term closes its form and the picker only', (
    tester,
  ) async {
    final store = await open(
      tester,
      (context, store) => showTimetablePicker(
        context,
        store,
        suggestPeriod: (_, _) async => period,
      ),
    );
    await tap(tester, key('timetable-term-2026-여름'));
    await tester.pumpAndSettle();
    final gate = store.gate = Completer<void>();
    await tap(tester, key('timetable-term-save'));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 100));
    expect(key('timetable-term-form'), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(store.activeSemester, '여름');
    expect(key('timetable-term-list'), findsNothing);
    expect(find.text('시간표'), findsOneWidget);
  });
}
