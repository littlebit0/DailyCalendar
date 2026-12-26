import 'dart:convert';
import 'dart:io';

import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/academic/university_directory.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/features/timetable/presentation/timetable_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The profile the school picker saves for each school with a timetable.
  Future<Map<String, AcademicProfile>> profiles() async {
    final directory = await UniversityDirectory.load();
    return {
      for (final school in directory.universities.where((s) => s.selectable))
        if (AcademicProfile(
              universityId: school.institutionId,
              universityName: school.institutionName,
              schoolKind: 'fourYear',
              campusId: school.id,
            )
            case final profile when profile.timetableSupported)
          profile.timetableUniversity!: profile,
    };
  }

  test('every school with a timetable has a readable name to show', () async {
    final names = {
      for (final entry in (await profiles()).entries)
        entry.key: entry.value.displayName,
    };
    final catalog =
        (jsonDecode(File('assets/timetable/catalog.json').readAsStringSync())
                as List)
            .map((path) => (path as String).split('/').last.split('-').first)
            .toSet();
    for (final code in catalog) {
      expect(names[code], matches(RegExp(r'^[가-힣]')), reason: code);
      for (final locale in AppLocalizations.supportedLocales) {
        final shown = AppLocalizations(locale).text(names[code]!);
        expect(shown.trim(), isNotEmpty, reason: '$code $locale');
        expect(shown, isNot(code));
      }
    }
  });

  testWidgets('course search shows the school name, never its code', (
    tester,
  ) async {
    final khu = (await tester.runAsync(profiles))!['khu']!;
    for (final locale in const [Locale('ko'), Locale('en'), Locale('ja')]) {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(locale),
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            appSettingsProvider.overrideWith(
              (_) => settings.load().copyWith(academicProfile: khu),
            ),
          ],
          child: MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(body: TimetablePage(loadCatalog: () async => [])),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('timetable-search')));
      await tester.pumpAndSettle();
      expect(find.text('경희대학교'), findsOneWidget, reason: '$locale');
      expect(find.text('khu'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
