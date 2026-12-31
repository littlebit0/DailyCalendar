import 'dart:async';

import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/time/calendar_clock.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/ads/ads_allowed.dart';
import 'package:daily/features/ads/day_list_ad.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'event_command_harness.dart';

/// The real calendar page and event commands on an in-memory event list.
class CalendarPageHarness {
  CalendarPageHarness._(this.container, this.events, this.settings);

  final ProviderContainer container;
  final MemoryEventRepository events;
  final SettingsRepository settings;

  static Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    required List<CalendarEvent> events,
    required Size size,
    TargetPlatform platform = TargetPlatform.iOS,
    CalendarViewMode view = CalendarViewMode.month,
    DateTime? date,
    AppSettings Function(AppSettings settings)? configure,
    EdgeInsets safeArea = EdgeInsets.zero,
    double textScale = 1,
    bool dark = false,
    CalendarNow now = DateTime.now,
    AdLoader? ads,
    bool digestAvailable = false,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily.test',
      version: '4.3.1',
      buildNumber: '431',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
      digestAvailable: digestAvailable,
      now: now,
    );
    // Holidays of the tested dates would add rows to the day lists.
    final initial = settings.load().copyWith(calendarShowHolidays: false);
    await settings.save(configure?.call(initial) ?? initial);
    final repository = MemoryEventRepository(events);
    addTearDown(repository.close);
    final day = date ?? DateTime.now();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (ads != null) ...[
            adsAllowedProvider.overrideWithValue(true),
            adLoaderProvider.overrideWithValue(ads),
          ],
          settingsRepositoryProvider.overrideWithValue(settings),
          appSettingsProvider.overrideWith((_) => settings.load()),
          timetableStoreProvider.overrideWithValue(settings.timetableStore),
          eventRepositoryProvider.overrideWithValue(repository),
          notificationServiceProvider.overrideWithValue(
            RecordingNotifications(),
          ),
          syncServiceProvider.overrideWithValue(RecordingSync()),
          googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
          calendarViewModeProvider.overrideWith((_) => view),
          visibleMonthProvider.overrideWith(
            (_) => DateTime(day.year, day.month),
          ),
          selectedDateProvider.overrideWith(
            (_) => DateTime(day.year, day.month, day.day),
          ),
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
          // The default ink needs a shader asset that quick local runs leave out.
          theme: (dark ? DailyTheme.dark : DailyTheme.light)(
            settings.load().design,
          ).copyWith(splashFactory: InkRipple.splashFactory),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: safeArea,
              viewPadding: safeArea,
              textScaler: TextScaler.linear(textScale),
            ),
            child: CalendarClockScope(now: now, child: child!),
          ),
          home: const MonthCalendarPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return CalendarPageHarness._(
      ProviderScope.containerOf(tester.element(find.byType(MonthCalendarPage))),
      repository,
      settings,
    );
  }

  /// Lets a drop finish. Its save asks platform channels, whose answers come
  /// from outside the test's fake time.
  static Future<void> finishSaves(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// Removes the page and the platform override; call at the end of a test.
  static Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    debugDefaultTargetPlatformOverride = null;
  }

  /// The stored manual order of [day], or null when none was saved.
  List<String>? order(DateTime day) =>
      settings.load().calendarManualEventOrders[_dateKey(day)]?.eventKeys;

  static String _dateKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';
}

/// Picks up [source] with a long press, as every calendar surface expects.
Future<TestGesture> liftEvent(WidgetTester tester, Offset source) async {
  final gesture = await tester.startGesture(source);
  await tester.pump(const Duration(milliseconds: 400));
  return gesture;
}

CalendarEvent pageEvent(
  String id,
  DateTime start, {
  Duration length = const Duration(hours: 1),
  bool allDay = false,
}) => CalendarEvent(
  id: id,
  title: id,
  startAt: start,
  endAt: start.add(length),
  allDay: allDay,
  category: EventCategory.basic,
  colorValue: EventCategory.basic.colorValue,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

class MemoryEventRepository extends Fake implements EventRepository {
  MemoryEventRepository(Iterable<CalendarEvent> events)
    : _events = {for (final event in events) event.id: event};

  final Map<String, CalendarEvent> _events;
  final _changes = StreamController<void>.broadcast();

  /// Writes of an event listed here wait for its completer.
  final held = <String, Completer<void>>{};

  /// Reads that go on after this day fail.
  DateTime? failsAfter;

  CalendarEvent operator [](String id) => _events[id]!;
  Future<void> close() => _changes.close();

  List<CalendarEvent> _inRange(DateTime start, DateTime end) => [
    for (final event in _events.values)
      if (event.deletedAt == null && event.overlaps(start, end)) event,
  ];

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime start,
    DateTime end,
  ) async* {
    if (failsAfter case final day? when end.isAfter(day)) {
      throw StateError('read');
    }
    yield _inRange(start, end);
    await for (final _ in _changes.stream) {
      yield _inRange(start, end);
    }
  }

  @override
  Future<List<CalendarEvent>> eventsInRange(
    DateTime start,
    DateTime end,
  ) async => _inRange(start, end);

  @override
  Future<List<CalendarEvent>> search(String query) async => [
    for (final event in _events.values)
      if (event.deletedAt == null && event.title.contains(query)) event,
  ];

  @override
  Future<CalendarEvent?> findById(String id) async => _events[id];

  @override
  Future<List<CalendarEvent>> pendingSyncEvents() async => const [];

  @override
  Future<List<CalendarEvent>> allEventsForSync() async => [..._events.values];

  @override
  Future<void> save(CalendarEvent event) => saveAllAtomically([event]);

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {
    for (final event in events) {
      await held[event.id]?.future;
    }
    for (final event in events) {
      _events[event.id] = event;
    }
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> incoming, {
    required RestoredEventResolver resolve,
  }) async {
    final mutations = [
      for (final event in incoming)
        EventRestoreMutation(
          previous: _events[event.id],
          current: resolve(_events[event.id], event),
        ),
    ];
    await saveAllAtomically([
      for (final mutation in mutations)
        if (!identical(mutation.previous, mutation.current)) mutation.current,
    ]);
    return mutations;
  }

  @override
  Future<void> delete(String eventId, {void Function()? beforeWrite}) async {
    beforeWrite?.call();
    _events.remove(eventId);
    _changes.add(null);
  }
}
