@TestOn('linux || mac-os')
library;

import 'dart:convert';
import 'dart:io';

import 'package:daily/core/notifications/event_schedule_reconciliation.dart';
import 'package:daily/core/notifications/linux_notification_scheduler.dart';
import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/notification_app_harness.dart';

const _plugin = MethodChannel('dexterous.com/flutter/local_notifications');

/// #1481: with the shipped helper, whose runs a wrapper counts.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final now = DateTime(2100, 1, 4, 9);

  late Directory folder;
  late File helper;
  late SettingsRepository settings;

  File file(String name) => File('${folder.path}/$name');
  List<String> runs() =>
      file('runs').existsSync() ? file('runs').readAsLinesSync() : [];
  Map<int, Object?> stored() => {
    for (final entry in Directory(
      '${folder.path}/dailycalendar/reminders',
    ).listSync().whereType<File>())
      if (entry.path.endsWith('.json'))
        int.parse(entry.uri.pathSegments.last.split('.').first): jsonDecode(
          entry.readAsStringSync(),
        ),
  };

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    // Closing the notifications already on screen is the plugin's part.
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    messenger.setMockMethodCallHandler(_plugin, (_) async => null);
    folder = await Directory.systemTemp.createTemp('daily-linux-batch');
    helper = file('helper');
    // Runs the real helper. Only systemd and the refusal of root are left out.
    await helper.writeAsString('''
#!/usr/bin/env python3
import os, runpy, sys
folder = ${jsonEncode(folder.path)}
with open(folder + "/runs", "a") as runs:
    runs.write(" ".join(sys.argv[1:]) + "\\n")
if sys.argv[1] == "initialize":
    sys.exit()
if sys.argv[1] == "batch" and os.path.exists(folder + "/dies"):
    sys.stdin.readline()
    sys.exit(1)
os.environ["XDG_DATA_HOME"] = folder
os.geteuid = lambda: 1000
runpy.run_path(${jsonEncode('${Directory.current.path}/packaging/linux/reminders.py')}, run_name="__main__")
''');
    await Process.run('chmod', ['+x', helper.path]);
    SharedPreferences.setMockInitialValues({'morningBriefingEnabled': false});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(_plugin, null);
    folder.deleteSync(recursive: true);
  });

  Future<List<String>> rebuild(MemoryEventRepository repository) async {
    final failed = <String>[];
    await reconcileEventSchedules(
      repository: repository,
      notificationService: LocalNotificationService(
        settingsRepository: settings,
        eventRepository: repository,
        linuxScheduler: LinuxNotificationScheduler(helper: helper.path),
        now: () => now,
      ),
      alarmService: RecordingAlarms([]),
      currentOwner: () => null,
      onEventFailure: (event) async => failed.add(event.id),
    );
    return failed;
  }

  MemoryEventRepository events(int count) {
    final repository = MemoryEventRepository();
    for (var i = 0; i < count; i++) {
      // Every third event is over.
      final day = i % 3 == 0 ? -1 : 1;
      repository.events['private-$i'] = harnessEvent(
        'private-$i',
        start: DateTime(2100, 1, 4 + day, 15),
      );
    }
    return repository;
  }

  test('a rebuild runs the helper as often for 30 events as for 3, and never '
      'with an event on its command line', () async {
    for (final count in [3, 30]) {
      if (file('runs').existsSync()) file('runs').deleteSync();
      expect(await rebuild(events(count)), isEmpty);
      expect(runs(), unorderedEquals(['initialize', 'batch']));
    }
    expect(stored(), hasLength(20));
    final before = stored();
    await rebuild(events(30));
    expect(stored(), before);
    // Reminders of events that are over get no id to cancel at every start.
    expect(settings.notificationIdsWithPrefix('private-0:reminder:'), isEmpty);
  });

  test('a helper that dies leaves each reminder to a run of its own', () async {
    file('dies').createSync();
    expect(await rebuild(events(3)), isEmpty);
    expect(stored(), hasLength(2));
    expect(runs().where((run) => run == 'batch'), hasLength(1));
    expect(runs(), contains('schedule'));
    expect(runs().join(), isNot(contains('private')));
  });

  test('a refused reminder fails its own event only', () async {
    final id = await settings.notificationId('private-1:reminder:10');
    // A directory in its place cannot be replaced by the record.
    Directory(
      '${folder.path}/dailycalendar/reminders/$id.json/kept',
    ).createSync(recursive: true);
    expect(await rebuild(events(6)), ['private-1']);
    expect(stored(), hasLength(3));
  });
}
