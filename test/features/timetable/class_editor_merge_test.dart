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

const _monday = ClassMeeting(
  id: 'monday',
  weekday: 1,
  startMinute: 540,
  endMinute: 600,
  classroom: 'A101',
);
const _wednesday = ClassMeeting(
  id: 'wednesday',
  weekday: 3,
  startMinute: 540,
  endMinute: 600,
  classroom: 'A101',
);

/// #1458
void main() {
  late SettingsRepository settings;
  late TimetableStore store;

  // Under the fake clock, futures made in setUp never complete.
  Future<void> start() async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    store = settings.timetableStore;
  }

  TimetableClass course({
    String title = '자료구조',
    String professor = '김교수',
    int colorValue = 0xff2563eb,
    LectureMode mode = LectureMode.inPerson,
    List<ClassMeeting> meetings = const [_monday, _wednesday],
  }) => TimetableClass(
    id: 'course',
    title: title,
    academicYear: store.activeYear,
    semester: store.activeSemester,
    professor: professor,
    colorValue: colorValue,
    defaultMode: mode,
    meetings: meetings,
  );

  /// The other device's version, as a sync merge leaves it in the store.
  const movedMonday = ClassMeeting(
    id: 'monday',
    weekday: 1,
    startMinute: 600,
    endMinute: 660,
    classroom: 'B202',
  );
  TimetableClass remote({
    List<ClassMeeting> meetings = const [movedMonday, _wednesday],
  }) => course(
    title: '자료구조론',
    professor: '이교수',
    colorValue: 0xffef4444,
    mode: LectureMode.values.firstWhere(
      (mode) =>
          mode != LectureMode.inPerson &&
          mode != LectureMode.cancelled &&
          mode != LectureMode.exam,
    ),
    meetings: meetings,
  );

  Future<void> open(
    WidgetTester tester,
    Future<void> Function(BuildContext context) show,
  ) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
                onPressed: () => show(context),
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
  }

  Future<void> openEditor(WidgetTester tester) => open(
    tester,
    (context) => showClassEditor(context, store, course: store.classes.single),
  );

  Finder field(String label) => find.widgetWithText(TextFormField, label);

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('class-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('class-editor-popup')), findsNothing);
  }

  List<Object> blocks() => [
    for (final m in store.classes.single.meetings)
      (m.id, m.startMinute, m.classroom),
  ];

  testWidgets('saving only a memo keeps every change of the other device', (
    tester,
  ) async {
    await start();
    await store.save(course());
    await openEditor(tester);
    await store.save(remote());
    await tester.enterText(find.byType(TextFormField).last, '계산기');
    await save(tester);

    final saved = store.classes.single;
    expect(saved.note, '계산기');
    expect(saved.title, '자료구조론');
    expect(saved.professor, '이교수');
    expect(saved.colorValue, 0xffef4444);
    expect(saved.defaultMode, remote().defaultMode);
    expect(blocks(), [('monday', 600, 'B202'), ('wednesday', 540, 'A101')]);
  });

  testWidgets('a field changed on both devices takes the later save', (
    tester,
  ) async {
    await start();
    await store.save(course());
    await openEditor(tester);
    await store.save(remote());
    await tester.enterText(field('과목명'), '알고리즘');
    await save(tester);
    expect(store.classes.single.title, '알고리즘');
    expect(store.classes.single.professor, '이교수');
  });

  testWidgets('removing a block keeps the other device\'s change, addition and '
      'removal of other blocks', (tester) async {
    await start();
    const friday = ClassMeeting(
      id: 'friday',
      weekday: 5,
      startMinute: 540,
      endMinute: 600,
    );
    const added = ClassMeeting(
      id: 'added',
      weekday: 4,
      startMinute: 780,
      endMinute: 840,
    );
    await store.save(course(meetings: const [_monday, _wednesday, friday]));
    await openEditor(tester);
    await store.save(remote(meetings: const [movedMonday, _wednesday, added]));
    await tester.tap(find.byIcon(Icons.remove_circle_outline).at(1));
    await tester.pumpAndSettle();
    await save(tester);
    expect(blocks(), [('monday', 600, 'B202'), ('added', 780, '')]);
  });

  final sheets = <String, Future<void> Function(BuildContext context)>{
    'details': (context) =>
        showTimetableClassDetails(context, store, store.classes.single),
    'occurrence': (context) => showClassOccurrence(
      context,
      store,
      ClassOccurrence(
        store.classes.single,
        _monday,
        DateTime(2026, 9, 7),
        LectureMode.inPerson,
      ),
    ),
  };
  for (final MapEntry(key: name, value: show) in sheets.entries) {
    testWidgets('the $name window opens the editor with the class as it is '
        'now', (tester) async {
      await start();
      await store.save(course());
      await open(tester, show);
      await store.save(remote());
      await tester.tap(find.text('수업 수정'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '자료구조론'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, '이교수'), findsOneWidget);
    });

    testWidgets('the $name window says that a deleted class cannot be '
        'edited and does not bring it back', (tester) async {
      await start();
      await store.save(course());
      await open(tester, show);
      await store.remove('course');
      await tester.tap(find.text('수업 수정'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('class-save')));
      await tester.pumpAndSettle();
      // The editor stays open, so what was typed is not lost.
      expect(find.byKey(const ValueKey('class-editor-popup')), findsOneWidget);
      expect(find.text('다른 기기에서 지운 수업이라 저장하지 않았어요.'), findsWidgets);
      expect(store.classes, isEmpty);
    });
  }
}
