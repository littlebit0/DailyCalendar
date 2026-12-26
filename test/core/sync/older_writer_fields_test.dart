import 'dart:convert';

import 'package:daily/core/sync/sync_version.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

const _alarmKeys = [
  'alarmMinutesBefore',
  'alarmCustomAt',
  'alarmMinutesBeforeList',
  'alarmCustomAtList',
];
const _unknownTo400 = [
  'recurrenceDetails',
  'recurrenceAnchorDay',
  ..._alarmKeys,
  'showOvernightOnFollowingDays',
];

/// #1577: an app older than the fields of an event edits only its title.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final start = DateTime(2027, 3, 2, 9);
  final series =
      harnessEvent(
        'event',
        start,
        title: 'Old',
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.weekly,
          byDay: ['TU', 'TH'],
        ),
      ).copyWith(
        alarmEnabled: true,
        completed: true,
        alarmMinutesBefore: 15,
        alarmMinutesBeforeList: [15],
      );

  late FakeAppDataDrive drive;
  late SyncDevice a;
  late SyncDevice b;

  Future<void> prepare(CalendarEvent event) async {
    FlutterSecureStorage.setMockInitialValues({});
    drive = FakeAppDataDrive();
    a = await SyncDevice.create('A', drive);
    b = await SyncDevice.create('B', drive);
    await a.commands.save(event);
    await settle([a, b]);
  }

  Map<String, Object?> file() => Map<String, Object?>.from(
    drive.payload(eventDriveFile('event'))['event'] as Map,
  );

  /// Writes the event file as another writer: without [unknown], with [edit].
  void write(List<String> unknown, Map<String, Object?> edit) {
    final name = eventDriveFile('event');
    final id = drive.files.entries.firstWhere((e) => e.value.name == name).key;
    final data =
        jsonDecode(jsonEncode(drive.payload(name))) as Map<String, Object?>;
    final event = data['event'] as Map<String, Object?>;
    unknown.forEach(event.remove);
    event
      ..['updatedAt'] = DateTime.now()
          .toUtc()
          .add(const Duration(seconds: 2))
          .toIso8601String()
      ..addAll(edit);
    data['sourceDeviceId'] = 'old';
    drive.put(id, name, data);
  }

  /// Both devices and the file agree, and nothing is uploaded again.
  Future<CalendarEvent> settled() async {
    await settle([a, b]);
    final event = await a.event('event');
    expect(
      eventVersionValues(await b.event('event')),
      eventVersionValues(event),
    );
    expect(file()['title'], event.title);
    drive.writes.clear();
    await settle([a, b]);
    expect(drive.writes, isEmpty);
    return event;
  }

  for (final (version, unknown) in [
    ('4.0.0', _unknownTo400),
    ('3.1.0', [..._unknownTo400, 'completed']),
  ]) {
    test('a title edit from $version keeps the newer values', () async {
      await prepare(series);
      write(unknown, {'title': 'New'});
      final event = await settled();
      expect(event.title, 'New');
      expect(event.recurrence.byDay, ['TU', 'TH']);
      expect(event.alarmMinutesBefore, 15);
      expect(event.completed, isTrue);
      expect(file()['recurrenceDetails'], isNotNull);
      expect(file()['alarmMinutesBefore'], 15);
      expect(file()['completed'], isTrue);
    });
  }

  test('the month day and a custom alarm are kept', () async {
    final custom = DateTime(2027, 3, 1, 20);
    await prepare(
      harnessEvent(
        'event',
        start,
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.monthly,
          anchorDay: 31,
        ),
      ).copyWith(
        alarmEnabled: true,
        alarmCustomAt: custom,
        alarmCustomAtList: [custom],
        alarmMinutesBeforeList: [],
      ),
    );
    write(_unknownTo400, {'title': 'New'});
    final event = await settled();
    expect(event.title, 'New');
    expect(event.recurrence.anchorDay, 31);
    expect(event.alarmCustomAt!.isAtSameMomentAs(custom), isTrue);
  });

  test('a repeat, start or alarm changed there is taken', () async {
    await prepare(series);
    write(_unknownTo400, {'recurrenceInterval': 2, 'alarmEnabled': false});
    var event = await settled();
    expect(event.recurrence.interval, 2);
    expect(event.recurrence.hasDetails, isFalse);
    expect(event.alarmEnabled, isFalse);
    expect(event.alarmMinutesBefore, 0);

    await prepare(series);
    final moved = start.add(const Duration(days: 1));
    write(_unknownTo400, {
      'startAt': moved.toUtc().toIso8601String(),
      'endAt': moved.add(const Duration(hours: 1)).toUtc().toIso8601String(),
    });
    event = await settled();
    expect(event.startAt, moved);
    expect(event.recurrence.hasDetails, isFalse);
    expect(event.alarmMinutesBefore, 15);
  });

  test(
    'a deletion wins over an edit there at the same time, not a later one',
    () async {
      for (final later in [false, true]) {
        await prepare(series);
        await a.commands.delete('event');
        final deletion = eventChangedAt(
          (await a.repository.findById('event'))!,
        );
        write(_unknownTo400, {
          'title': 'New',
          'updatedAt': deletion
              .add(Duration(seconds: later ? 1 : 0))
              .toIso8601String(),
        });
        await settle([a, b]);
        for (final device in [a, b]) {
          final event = await device.repository.findById('event');
          expect(event?.isDeleted ?? true, !later, reason: device.name);
          if (later) expect(event!.recurrence.byDay, ['TU', 'TH']);
        }
      }
    },
  );

  test('a value cleared by a writer that knows it is cleared', () async {
    await prepare(series);
    write(const [], {
      'recurrenceDetails': null,
      'recurrenceAnchorDay': null,
      'alarmMinutesBefore': 0,
      'alarmMinutesBeforeList': [0],
      'completed': false,
    });
    final event = await settled();
    expect(event.recurrence.hasDetails, isFalse);
    expect(event.alarmMinutesBefore, 0);
    expect(event.completed, isFalse);
  });

  test(
    'an event the connector made without alarm fields arrives as is',
    () async {
      await prepare(harnessEvent('event', start));
      write(_alarmKeys, {'title': 'Connector'});
      final written = file();
      await settle([a, b]);
      final event = await a.event('event');
      expect(event.title, 'Connector');
      expect(event.alarmMinutesBefore, 0);
      expect(
        event.updatedAt.isAtSameMomentAs(
          DateTime.parse(written['updatedAt'] as String),
        ),
        isTrue,
      );
    },
  );
}
