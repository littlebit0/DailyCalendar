import 'dart:ui' show Tristate;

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
  testWidgets('only the chosen class colour is announced as selected (#1465)', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _show(
      tester,
      const Size(390, 1200),
      (context) => showClassEditor(context, _store),
    );
    final colors = find.byWidgetPredicate(
      (widget) =>
          widget is IconButton && (widget.tooltip?.startsWith('색상 #') ?? false),
    );
    expect(colors, findsAtLeastNWidgets(6));
    List<int> selected() => [
      for (var i = 0; i < colors.evaluate().length; i++)
        if (tester.getSemantics(colors.at(i)).flagsCollection.isSelected ==
            Tristate.isTrue)
          i,
    ];
    expect(selected(), hasLength(1));
    final other = selected().single == 0 ? 1 : 0;
    await tester.tap(colors.at(other));
    await tester.pumpAndSettle();
    expect(selected(), [other]);
    expect(
      tester.getSemantics(colors.at(other)),
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    semantics.dispose();
  });
}
