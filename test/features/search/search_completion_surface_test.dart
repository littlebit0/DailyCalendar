import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/theme/event_completion_style.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('search completion uses its actual $brightness card surface', (
      tester,
    ) async {
      final event = CalendarEvent(
        id: 'yellow',
        title: 'Yellow completed event',
        startAt: DateTime(2026, 9, 1),
        endAt: DateTime(2026, 9, 2),
        allDay: true,
        completed: true,
        category: EventCategory.basic,
        colorValue: 0xffffff00,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            timetableStoreProvider.overrideWithValue(settings.timetableStore),
            googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
            eventRepositoryProvider.overrideWithValue(_SearchRepository(event)),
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
            theme: ThemeData(brightness: brightness),
            home: const MonthCalendarPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('검색').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Yellow');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      final titleFinder = find.text(event.title);
      final title = tester.widget<Text>(titleFinder);
      final material = tester.widget<Material>(
        find.ancestor(of: titleFinder, matching: find.byType(Material)).first,
      );
      expect(
        calendarEventContrast(title.style!.color!, material.color!),
        greaterThanOrEqualTo(4.5),
      );
      expect(event.colorValue, 0xffffff00);
      expect(
        title.style!.decorationColor,
        brightness == Brightness.dark ? Colors.white : Colors.black,
      );
      expect(title.style!.decoration, TextDecoration.lineThrough);
      expect(tester.takeException(), isNull);
    });
  }
}

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

class _SearchRepository implements EventRepository {
  _SearchRepository(this.event);
  final CalendarEvent event;
  @override
  Future<List<CalendarEvent>> search(String query) async => [event];
  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) => Stream.value(const []);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
