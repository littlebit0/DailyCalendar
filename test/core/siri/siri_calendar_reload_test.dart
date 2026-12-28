import 'dart:io';

import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/siri/siri_event_follow_up.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/notification_app_harness.dart';

const _siri = MethodChannel('daily/siri_event_changes');

/// Siri writes the database file from its own connection, which drift does not
/// notice. A frame drawn right after used to bring the old events back.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final day = DateTime(2026, 7, 15);
  final provider = eventsInRangeProvider(
    CalendarRange(day, day.add(const Duration(days: 1))),
  );
  late File file;
  late ProviderContainer container;
  late List<List<CalendarEvent>> shown;

  setUpAll(initializeDateFormatting);
  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final widgets = MethodChannel(
      CalendarWidgetChannelContract.channelNameFor(TargetPlatform.iOS)!,
    );
    messenger.setMockMethodCallHandler(widgets, (_) async => null);
    messenger.setMockMethodCallHandler(
      _siri,
      (call) async => call.method == 'pendingChanges'
          ? [
              {'token': 'a', 'eventId': 'a'},
            ]
          : null,
    );
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final directory = Directory.systemTemp.createTempSync('daily-siri');
    file = File('${directory.path}/daily.sqlite');
    final database = AppDatabase.forTesting(openAppDatabaseFile(file));
    await DriftEventRepository(database).saveAllAtomically([
      for (final id in ['a', 'b'])
        harnessEvent(id, start: day.add(const Duration(hours: 9))),
    ]);
    container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(
          SettingsRepository(
            preferences: await SharedPreferences.getInstance(),
          ),
        ),
        databaseProvider.overrideWithValue(database),
        notificationServiceProvider.overrideWithValue(
          RecordingNotifications([]),
        ),
        alarmServiceProvider.overrideWithValue(RecordingAlarms([])),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
      directory.deleteSync(recursive: true);
      messenger.setMockMethodCallHandler(_siri, null);
      messenger.setMockMethodCallHandler(widgets, null);
      debugDefaultTargetPlatformOverride = null;
    });
    shown = [];
    container.listen(provider, (_, next) {
      if (next.value case final events?) shown.add(events);
    });
    await container.read(provider.future);
    shown.clear();
  });

  void writeAsSiri(String sql) => sqlite3.open(file.path)
    ..execute(sql)
    ..close();

  Future<List<String>> titlesAfterReload() async {
    container.read(reloadEventsWrittenOutsideProvider)();
    // What a frame drawn at once does.
    container.read(provider);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return [for (final event in container.read(provider).value!) event.title]
      ..sort();
  }

  for (final (name, sql, titles) in [
    ('delete', "UPDATE event_records SET deleted_at = 1 WHERE id = 'a'", ['b']),
    (
      'rename',
      "UPDATE event_records SET title = 'new' WHERE id = 'a'",
      ['b', 'new'],
    ),
    (
      'move',
      'UPDATE event_records SET start_at = start_at + 864000, '
          "end_at = end_at + 864000 WHERE id = 'a'",
      ['b'],
    ),
  ]) {
    test('the calendar shows a $name by Siri', () async {
      writeAsSiri(sql);
      expect(await titlesAfterReload(), titles);
      expect(shown, hasLength(1));
    });
  }

  test('coming back without a Siri change draws nothing again', () async {
    expect(await titlesAfterReload(), ['a', 'b']);
    expect(shown, isEmpty);
  });

  test(
    'the follow-up of a Siri change reloads the calendar',
    () async {
      writeAsSiri("UPDATE event_records SET deleted_at = 1 WHERE id = 'a'");
      // With the calendar on screen.
      final followUp = container.read(siriEventFollowUpProvider)
        ..onFailure = (_) {};
      final done = followUp.request();
      for (var i = 0; i < 300 && shown.isEmpty; i++) {
        container.read(provider);
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await done;
      expect(shown.last.map((event) => event.id), ['b']);
    },
    timeout: const Timeout(Duration(seconds: 10)),
  );

  // Only the app's own state can call it, so its code is checked.
  test('coming back to the app reloads the calendar', () {
    final app = File('lib/app/daily_app.dart').readAsStringSync();
    final resumed = app.substring(
      app.indexOf('case AppLifecycleState.resumed:'),
      app.indexOf('case AppLifecycleState.paused:'),
    );
    expect(resumed, contains('ref.read(reloadEventsWrittenOutsideProvider)()'));
  });
}
