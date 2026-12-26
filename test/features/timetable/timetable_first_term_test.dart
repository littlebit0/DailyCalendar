import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/data/timetable_sync_document.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:daily/features/timetable/presentation/university_course_page.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/timetable/presentation/timetable_page.dart';
import 'package:daily/features/timetable/presentation/weekly_timetable_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

TimetableClass _class(String id, int year, String semester) => TimetableClass(
  id: id,
  title: '수업 $id',
  academicYear: year,
  semester: semester,
  meetings: const [
    ClassMeeting(id: 'm', weekday: 1, startMinute: 540, endMinute: 600),
  ],
);

UniversityDataset _dataset(int year, String semester) =>
    UniversityDataset.fromJson({
      'schemaVersion': 1,
      'campus': 'seoul',
      'academicYear': year,
      'semester': semester,
      'publishedDate': '2026-09-23',
      'sourceUrl': 'https://www.smu.ac.kr',
      'courses': [
        {
          'sourceId': '$year-$semester',
          'campus': 'seoul',
          'academicYear': year,
          'semester': semester,
          'courseCode': 'A',
          'courseName': '강좌 $year-$semester',
          'section': '1',
          'professor': '',
          'credits': 3,
          'departmentCredits': {'학과': 3},
          'departments': ['학과'],
          'schedules': [
            {
              'weekday': 1,
              'startMinute': 540,
              'endMinute': 600,
              'classroom': '',
            },
          ],
        },
      ],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences preferences;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  TimetableStore store(DateTime now) =>
      TimetableStore(preferences, deviceId: 'device', now: () => now);

  Future<TimetableSyncDocument> drive(List<TimetableClass> classes) async {
    SharedPreferences.setMockInitialValues({});
    final other = TimetableStore(
      await SharedPreferences.getInstance(),
      deviceId: 'other',
      now: () => DateTime(2026, 9, 25),
    );
    for (final course in classes) {
      await other.save(course);
    }
    final document = other.syncDocument();
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    return document;
  }

  for (final (now, active) in [
    (DateTime(2026, 12, 31, 23, 59), (2026, '2')),
    (DateTime(2027, 1, 1), (2026, '2')),
    (DateTime(2027, 3, 8), (2026, '2')),
  ]) {
    test(
      'a new device opens the term of the received classes on $now',
      () async {
        final remote = await drive([
          _class('old', 2026, '1'),
          _class('latest', 2026, '2'),
        ]);
        final device = store(now);
        await device.mergeSyncDocument(remote);
        expect((device.activeYear, device.activeSemester), active);
        expect(device.activeClasses.single.id, 'latest');
        // Reopening the app keeps the same term.
        final reopened = store(now);
        expect((reopened.activeYear, reopened.activeSemester), active);
      },
    );
  }

  test('received classes of the current term win over a later term', () async {
    final remote = await drive([
      _class('now', 2027, '1'),
      _class('later', 2027, '2'),
    ]);
    final device = store(DateTime(2027, 1, 2));
    await device.mergeSyncDocument(remote);
    expect((device.activeYear, device.activeSemester), (2027, '1'));
  });

  test('a chosen term is never moved by received classes', () async {
    final remote = await drive([_class('latest', 2026, '2')]);
    final device = store(DateTime(2027, 1, 2));
    await device.selectTerm(2027, '1');
    await device.mergeSyncDocument(remote);
    expect((device.activeYear, device.activeSemester), (2027, '1'));
  });

  Widget app(TimetableStore store, List<UniversityDataset> catalog) =>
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
          home: UniversityCoursePage(
            store: store,
            initialCampus: 'seoul',
            loadCatalog: () async => catalog,
          ),
        ),
      );
  final openLatest = find.byKey(const ValueKey('course-open-latest-term'));

  testWidgets('January course search offers the latest published term', (
    tester,
  ) async {
    final device = store(DateTime(2027, 1, 2));
    await device.seedTermPeriods({
      timetableTermSyncKey(2026, '2'): TimetablePeriod(
        start: DateTime(2026, 9),
        end: DateTime(2026, 12, 21),
      ),
    });
    await tester.pumpWidget(
      app(device, [_dataset(2026, '1'), _dataset(2026, '2')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('26년도 2학기 자료 보기'), findsOneWidget);
    // Until the user taps it, a class added by hand stays in today's term.
    expect((device.activeYear, device.activeSemester), (2027, '1'));
    await tester.tap(openLatest);
    await tester.pumpAndSettle();
    expect((device.activeYear, device.activeSemester), (2026, '2'));
    expect(find.text('강좌 2026-2'), findsOneWidget);
    expect(openLatest, findsNothing);
  });

  testWidgets('a new term without a published period asks for one first', (
    tester,
  ) async {
    final device = store(DateTime(2027, 1, 2));
    await tester.pumpWidget(app(device, [_dataset(2026, '2')]));
    await tester.pumpAndSettle();
    await tester.tap(openLatest);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timetable-term-form')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('timetable-term-save')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timetable-period-error')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('timetable-term-cancel')));
    await tester.pumpAndSettle();
    expect((device.activeYear, device.activeSemester), (2027, '1'));
    expect(device.terms, isEmpty);
    expect(openLatest, findsOneWidget);
  });

  testWidgets('a saved term opens at once even without a period', (
    tester,
  ) async {
    final device = store(DateTime(2027, 1, 2));
    await device.save(_class('saved', 2026, '2'));
    await device.selectTerm(2027, '1');
    await tester.pumpWidget(app(device, [_dataset(2026, '2')]));
    await tester.pumpAndSettle();
    await tester.tap(openLatest);
    await tester.pumpAndSettle();
    expect((device.activeYear, device.activeSemester), (2026, '2'));
  });

  testWidgets('course search opens new term data directly once published', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(store(DateTime(2027, 1, 2)), [
        _dataset(2026, '2'),
        _dataset(2027, '1'),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('강좌 2027-1'), findsOneWidget);
    expect(openLatest, findsNothing);
  });

  testWidgets('the weekly view follows a term opened from course search', (
    tester,
  ) async {
    final settings = SettingsRepository(preferences: preferences);
    final device = settings.timetableStore;
    final start = DateTime(2020, 8, 31);
    await device.save(_class('saved', 2020, '2'));
    await device.setTermPeriod(
      2020,
      '2',
      TimetablePeriod(start: start, end: DateTime(2020, 12, 20)),
    );
    await device.selectTerm(2026, '2');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          timetableStoreProvider.overrideWithValue(device),
          appSettingsProvider.overrideWith((_) => settings.load()),
        ],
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
            body: TimetablePage(loadCatalog: () async => [_dataset(2020, '2')]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('timetable-week-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('timetable-search')));
    await tester.pumpAndSettle();
    await tester.tap(openLatest);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    final grid = tester.widget<WeeklyTimetableGrid>(
      find.byType(WeeklyTimetableGrid),
    );
    // A finished term opens on its last week (#1457).
    expect(grid.days.first, DateTime(2020, 12, 14));
    expect(grid.occurrences, hasLength(1));
  });

  testWidgets('the weekly view follows the first term received from Drive', (
    tester,
  ) async {
    final start = DateTime(2020, 8, 31);
    final other = TimetableStore(preferences, deviceId: 'other');
    await other.save(_class('saved', 2020, '2'));
    await other.setTermPeriod(
      2020,
      '2',
      TimetablePeriod(start: start, end: DateTime(2020, 12, 20)),
    );
    final received = other.syncDocument();
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final device = settings.timetableStore;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          timetableStoreProvider.overrideWithValue(device),
          appSettingsProvider.overrideWith((_) => settings.load()),
        ],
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
            body: TimetablePage(loadCatalog: () async => [_dataset(2020, '2')]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('timetable-week-toggle')));
    await tester.pumpAndSettle();
    await device.mergeSyncDocument(received);
    await tester.pumpAndSettle();
    expect(device.activeYear, 2020);
    final grid = tester.widget<WeeklyTimetableGrid>(
      find.byType(WeeklyTimetableGrid),
    );
    // A finished term opens on its last week (#1457).
    expect(grid.days.first, DateTime(2020, 12, 14));
    expect(grid.occurrences, hasLength(1));
  });
}
