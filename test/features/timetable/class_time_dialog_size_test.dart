import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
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
  void Function(BuildContext context) open,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final settings = SettingsRepository(
    preferences: await SharedPreferences.getInstance(),
  );
  _store = settings.timetableStore;
  await _store.selectTerm(2026, '2');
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

void main() {
  for (final (size, keyboard, scale) in const [
    (Size(844, 390), 0.0, 1.0),
    (Size(844, 390), 200.0, 1.0),
    (Size(667, 375), 0.0, 1.0),
    (Size(320, 568), 253.0, 1.0),
    (Size(375, 667), 260.0, 1.0),
    (Size(360, 640), 260.0, 1.3),
    (Size(390, 844), 336.0, 1.0),
  ]) {
    testWidgets(
      'every field of the class time dialog can be reached: '
      '${size.width}x${size.height}, keyboard $keyboard, text $scale (#1459)',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _show(
          tester,
          size,
          (context) => showClassEditor(context, _store),
        );
        final block = find.text('강의실 미지정');
        await tester.ensureVisible(block);
        await tester.pumpAndSettle();
        await tester.tap(block);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final dialog = find.byType(AlertDialog);
        final room = find.descendant(
          of: dialog,
          matching: find.widgetWithText(TextFormField, '강의실'),
        );
        await tester.ensureVisible(room);
        await tester.pumpAndSettle();
        await tester.tap(room);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        await tester.ensureVisible(room);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(room.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(room).bottom,
          lessThanOrEqualTo(size.height - keyboard),
        );
        await tester.enterText(room, '공학관 201');
        // Lets the scroll to the caret finish before moving on.
        await tester.pumpAndSettle();

        for (final key in ['class-meeting-start', 'class-meeting-end']) {
          final field = find.byKey(ValueKey(key));
          await tester.ensureVisible(field);
          await tester.pumpAndSettle();
          expect(field.hitTestable(), findsOneWidget);
        }
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('저장')),
        );
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(find.text('공학관 201'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
