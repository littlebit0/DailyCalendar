import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/notifications/event_schedule_reconciliation.dart';
import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/notification_app_harness.dart';

const _plugin = MethodChannel('dexterous.com/flutter/local_notifications');
const _native = MethodChannel('daily/native_notifications');
// Far ahead: the plugin refuses a time before the real clock.
final _start = DateTime(2100, 5, 4, 15);
const _daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);

typedef _Request = ({String payload, DateTime at, String body});

/// The app's reminder scheduling with a clock and an OS that delivers.
class _Phone {
  _Phone._(this.settings);

  static Future<_Phone> create({int? limit}) async {
    SharedPreferences.setMockInitialValues({
      'language': 'korean',
      'morningBriefingEnabled': false,
    });
    late _Phone phone;
    phone = _Phone._(
      SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
        now: () => phone.now,
      ),
    );
    phone.service = LocalNotificationService(
      settingsRepository: phone.settings,
      eventRepository: phone.repository,
      pendingRequestLimit: limit,
      now: () => phone.now,
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_native, (call) async {
      if (call.method == 'initialize') return true;
      final args = call.arguments as Map;
      final id = args['id'] as int;
      switch (call.method) {
        case 'schedule':
          phone.pending[id] = (
            payload: args['payload'] as String,
            at: DateTime.fromMillisecondsSinceEpoch(
              args['scheduledAtMillis'] as int,
            ),
            body: args['body'] as String,
          );
        case 'show':
          phone.delivered.add(args['payload'] as String);
        default:
          phone.pending.remove(id);
      }
      return null;
    });
    // Only the pending list is asked of the plugin here.
    messenger.setMockMethodCallHandler(
      _plugin,
      (call) async => [
        for (final id in phone.pending.keys)
          {'id': id, 'title': '', 'body': '', 'payload': ''},
      ],
    );
    return phone;
  }

  final SettingsRepository settings;
  final repository = MemoryEventRepository();
  late final LocalNotificationService service;
  DateTime now = DateTime(2100, 5, 4, 9);
  final pending = <int, _Request>{};
  final delivered = <String>[];

  void put(CalendarEvent event) => repository.events[event.id] = event;

  /// Moves the clock; the OS delivers what is due unless [deliver] is false.
  void at(int hour, int minute, {bool deliver = true}) {
    now = DateTime(2100, 5, 4, hour, minute);
    if (!deliver) return;
    pending.removeWhere((_, request) {
      if (request.at.isAfter(now)) return false;
      delivered.add(request.payload);
      return true;
    });
  }

  Future<void> reconcile() => reconcileEventSchedules(
    repository: repository,
    notificationService: service,
    alarmService: const UnsupportedAlarmService(),
    currentOwner: () => null,
    onEventFailure: (event) async => fail('${event.id} was not scheduled'),
  );

  List<String> get atStart => [
    for (final request in pending.values)
      if (request.at == _start) request.payload,
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    for (final channel in [_plugin, _native]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    }
  });

  for (final repeating in [false, true]) {
    final kind = repeating ? 'a repeating occurrence' : 'a single event';
    CalendarEvent event(List<int> reminders) => harnessEvent(
      'a',
      start: _start,
      reminders: reminders,
    ).copyWith(recurrence: repeating ? _daily : const RecurrenceRule());

    test(
      '$kind missed by a closed app is announced once at its start',
      () async {
        final phone = await _Phone.create();
        phone.put(event([60, 30, 10]));
        phone.at(14, 55);
        await phone.reconcile();
        expect(phone.atStart, hasLength(1));
        await phone.reconcile();
        expect(phone.atStart, hasLength(1));
      },
    );

    test(
      '$kind with a reminder at its start gets no other one there',
      () async {
        final phone = await _Phone.create();
        phone.put(event([60, 0]));
        phone.at(14, 55);
        await phone.reconcile();
        expect(phone.atStart, ['a:reminder:0']);
      },
    );

    test('$kind already reminded gets no new reminder at its start', () async {
      final phone = await _Phone.create();
      phone.put(event([60]));
      await phone.reconcile();
      phone.at(14, 5);
      expect(phone.delivered, ['a:reminder:60']);
      // Every start, sync or resume until the event begins.
      for (final minute in [5, 30, 55]) {
        phone.at(14, minute);
        await phone.reconcile();
        expect(phone.atStart, isEmpty);
      }
      expect(phone.delivered, ['a:reminder:60']);
    });

    test('$kind cancelled before its reminder is announced again', () async {
      final phone = await _Phone.create();
      final first = event([60]);
      await phone.service.scheduleEventReminder(first);
      phone.at(13, 30);
      await phone.service.cancelEventReminder('a');
      phone.at(14, 30);
      expect(phone.delivered, isEmpty);
      await phone.service.scheduleEventReminder(first);
      expect(phone.atStart, hasLength(1));
    });

    test('$kind shown right after an edit is not announced again', () async {
      final phone = await _Phone.create();
      phone.put(event([60, 30]));
      phone.at(14, 45);
      await phone.service.scheduleEventReminder(
        phone.repository.events['a']!,
        allowImmediate: true,
      );
      expect(phone.delivered, hasLength(1));
      await phone.reconcile();
      expect(phone.atStart, isEmpty);
    });

    test('$kind moved earlier is announced again', () async {
      final phone = await _Phone.create();
      phone.put(
        event([60]).copyWith(
          startAt: _start.add(const Duration(hours: 5)),
          endAt: _start.add(const Duration(hours: 6)),
        ),
      );
      await phone.reconcile();
      phone.at(14, 30);
      phone.put(event([60]));
      await phone.reconcile();
      expect(phone.atStart, ['a:reminder:60']);
    });
  }

  test('an occurrence excluded and put back is announced again', () async {
    final phone = await _Phone.create();
    final series = harnessEvent(
      'a',
      start: _start,
      reminders: [60],
    ).copyWith(recurrence: _daily.copyWith(until: _start));
    await phone.service.scheduleEventReminder(series);
    phone.at(13, 30);
    await phone.service.scheduleEventReminder(
      series.copyWith(
        recurrence: series.recurrence.copyWith(excludedDates: [_start]),
      ),
    );
    expect(phone.pending, isEmpty);
    phone.at(14, 30);
    await phone.service.scheduleEventReminder(series);
    expect(phone.atStart, hasLength(1));
  });

  test(
    'a reminder the system still holds after its time did not fire',
    () async {
      // macOS keeps exact timers and lists nothing; Android may be late.
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      FlutterLocalNotificationsPlatform.instance =
          AndroidFlutterLocalNotificationsPlugin();
      final phone = await _Phone.create();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_plugin, (call) async {
            switch (call.method) {
              case 'zonedSchedule':
                final args = call.arguments as Map;
                phone.pending[args['id'] as int] = (
                  payload: args['payload'] as String,
                  at: DateTime.parse('${args['scheduledDateTime']}'),
                  body: args['body'] as String,
                );
                return null;
              case 'cancel':
                phone.pending.remove((call.arguments as Map)['id']);
                return null;
              case 'pendingNotificationRequests':
                return [
                  for (final id in phone.pending.keys)
                    {'id': id, 'title': '', 'body': '', 'payload': ''},
                ];
            }
            return true;
          });
      phone.put(harnessEvent('a', start: _start, reminders: [60]));
      await phone.reconcile();
      expect(phone.pending, hasLength(1));
      phone.at(14, 3, deliver: false);
      await phone.reconcile();
      expect(phone.pending.values.single.body, '일정이 시작돼요.');
    },
  );

  test(
    'a reminder that gave way to the limit is announced at the start',
    () async {
      final phone = await _Phone.create(limit: 1);
      phone.put(harnessEvent('a', start: _start, reminders: [60]));
      await phone.reconcile();
      // A nearer reminder takes the only place until both reminders passed.
      final near = harnessEvent(
        'near',
        start: DateTime(2100, 5, 4, 13),
        reminders: [0],
      );
      phone.put(near);
      await phone.service.scheduleEventReminder(near);
      expect(phone.pending.values.map((request) => request.payload), [
        'near:reminder:0',
      ]);
      phone.at(14, 30);
      await phone.reconcile();
      expect(phone.atStart, ['a:reminder:60']);
    },
  );

  test('a passed record is dropped once its event has started', () async {
    final phone = await _Phone.create();
    phone.put(harnessEvent('a', start: _start, reminders: [60]));
    await phone.reconcile();
    final at = _start.subtract(const Duration(minutes: 60));
    phone.at(14, 30);
    expect(phone.settings.notificationFired('a', at), isTrue);
    expect(phone.settings.pendingNotificationTargets(phone.now), isEmpty);
    phone.at(15, 30);
    phone.put(
      harnessEvent('b', start: DateTime(2100, 5, 4, 20), reminders: [60]),
    );
    await phone.reconcile();
    expect(phone.settings.notificationFired('a', at), isFalse);
  });
}
