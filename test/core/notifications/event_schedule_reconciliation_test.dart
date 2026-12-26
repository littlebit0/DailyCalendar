import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/notifications/event_schedule_reconciliation.dart';
import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/notifications/recoverable_notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/notification_app_harness.dart';

const _channel = MethodChannel('daily/native_notifications');

/// Alarms kept per event id, like the native store.
class _Alarms extends UnsupportedAlarmService {
  final scheduled = <String, DateTime>{};

  @override
  Future<void> scheduleEventAlarm(CalendarEvent event) async =>
      scheduled[event.id] = event.startAt;

  @override
  Future<void> cancelEventAlarm(String eventId) async =>
      scheduled.remove(eventId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsRepository settings;
  late MemoryEventRepository repository;
  late RecoverableNotificationService service;
  late _Alarms alarms;
  late Map<int, Map<Object?, Object?>> pending;
  late List<String> failed;
  Future<void> Function(String payload)? onSchedule;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    repository = MemoryEventRepository();
    service = RecoverableNotificationService(
      LocalNotificationService(
        settingsRepository: settings,
        eventRepository: repository,
      ),
      settings,
    );
    alarms = _Alarms();
    pending = {};
    failed = [];
    onSchedule = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          if (call.method == 'initialize') return true;
          final args = call.arguments as Map;
          if (call.method == 'schedule') {
            await onSchedule?.call(args['payload'] as String);
            pending[args['id'] as int] = args;
          } else {
            pending.remove(args['id']);
          }
          return null;
        });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  Map<String, DateTime> scheduled() => {
    for (final request in pending.values)
      request['payload'] as String: DateTime.fromMillisecondsSinceEpoch(
        request['scheduledAtMillis'] as int,
      ),
  };

  Future<void> reconcile() => reconcileEventSchedules(
    repository: repository,
    notificationService: service,
    alarmService: alarms,
    currentOwner: () => null,
    onEventFailure: (event) async => failed.add(event.id),
  );

  void put(CalendarEvent event) => repository.events[event.id] = event;

  for (final trigger in ['a', 'c']) {
    final when = trigger == 'a' ? 'before its turn' : 'during its turn';
    test('an event deleted $when keeps no reminder or alarm', () async {
      for (final id in ['a', 'b', 'c']) {
        put(harnessEvent(id, alarm: true));
      }
      onSchedule = (payload) async {
        if (!payload.startsWith('$trigger:')) return;
        onSchedule = null;
        final c = repository.events['c']!;
        put(c.copyWith(deletedAt: DateTime.now(), updatedAt: DateTime.now()));
      };
      await reconcile();
      expect(scheduled().keys, {'a:reminder:10', 'b:reminder:10'});
      expect(alarms.scheduled.keys, {'a', 'b'});
    });

    test('an event cleared from the store $when keeps none either', () async {
      for (final id in ['a', 'b', 'c']) {
        put(harnessEvent(id, alarm: true));
      }
      onSchedule = (payload) async {
        if (!payload.startsWith('$trigger:')) return;
        repository.events.remove('c');
      };
      await reconcile();
      expect(scheduled().keys, {'a:reminder:10', 'b:reminder:10'});
      expect(alarms.scheduled.keys, {'a', 'b'});
    });

    test('an event moved $when is scheduled at the new time only', () async {
      for (final id in ['a', 'b', 'c']) {
        put(harnessEvent(id, alarm: true));
      }
      final c = repository.events['c']!;
      final start = c.startAt.add(const Duration(hours: 3));
      onSchedule = (payload) async {
        if (!payload.startsWith('$trigger:')) return;
        onSchedule = null;
        put(
          c.copyWith(
            startAt: start,
            endAt: start.add(const Duration(hours: 1)),
            updatedAt: DateTime.now(),
          ),
        );
      };
      await reconcile();
      expect(
        scheduled()['c:reminder:10'],
        start.subtract(const Duration(minutes: 10)),
      );
      expect(pending, hasLength(3));
      expect(alarms.scheduled['c'], start);
    });

    test('an event completed $when keeps no reminder or alarm', () async {
      for (final id in ['a', 'b', 'c']) {
        put(harnessEvent(id, alarm: true));
      }
      onSchedule = (payload) async {
        if (!payload.startsWith('$trigger:')) return;
        onSchedule = null;
        final c = repository.events['c']!;
        put(c.copyWith(completed: true, updatedAt: DateTime.now()));
      };
      await reconcile();
      expect(scheduled().keys, {'a:reminder:10', 'b:reminder:10'});
      expect(alarms.scheduled.keys, {'a', 'b'});
    });
  }

  test('one failing event is reported and the others are scheduled', () async {
    for (final id in ['a', 'b', 'c']) {
      put(harnessEvent(id));
    }
    onSchedule = (payload) async {
      if (payload.startsWith('b:')) throw PlatformException(code: 'full');
    };
    await reconcile();
    expect(scheduled().keys, {'a:reminder:10', 'c:reminder:10'});
    expect(failed, ['b']);
  });

  test('a schedule retry keeps the stages an earlier save left', () async {
    await settings.stageEventFollowUp('a', 'saved', [30]);
    await settings.completeEventFollowUpStages({'a': 'saved'}, 'notification');
    await settings.completeEventFollowUpStages({'a': 'saved'}, 'widgets');
    await settings.stageEventScheduleRetry('a', [10]);
    await settings.stageEventScheduleRetry('b', [10]);
    final entries = settings.pendingEventFollowUps();
    expect(
      entries['a']['stages'],
      unorderedEquals(['alarm', 'sync', 'briefing', 'notification']),
    );
    expect(entries['a']['reminders'], [30, 10]);
    expect(entries['b']['stages'], ['notification', 'alarm']);
    // The save's own run must not acknowledge the newer record.
    await settings.acknowledgeEventFollowUps({'a': 'saved'});
    expect(settings.pendingEventFollowUps().keys, {'a', 'b'});
  });

  test(
    'a schedule retry replaces the alarm only when a save still has to',
    () async {
      await settings.stageEventFollowUp('saved', 'token', [10]);
      await settings.stageEventFollowUp('done', 'token', [10]);
      await settings.completeEventFollowUpStages({'done': 'token'}, 'alarm');
      for (final id in ['saved', 'done', 'new']) {
        await settings.stageEventScheduleRetry(id, [10]);
        await settings.stageEventScheduleRetry(id, [10]);
      }
      final entries = settings.pendingEventFollowUps();
      expect(entries['saved']['reconcileAlarm'], isFalse);
      expect(entries['done']['reconcileAlarm'], isTrue);
      expect(entries['new']['reconcileAlarm'], isTrue);
      // A later save replaces the alarm again.
      await settings.stageEventFollowUp('new', 'token', [10]);
      expect(settings.pendingEventFollowUps()['new']['reconcileAlarm'], isNull);
    },
  );
}
