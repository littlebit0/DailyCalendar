import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/presentation/timetable_page.dart';
import 'package:daily/features/timetable/presentation/weekly_timetable_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shows the timetable page alone in an area of [size].
Future<void> _show(
  WidgetTester tester,
  Size size,
  List<TimetableClass> courses, {
  double textScale = 1,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final settings = SettingsRepository(
    preferences: await SharedPreferences.getInstance(),
  );
  final store = settings.timetableStore;
  await store.selectTerm(2026, '2');
  for (final course in courses) {
    await store.save(course);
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
        home: const Scaffold(body: TimetablePage()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

TimetableClass _course(String id, List<ClassMeeting> meetings) =>
    TimetableClass(
      id: id,
      title: '수업 $id',
      academicYear: 2026,
      semester: '2',
      sourceType: meetings.isEmpty ? 'universityDataset' : 'manual',
      sourceId: meetings.isEmpty ? id : null,
      meetings: meetings,
    );

void main() {
  final courses = [
    _course('dated', [
      const ClassMeeting(
        id: 'm',
        weekday: 1,
        startMinute: 540,
        endMinute: 600,
        date: '2026-09-07',
      ),
    ]),
    _course('untimed', const []),
  ];
  final grid = find.byType(WeeklyTimetableGrid);
  final untimed = find.byKey(const ValueKey('timetable-untimed-untimed'));

  // The timetable area left on each phone in landscape.
  for (final (size, scale) in const [
    (Size(667, 259), 1.0),
    (Size(915, 324), 1.0),
    (Size(844, 329), 1.0),
    (Size(932, 369), 1.0),
    (Size(1000, 392), 1.0),
    (Size(844, 329), 1.6),
  ]) {
    testWidgets('class cells and untimed courses can be reached in '
        '${size.width}x${size.height}, text $scale (#1464)', (tester) async {
      await _show(tester, size, courses, textScale: scale);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(grid).height, greaterThanOrEqualTo(240));
      for (final target in [untimed, grid]) {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a tall screen does not scroll (#1464)', (tester) async {
    await _show(tester, const Size(390, 700), courses);
    final page = tester.getRect(find.byKey(const ValueKey('timetable-page')));
    expect(page, const Rect.fromLTWH(0, 0, 390, 700));
    expect(tester.takeException(), isNull);
  });
}
