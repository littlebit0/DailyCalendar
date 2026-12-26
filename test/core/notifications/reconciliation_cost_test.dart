import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/notifications/event_schedule_reconciliation.dart';
import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/notification_app_harness.dart';

const _plugin = MethodChannel('dexterous.com/flutter/local_notifications');
const _native = MethodChannel('daily/native_notifications');

/// The iOS notification queue behind the real plugin and the app's channel.
class _Ios {
  _Ios(this.settings, this.repository);

  static Future<_Ios> create() async {
    SharedPreferences.setMockInitialValues({'morningBriefingEnabled': false});
    final ios = _Ios(
      SettingsRepository(preferences: await SharedPreferences.getInstance()),
      MemoryEventRepository(),
    );
    ios._attach();
    return ios;
  }

  void _attach() {
    final ios = this;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_native, (call) async {
      ios.cancels++;
      ios.pending.remove((call.arguments as Map)['id']);
      return null;
    });
    messenger.setMockMethodCallHandler(_plugin, (call) async {
      switch (call.method) {
        case 'zonedSchedule':
          final args = call.arguments as Map;
          ios.pending[args['id'] as int] =
              '${args['payload']} ${args['scheduledDateTime']} '
              '${args['title']} ${args['body']}';
        case 'pendingNotificationRequests':
          if (ios.failPendingList) throw PlatformException(code: 'list');
          return [
            for (final id in ios.pending.keys)
              {'id': id, 'title': '', 'body': '', 'payload': ''},
          ];
      }
      return true;
    });
  }

  final SettingsRepository settings;
  final MemoryEventRepository repository;
  late final service = LocalNotificationService(
    settingsRepository: settings,
    eventRepository: repository,
  );
  final pending = <int, String>{};
  var cancels = 0;
  var failPendingList = false;

  Future<void> reconcile() => reconcileEventSchedules(
    repository: repository,
    notificationService: service,
    alarmService: const UnsupportedAlarmService(),
    currentOwner: () => null,
    onEventFailure: (event) async => fail('${event.id} was not scheduled'),
  );

  /// Table decodes and OS cancels of saving [id] again, as the app does.
  Future<(int, int)> save(String id) async {
    SettingsRepository.debugNotificationTableDecodes = 0;
    cancels = 0;
    await service.cancelEventReminder(id);
    await service.scheduleEventReminder(repository.events[id]!);
    return (SettingsRepository.debugNotificationTableDecodes, cancels);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    FlutterLocalNotificationsPlatform.instance =
        IOSFlutterLocalNotificationsPlugin();
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    for (final channel in [_plugin, _native]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    }
  });

  Future<_Ios> filled(int events) async {
    final ios = await _Ios.create();
    final day = DateTime.now().add(const Duration(days: 1));
    for (var i = 0; i < events; i++) {
      ios.repository.events['event-$i'] = harnessEvent(
        'event-$i',
        start: DateTime(day.year, day.month, day.day, 9, i),
      );
    }
    return ios;
  }

  test('a full reconciliation decodes the id tables a fixed number of times, '
      'whatever the number of events', () async {
    final decodes = <int>[];
    for (final events in [200, 1000]) {
      final ios = await filled(events);
      for (final run in ['first', 'second']) {
        SettingsRepository.debugNotificationTableDecodes = 0;
        final watch = Stopwatch()..start();
        await ios.reconcile();
        decodes.add(SettingsRepository.debugNotificationTableDecodes);
        debugPrint(
          '$events events, $run run: ${decodes.last} decodes, '
          '${watch.elapsedMilliseconds} ms',
        );
        expect(ios.pending, hasLength(64));
      }
    }
    expect(decodes, everyElement(lessThanOrEqualTo(5)));
  });

  test('saving one event neither decodes nor cancels per deferred reminder, '
      'and never cancels the same one twice', () async {
    for (final events in [200, 400]) {
      final app = await filled(events);
      // Saved one by one, the farthest first, so nearer ones push earlier
      // reminders out and leave their ids behind.
      final all = app.repository.events.values.toList().reversed.toList();
      app.repository.events.clear();
      for (final event in all) {
        app.repository.events[event.id] = event;
        await app.service.scheduleEventReminder(event);
      }
      final (decodes, cancels) = await app.save('event-0');
      final before = Map.of(app.pending);
      final (again, cancelsAgain) = await app.save('event-0');
      expect(decodes, lessThanOrEqualTo(5));
      expect(again, lessThanOrEqualTo(5));
      // Its own reminder and nothing else.
      expect(cancels, lessThanOrEqualTo(3));
      expect(cancelsAgain, lessThanOrEqualTo(3));
      expect(app.pending, before);
    }
  });

  test('an unreadable pending list schedules the same requests', () async {
    final results = <Set<String>>[];
    for (final failing in [false, true]) {
      final ios = await filled(150);
      ios.failPendingList = failing;
      await ios.reconcile();
      ios.repository.events['new'] = harnessEvent(
        'new',
        start: ios.repository.events['event-3']!.startAt,
      );
      await ios.save('new');
      expect(ios.pending, hasLength(lessThanOrEqualTo(64)));
      results.add(ios.pending.values.toSet());
    }
    expect(results[0], results[1]);
    expect(results[0], contains(startsWith('new:reminder:10')));
  });

  test('a cached table still fails when its stored text is damaged', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settings = SettingsRepository(preferences: preferences);
    final id = await settings.notificationId('a:reminder:0');
    expect(settings.existingNotificationId('a:reminder:0'), id);
    await preferences.setString('notificationIds.v2', '{"a":-1,"b":-1}');
    expect(() => settings.existingNotificationId('a'), throwsStateError);
    await preferences.remove('notificationIds.v2');
    expect(settings.existingNotificationId('a:reminder:0'), isNull);
  });

  test('ids of one event never include a similarly named event', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    for (final key in [
      'a:reminder:10',
      'a:reminder:10:s1',
      'a:dday:-1',
      'ab:reminder:10',
      'briefing:0',
    ]) {
      await settings.notificationId(key);
    }
    expect(settings.notificationIdsWithPrefix('a:reminder:').keys, {
      'a:reminder:10',
      'a:reminder:10:s1',
    });
    expect(settings.notificationIdsWithPrefix('a:reminder:10:').keys, {
      'a:reminder:10:s1',
    });
    expect(settings.notificationIdsWithPrefix('').keys, hasLength(5));
    expect(settings.notificationIdsWithPrefix('briefing:').keys, {
      'briefing:0',
    });
  });
}
