import 'dart:math';

import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/notifications/event_schedule_reconciliation.dart';
import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/notifications/recoverable_notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _limit = 64;
const _channel = MethodChannel('daily/native_notifications');
const _daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);

class _Repository implements EventRepository {
  final events = <String, CalendarEvent>{};

  @override
  Future<List<CalendarEvent>> allEventsForSync() async => [...events.values];

  @override
  Future<List<CalendarEvent>> eventsInRange(DateTime a, DateTime b) async => [];

  @override
  Future<CalendarEvent?> findById(String id) async => events[id];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef _Pending = ({String payload, DateTime at});

/// The real services over an in-memory OS queue. The queue never drops a
/// request, so [peak] shows every overflow, however short.
class _App {
  _App._(this.settings, int? limit) {
    local = LocalNotificationService(
      settingsRepository: settings,
      eventRepository: repository,
      pendingRequestLimit: limit,
    );
    service = RecoverableNotificationService(local, settings);
  }

  static Future<_App> create({int? limit = _limit}) async {
    SharedPreferences.setMockInitialValues({});
    final app = _App._(
      SettingsRepository(preferences: await SharedPreferences.getInstance()),
      limit,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, app._handle);
    return app;
  }

  final SettingsRepository settings;
  final repository = _Repository();
  late final LocalNotificationService local;
  late final RecoverableNotificationService service;
  final pending = <int, _Pending>{};
  var peak = 0;

  Future<Object?> _handle(MethodCall call) async {
    if (call.method == 'initialize') return true;
    final args = call.arguments as Map;
    final id = args['id'] as int;
    if (call.method == 'schedule') {
      pending[id] = (
        payload: args['payload'] as String,
        at: DateTime.fromMillisecondsSinceEpoch(
          args['scheduledAtMillis'] as int,
        ),
      );
      peak = max(peak, pending.length);
    }
    if (call.method == 'cancel' || call.method == 'cancelPending') {
      pending.remove(id);
    }
    return null;
  }

  void put(CalendarEvent event) => repository.events[event.id] = event;

  /// Same steps as saving one event in the app.
  Future<void> save(CalendarEvent event) async {
    put(event);
    await service.cancelEventReminder(event.id);
    await service.scheduleEventReminder(event);
    await briefing();
  }

  Future<void> remove(String id) async {
    repository.events.remove(id);
    await service.cancelEventReminder(id);
    await briefing();
  }

  Future<void> briefing() =>
      service.scheduleMorningBriefing(hour: 8, minute: 0);

  Future<void> reconcile() => reconcileEventSchedules(
    repository: repository,
    notificationService: service,
    alarmService: const UnsupportedAlarmService(),
    currentOwner: () => null,
    onEventFailure: (event) async => fail('${event.id} was not scheduled'),
  );

  Future<void> start() async {
    await briefing();
    await reconcile();
  }

  int count(bool Function(String payload) test) =>
      pending.values.where((request) => test(request.payload)).length;

  /// Payload and time, without the ids, which depend on scheduling order.
  List<String> get requests =>
      [for (final request in pending.values) '${request.payload} ${request.at}']
        ..sort();

  List<DateTime> get times =>
      [for (final request in pending.values) request.at]..sort();
}

DateTime _day(int offset, [int hour = 10, int minute = 0]) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + offset, hour, minute);
}

