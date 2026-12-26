import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// #1266: each scheduled reminder records the occurrence it belongs to, so a
/// widget can cancel a completed occurrence's reminders without the app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  restoreTests();

  late SettingsRepository settings;
  late DriftEventRepository repository;
  late Map<int, int> pendingAt;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    repository = DriftEventRepository(database);
    pendingAt = {};
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const channel = MethodChannel('daily/native_notifications');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'initialize') return true;
          final args = call.arguments as Map;
          if (call.method == 'schedule') {
            pendingAt[args['id'] as int] = args['scheduledAtMillis'] as int;
          }
          if (call.method == 'cancel' || call.method == 'cancelPending') {
            pendingAt.remove(args['id']);
          }
          return null;
        });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
  });

  CalendarEvent event(String id, DateTime start, {RecurrenceRule? rule}) =>
      CalendarEvent(
        id: id,
        title: id,
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: start,
        updatedAt: start,
        reminderMinutesBeforeList: const [0, 10],
        recurrence: rule ?? const RecurrenceRule(),
      );

  test('single event lists every pending reminder with its time', () async {
    final start = DateTime.now().add(const Duration(days: 2));
    final single = event('single', start);
    await repository.save(single);
    final service = LocalNotificationService(
      settingsRepository: settings,
      eventRepository: repository,
    );
    await service.scheduleEventReminder(single);

    final targets = settings.pendingNotificationTargets(DateTime.now());
    expect(targets.keys, ['single']);
    expect(
      {for (final pair in targets['single']!) pair[0]: pair[1]},
      {
        settings.existingNotificationId('single:reminder:0'):
            start.millisecondsSinceEpoch,
        settings.existingNotificationId('single:reminder:10'): start
            .subtract(const Duration(minutes: 10))
            .millisecondsSinceEpoch,
      },
    );
    // Every listed time is the one the OS request was scheduled for.
    for (final pair in targets['single']!) {
      expect(pendingAt[pair[0]], pair[1]);
    }
  });

  test('repeating event lists reminders per occurrence', () async {
    final start = DateTime.now().add(const Duration(days: 1));
    final series = event(
      'series',
      start,
      rule: const RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        count: 3,
      ),
    );
    await repository.save(series);
    final service = LocalNotificationService(
      settingsRepository: settings,
      eventRepository: repository,
    );
    await service.scheduleEventReminder(series);

    final targets = settings.pendingNotificationTargets(DateTime.now());
    expect(targets.keys, hasLength(3));
    for (var day = 0; day < 3; day++) {
      final occurrenceStart = DateTime(
        start.year,
        start.month,
        start.day + day,
        start.hour,
        start.minute,
        start.second,
        start.millisecond,
        start.microsecond,
      );
      final key = 'series@${occurrenceStart.toIso8601String()}';
      final pairs = targets[key]!;
      expect(pairs.map((pair) => pair[1]).toSet(), {
        occurrenceStart.millisecondsSinceEpoch,
        occurrenceStart
            .subtract(const Duration(minutes: 10))
            .millisecondsSinceEpoch,
      });
      for (final pair in pairs) {
        expect(pendingAt[pair[0]], pair[1]);
      }
    }
  });

  test('passed records are dropped, unchanged ones are not rewritten, '
      'reset clears them', () async {
    final preferences = await SharedPreferences.getInstance();
    final now = DateTime.now();
    await settings.recordNotificationTarget(
      -1,
      'old',
      now.subtract(const Duration(minutes: 1)),
    );
    final later = now.add(const Duration(hours: 1));
    await settings.recordNotificationTarget(-2, 'new', later);
    expect(settings.pendingNotificationTargets(now), {
      'new': [
        [-2, later.millisecondsSinceEpoch],
      ],
    });
    expect(
      preferences.getString('notificationTargets.v1'),
      isNot(contains('"-1"')),
    );

    final stored = preferences.getString('notificationTargets.v1');
    await settings.recordNotificationTarget(-2, 'new', later);
    expect(preferences.getString('notificationTargets.v1'), stored);

    await settings.resetAll();
    expect(preferences.containsKey('notificationTargets.v1'), isFalse);
  });
}

class _RecordingNotifications implements NotificationService {
  final scheduled = <String>[];

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async => scheduled.add(event.id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingAlarms extends UnsupportedAlarmService {
  final scheduled = <String>[];

  @override
  Future<void> scheduleEventAlarm(CalendarEvent event) async =>
      scheduled.add(event.id);
}

void restoreTests() {
  test('reminders come back for widget completions that left the event '
      'incomplete, and only for applied actions', () async {
    final start = DateTime.now().add(const Duration(days: 1));
    CalendarEvent row(
      String id, {
      bool completed = false,
      bool alarm = false,
    }) => CalendarEvent(
      id: id,
      title: id,
      startAt: start,
      endAt: start.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: start,
      updatedAt: start,
      completed: completed,
      alarmEnabled: alarm,
    );
    final events = {
      'done': row('done', completed: true),
      'series': row('series'),
      'queued': row('queued'),
      'undone': row('undone'),
      'alarm': row('alarm', alarm: true),
    };
    final notifications = _RecordingNotifications();
    final alarms = _RecordingAlarms();
    await restoreRemindersAfterWidgetCompletions(
      actions: const [
        CalendarWidgetTodoAction(token: 'a', eventId: 'done', completed: true),
        CalendarWidgetTodoAction(
          token: 'b',
          eventId: 'series',
          completed: true,
          occurrenceId: 'series@x',
        ),
        // Not acknowledged: its completion is still pending.
        CalendarWidgetTodoAction(
          token: 'c',
          eventId: 'queued',
          completed: true,
        ),
        CalendarWidgetTodoAction(token: 'd', eventId: 'gone', completed: true),
        CalendarWidgetTodoAction(
          token: 'e',
          eventId: 'undone',
          completed: false,
        ),
        CalendarWidgetTodoAction(token: 'f', eventId: 'alarm', completed: true),
      ],
      acknowledged: const ['a', 'b', 'd', 'e', 'f'],
      findEvent: (id) async => events[id],
      notificationService: notifications,
      alarmService: alarms,
    );
    expect(notifications.scheduled, ['series', 'alarm']);
    expect(alarms.scheduled, ['alarm']);
  });
}
