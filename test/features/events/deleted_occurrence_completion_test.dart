import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Notifications extends Fake implements NotificationService {
  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {}
  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {}
}

class _Sync extends Fake implements SyncService {
  @override
  Future<void> queueEventUpsert(CalendarEvent event) async {}
}

void main() {
  test('completing an occurrence that is already deleted fails and adds '
      'nothing (#1529)', () async {
    SharedPreferences.setMockInitialValues({});
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = DriftEventRepository(database);
    final commands = EventCommandService(
      repository: repository,
      settingsRepository: SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      ),
      notificationService: _Notifications(),
      syncService: _Sync(),
    );
    final series = CalendarEvent(
      id: 'series',
      title: 'Daily',
      startAt: DateTime(2026, 9, 1, 9),
      endAt: DateTime(2026, 9, 1, 10),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      recurrence: const RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        count: 3,
      ),
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await repository.save(series);
    final day = DateTime(2026, 9, 2);
    final onOldScreen = (await repository.eventsInRange(
      day,
      DateTime(2026, 9, 3),
    )).single;
    await commands.save(
      series.copyWith(
        recurrence: series.recurrence.copyWith(excludedDates: [day]),
      ),
    );

    await expectLater(
      commands.setCompleted(onOldScreen, true),
      throwsA(isA<StateError>()),
    );

    final stored = (await repository.allEventsForSync()).single;
    expect(stored.id, 'series');
    expect(stored.recurrence.excludedDates, [day]);
    expect(await repository.eventsInRange(day, DateTime(2026, 9, 3)), isEmpty);
  });
}
