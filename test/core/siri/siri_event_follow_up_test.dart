import 'dart:io';

import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/migration/todo_database_migration_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/siri/siri_event_follow_up.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/notification_app_harness.dart';

const _siri = MethodChannel('daily/siri_event_changes');

/// iOS starts Daily without drawing a frame for a shortcut (#1477), so these
/// run the follow-up with no widget at all.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final queue = <String>[];
  final calls = <String>[];
  late MemoryEventRepository repository;
  late _Migration migration;

  setUpAll(initializeDateFormatting);
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    queue.clear();
    calls.clear();
    repository = MemoryEventRepository();
    migration = _Migration(calls);
    messenger.setMockMethodCallHandler(_siri, (call) async {
      if (call.method == 'pendingChanges') {
        return [
          for (final id in queue) {'token': id, 'eventId': id},
        ];
      }
      queue.removeWhere(((call.arguments as Map)['tokens'] as List).contains);
      return null;
    });
    final widgets = MethodChannel(
      CalendarWidgetChannelContract.channelNameFor(TargetPlatform.iOS)!,
    );
    messenger.setMockMethodCallHandler(widgets, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(_siri, null);
      messenger.setMockMethodCallHandler(widgets, null);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  Future<SiriEventFollowUp> start({bool onboarded = true}) async {
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': onboarded,
      'morningBriefingEnabled': true,
      'morningBriefingHour': 8,
      'morningBriefingMinute': 30,
    });
    final container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(
          SettingsRepository(
            preferences: await SharedPreferences.getInstance(),
          ),
        ),
        notificationServiceProvider.overrideWithValue(
          RecordingNotifications(calls),
        ),
        alarmServiceProvider.overrideWithValue(RecordingAlarms(calls)),
        eventRepositoryProvider.overrideWithValue(repository),
        todoDatabaseMigrationServiceProvider.overrideWithValue(migration),
      ],
    );
    addTearDown(container.dispose);
    return container.read(siriEventFollowUpProvider);
  }

  test('updates reminders, alarms and the briefing without a screen', () async {
    repository.events['added'] = harnessEvent('added');
    repository.events['deleted'] = harnessEvent(
      'deleted',
    ).copyWith(deletedAt: DateTime(2026));
    queue.addAll(['added', 'deleted']);

    await (await start()).request();

    expect(calls, [
      'migrate',
      'cancel added',
      'schedule added',
      'alarm added',
      'cancel deleted',
      'briefing 8:30',
    ]);
    expect(queue, isEmpty);
    // The Drive upload waits for the calendar.
    expect(repository.pendingSyncReads, 0);
  });

  test('a second change needs no new start', () async {
    await start();
    repository.events['later'] = harnessEvent('later');
    queue.add('later');
    await messenger.handlePlatformMessage(
      _siri.name,
      _siri.codec.encodeMethodCall(const MethodCall('eventsChanged')),
      (_) {},
    );
    expect(calls, contains('schedule later'));
    expect(queue, isEmpty);
  });

  test('a start without a Siri change opens nothing', () async {
    await (await start()).request();
    expect(calls, isEmpty);
  });

  test('changes wait while the database cannot be opened', () async {
    repository.events['added'] = harnessEvent('added');
    queue.add('added');
    migration.fails = true;
    final followUp = await start();
    await followUp.request();
    expect(calls, ['migrate']);
    expect(queue, ['added']);

    migration.fails = false;
    await followUp.request();
    expect(calls, contains('schedule added'));
    expect(queue, isEmpty);
  });

  test('changes wait until Daily is set up', () async {
    queue.add('added');
    await (await start(onboarded: false)).request();
    expect(calls, isEmpty);
    expect(queue, ['added']);
  });

  test('main follows up before the first frame', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(
      main,
      contains('container.read(siriEventFollowUpProvider).request()'),
    );
  });

  test('two callers share one database check', () async {
    var opened = 0;
    final directory = await Directory.systemTemp.createTemp('daily-1477');
    addTearDown(() => directory.delete(recursive: true));
    final service = TodoDatabaseMigrationService(
      databaseFile: () async {
        opened++;
        return File('${directory.path}/daily.sqlite');
      },
      hasLinkedGoogleAccount: () => false,
      loadRemoteEvents: () async => null,
      backupMigratedEvents: () async {},
    );
    addTearDown(service.dispose);
    await Future.wait([service.migrateIfNeeded(), service.migrateIfNeeded()]);
    expect(opened, 1);
    await service.migrateIfNeeded();
    expect(opened, 2);
  });
}

class _Migration extends Fake implements TodoDatabaseMigrationService {
  _Migration(this.calls);

  final List<String> calls;
  var fails = false;

  @override
  Future<TodoMigrationResult> migrateIfNeeded() async {
    calls.add('migrate');
    if (fails) throw StateError('busy');
    return const TodoMigrationResult(migrated: false, backupPending: false);
  }
}
