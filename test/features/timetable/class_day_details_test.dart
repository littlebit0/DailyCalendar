import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/presentation/timetable_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

late TimetableStore _store;

/// Shows [open] over an app of [size] and returns once it has settled.
Future<void> _show(
  WidgetTester tester,
  Size size,
  void Function(BuildContext context) open, {
  List<TimetableClass> courses = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final settings = SettingsRepository(
    preferences: await SharedPreferences.getInstance(),
  );
  _store = settings.timetableStore;
  await _store.selectTerm(2026, '2');
  for (final course in courses) {
    await _store.save(course);
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [settingsRepositoryProvider.overrideWithValue(settings)],
      child: MaterialApp(
        locale: const Locale('ko'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => open(context),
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

TimetableClass _course(List<ClassMeeting> meetings) => TimetableClass(
  id: 'course',
  title: '자료구조',
  academicYear: 2026,
  semester: '2',
  meetings: meetings,
);

void main() {
  final monday = DateTime(2026, 9, 7);
  final course = _course(const [
    ClassMeeting(
      id: 'late',
      weekday: 1,
      startMinute: 840,
      endMinute: 890,
      classroom: '공학관 305',
    ),
    ClassMeeting(id: 'first', weekday: 1, startMinute: 540, endMinute: 590),
    ClassMeeting(id: 'second', weekday: 1, startMinute: 600, endMinute: 650),
    ClassMeeting(id: 'other', weekday: 3, startMinute: 700, endMinute: 750),
  ]);

  Future<void> open(WidgetTester tester) => _show(
    tester,
    const Size(390, 844),
    (context) => showClassOccurrence(
      context,
      _store,
      ClassOccurrence(course, course.meetings[2], monday, LectureMode.inPerson),
    ),
    courses: [course],
  );

  testWidgets('a class day lists every block its change applies to (#1463)', (
    tester,
  ) async {
    await open(tester);
    final times = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.textContaining(' – '),
    );
    expect(tester.widgetList<Text>(times).map((text) => text.data), [
      contains('9:00'),
      contains('10:00'),
      contains('14:00'),
    ]);
    expect(find.text('공학관 305'), findsOneWidget);

    await tester.tap(find.text('이번 수업 방식'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('occurrence-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('휴강').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    final saved = _store.classes.single;
    expect(saved.overrides.keys.toSet(), {
      'late/2026-09-07',
      'first/2026-09-07',
      'second/2026-09-07',
    });
    expect(saved.overrides.values.toSet(), {LectureMode.cancelled});
  });

  testWidgets('a new exam starts from the whole class day (#1463)', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('이번 수업 방식'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('occurrence-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시험').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    final exam = _store.classes.single.exams.values.single;
    expect((exam.startMinute, exam.endMinute), (540, 900));
  });
}