CalendarEvent _event(
  String id,
  DateTime start, {
  List<int> reminders = const [],
  bool dday = false,
  RecurrenceRule recurrence = const RecurrenceRule(),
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
  reminderMinutesBeforeList: reminders,
  showDday: dday,
  recurrence: recurrence,
);

CalendarEvent _random(Random random, int id) {
  final kind = random.nextInt(4);
  return _event(
    'event-$id',
    _day(1 + random.nextInt(90), random.nextInt(24), random.nextInt(60)),
    reminders: [
      for (final minutes in [0, 10, 60, 1440])
        if (random.nextBool()) minutes,
    ],
    dday: kind == 0 || random.nextInt(5) == 0,
    recurrence: switch (kind) {
      1 => _daily,
      2 => const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      _ => const RecurrenceRule(),
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  for (final ddays in [12, 13, 17]) {
    test('$ddays far D-day events leave room for nearer reminders', () async {
      final app = await _App.create();
      for (var i = 0; i < ddays; i++) {
        app.put(_event('dday-$i', _day(60), dday: true));
      }
      app
        ..put(_event('tomorrow', _day(1), reminders: [10]))
        ..put(_event('daily', _day(1), reminders: [10], recurrence: _daily));
      await app.start();

      expect(app.count((p) => p == 'tomorrow:reminder:10'), 1);
      expect(app.count((p) => p == 'daily:reminder:10'), 8);
      expect(app.count((p) => p == 'morning_briefing'), 14);
      // 64 - 14 - 1 - 8 = 41 of the D-day reminders fit.
      expect(app.count((p) => p.contains(':dday:')), 41);
      expect(app.peak, _limit);
    });
  }

  test('deferred D-day reminders are filled by the next reconcile', () async {
    final app = await _App.create();
    for (var i = 0; i < 17; i++) {
      await app.save(_event('dday-$i', _day(60), dday: true));
    }
    expect(app.count((p) => p.contains(':dday:')), 50);
    for (var i = 0; i < 8; i++) {
      await app.remove('dday-$i');
    }
    await app.reconcile();
    expect(app.count((p) => p.contains(':dday:')), 9 * 4);
    expect(app.peak, _limit);
  });

  test(
    'a due repeating reminder shows even when its slots are deferred',
    () async {
      final app = await _App.create();
      for (var i = 0; i < 70; i++) {
        app.put(_event('single-$i', _day(1, 1, i % 60), reminders: [0]));
      }
      var shown = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) {
            if (call.method == 'show') {
              shown++;
              return Future.value();
            }
            return app._handle(call);
          });
      final due = _event(
        'yearly',
        DateTime.now().subtract(const Duration(minutes: 1)),
        reminders: [0],
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.yearly),
      );
      app.put(due);
      await app.service.scheduleEventReminder(due, allowImmediate: true);
      expect(shown, 1);
      expect(app.count((p) => p.startsWith('yearly')), 0);
    },
  );

  for (var seed = 0; seed < 12; seed++) {
    test('random mix $seed keeps the soonest 64 on every path', () async {
      final random = Random(seed);
      final app = await _App.create();
      final unlimited = <DateTime>[];
      for (var i = 0; i < 25; i++) {
        app.put(_random(random, i));
      }
      await app.start();

      // Edits, deletes and a second batch overlap a running reconciliation.
      final running = <Future<void>>[app.reconcile()];
      for (var i = 0; i < 12; i++) {
        final id = random.nextInt(35);
        running.add(
          random.nextInt(4) == 0
              ? app.remove('event-$id')
              : app.save(_random(random, id)),
        );
        await Future<void>.delayed(Duration.zero);
      }
      // A restore writes every event first and then schedules them.
      for (var i = 40; i < 50; i++) {
        app.put(_random(random, i));
      }
      running.add(app.reconcile());
      await Future.wait(running);
      expect(app.peak, lessThanOrEqualTo(_limit));

      await app.start();
      final limited = app.times;
      final limitedRequests = app.requests;
      expect(app.peak, lessThanOrEqualTo(_limit));

      // Without a limit every request is scheduled; the limited run must hold
      // exactly the soonest of them.
      final all = await _App.create(limit: null);
      app.repository.events.values.forEach(all.put);
      await all.start();
      unlimited.addAll(all.times);
      expect(limited, unlimited.take(_limit).toList());
      expect(all.requests.toSet().containsAll(limitedRequests), isTrue);
    });
  }

  test('keeping the app after a withdrawal cancelled every reminder sets the '
      'same requests again within the limit (#1514, #1314)', () async {
    final app = await _App.create();
    for (var day = 1; day <= 70; day++) {
      app.put(_event('single-$day', _day(day), reminders: [10]));
    }
    app.put(_event('daily', _day(1), reminders: [10], recurrence: _daily));
    app.put(_event('dday', _day(20), dday: true));
    await app.start();
    final before = app.requests;
    expect(before, hasLength(_limit));

    expect(
      await app.service.prepareForReset([...app.repository.events.values]),
      isTrue,
    );
    expect(app.pending, isEmpty);

    // The app's schedule rebuild after the user chose to keep using it.
    await app.start();
    expect(app.requests, before);
    expect(app.peak, _limit);
  });

  test('semester reminders take their place in a full queue', () async {
    final app = await _App.create();
    for (var day = 1; day <= 70; day++) {
      app.put(_event('single-$day', _day(day), reminders: [10]));
    }
    await app.start();
    expect(app.pending, hasLength(_limit));
    final last = app.times.last;

    await app.service.scheduleSemesterReminders([_day(100), _day(200)]);
    expect(app.count((payload) => payload == 'semester_pass'), 2);
    expect(app.pending, hasLength(_limit));
    expect(app.peak, _limit);
    expect(app.times, isNot(contains(last)));
    await app.start();
    expect(app.count((payload) => payload == 'semester_pass'), 2);
    expect(app.peak, _limit);
  });

  test('semester reminders keep their place within the limit', () async {
    final app = await _App.create();
    for (var day = 1; day <= 70; day++) {
      app.put(_event('single-$day', _day(day), reminders: [10]));
    }
    bool semester(String payload) => payload == 'semester_pass';
    await app.service.scheduleSemesterReminders([_day(100), _day(200)]);
    await app.start();
    expect(app.count(semester), 2);
    expect(app.pending, hasLength(_limit));
    expect(app.peak, _limit);
    await app.service.scheduleSemesterReminders([_day(200)]);
    expect(app.count(semester), 1);
    await app.start();
    expect(app.pending, hasLength(_limit));
    await app.service.scheduleSemesterReminders([]);
    expect(app.count(semester), 0);
    // Their room goes back to the event reminders.
    await app.start();
    expect(app.pending, hasLength(_limit));
    expect(app.peak, _limit);
  });
}
