import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

// #1455: the service the app uses must add the holidays; they are not stored.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('ko'));

  Future<Map<Object?, Object?>> refreshed({bool showHolidays = true}) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.save(
      settings.load().copyWith(
        language: AppLanguage.korean,
        calendarShowHolidays: showHolidays,
      ),
    );
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = DriftEventRepository(database);
    // Starts before Christmas and is all-day, so only the rule keeps it below.
    await repository.save(
      CalendarEvent(
        id: 'trip',
        title: '여행',
        startAt: DateTime(2026, 12, 24),
        endAt: DateTime(2026, 12, 27),
        allDay: true,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        deviceId: 'test',
      ),
    );
    const channel = MethodChannel(CalendarWidgetChannelContract.appleChannel);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late Map<Object?, Object?> snapshot;
    messenger.setMockMethodCallHandler(channel, (call) async {
      snapshot = call.arguments as Map<Object?, Object?>;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = CalendarWidgetService(
      eventRepository: repository,
      settingsRepository: settings,
      targetPlatform: TargetPlatform.iOS,
      channel: channel,
    );
    addTearDown(service.dispose);
    await service.refresh(now: DateTime(2026, 12, 25, 9));
    return snapshot;
  }

  List<Object?> titles(Object? events) => [
    for (final event in events as List) (event as Map)['title'],
  ];
  Map<Object?, Object?> day(Object? days, String date) =>
      (days as List).cast<Map>().singleWhere((day) => day['date'] == date);

  test('holidays lead their day in the month, today and week data', () async {
    final snapshot = await refreshed();
    final christmas = day(snapshot['monthDays'], '2026-12-25');
    expect(titles(christmas['events']), ['성탄절', '여행']);
    expect(christmas['eventCount'], 2);
    expect(titles(day(snapshot['monthDays'], '2027-01-01')['events']), ['신정']);
    expect(titles(snapshot['todayEvents']), ['성탄절', '여행']);
    // Native widgets leave out the completion button by this flag.
    expect(
      [
        for (final event in snapshot['todayEvents'] as List)
          (event as Map)['holiday'],
      ],
      [true, false],
    );
    expect(titles(day(snapshot['dailyViews'], '2026-12-25')['todayEvents']), [
      '성탄절',
      '여행',
    ]);
  });

  test(
    'next month keeps its holidays when the month changes (#1422)',
    () async {
      final next = (await refreshed())['nextMonth'] as Map;
      expect(titles(day(next['monthDays'], '2027-01-01')['events']), ['신정']);
      final hidden = (await refreshed(showHolidays: false))['nextMonth'] as Map;
      expect(titles(day(hidden['monthDays'], '2027-01-01')['events']), isEmpty);
    },
  );

  test('the Lock Screen list keeps only the events that are left', () async {
    expect(titles((await refreshed())['scheduleEvents']), ['여행']);
  });

  test('nothing is added while holidays are turned off', () async {
    final snapshot = await refreshed(showHolidays: false);
    expect(titles(day(snapshot['monthDays'], '2026-12-25')['events']), ['여행']);
    expect(titles(snapshot['todayEvents']), ['여행']);
  });
}
