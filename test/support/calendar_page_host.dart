import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/time/calendar_clock.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

/// Shows the real calendar page on settings kept in memory.
///
/// Events come from [repository] when given, otherwise from [events] (none by
/// default). [preferences] are the stored values before the app starts and
/// [change] edits the loaded settings. [unlistedCategories] are the categories
/// that only events still use.
Future<({SettingsRepository settings, ProviderContainer container})>
pumpCalendarPage(
  WidgetTester tester, {
  Size size = const Size(400, 860),
  Map<String, Object> preferences = const {},
  AppSettings Function(AppSettings settings)? change,
  SettingsRepository Function(SharedPreferences preferences)?
  settingsRepository,
  Stream<List<CalendarEvent>> Function(CalendarRange range)? events,
  List<EventCategory> unlistedCategories = const [],
  EventRepository? repository,
  List<Override> overrides = const [],
  Locale locale = const Locale('ko'),
  ThemeData? theme,
  CalendarNow now = DateTime.now,
  Widget page = const MonthCalendarPage(),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(preferences);
  FlutterSecureStorage.setMockInitialValues({});
  PackageInfo.setMockInitialValues(
    appName: 'Daily',
    packageName: 'daily.test',
    version: '4.2.0',
    buildNumber: '420',
    buildSignature: '',
  );
  final stored = await SharedPreferences.getInstance();
  final settings =
      settingsRepository?.call(stored) ??
      SettingsRepository(preferences: stored);
  if (change != null) await settings.save(change(settings.load()));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        appSettingsProvider.overrideWith((_) => settings.load()),
        timetableStoreProvider.overrideWithValue(settings.timetableStore),
        googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
        if (repository != null)
          eventRepositoryProvider.overrideWithValue(repository)
        else ...[
          eventsInRangeProvider.overrideWith(
            (_, range) =>
                events?.call(range) ?? Stream.value(const <CalendarEvent>[]),
          ),
          unlistedCategoriesProvider.overrideWith(
            (_) => Stream.value(unlistedCategories),
          ),
        ],
        ...overrides,
      ],
      child: CalendarClockScope(
        now: now,
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: theme ?? DailyTheme.light(),
          home: page,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (
    settings: settings,
    container: ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    ),
  );
}
