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
  final title = find.byKey(const ValueKey('class-title'));
  final save = find.byKey(const ValueKey('class-save'));

  for (final (size, blocks, unfocus) in const [
    (Size(390, 844), 1, false),
    (Size(390, 844), 5, false),
    (Size(390, 844), 8, true),
    (Size(390, 600), 5, true),
    (Size(844, 390), 1, false),
    (Size(844, 390), 3, true),
  ]) {
    testWidgets('an empty title is shown with its reason: '
        '${size.width}x${size.height}, $blocks blocks (#1460)', (tester) async {
      final course = _course([
        for (var i = 0; i < blocks; i++)
          ClassMeeting(
            id: 'm$i',
            weekday: 1 + i % 7,
            startMinute: 540 + i * 60,
            endMinute: 590 + i * 60,
          ),
      ]);
      await _show(
        tester,
        size,
        (context) => showClassEditor(context, _store, course: course),
        courses: [course],
      );
      await tester.enterText(title, ' ');
      if (unfocus) FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      // Found without the title field, which the list drops when scrolled away.
      final list = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(save, 200, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(title.hitTestable(), findsOneWidget);
      final reason = tester.getRect(find.text('꼭 입력해 주세요.'));
      expect(reason.top, greaterThan(0));
      expect(reason.bottom, lessThan(size.height));
      expect(find.textContaining('저장하지 못했어요'), findsNothing);
      expect(_store.classes.single.title, '자료구조');

      // Fixing it saves as usual.
      await tester.enterText(title, '알고리즘');
      await tester.scrollUntilVisible(save, 200, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(_store.classes.single.title, '알고리즘');
    });
  }
}
