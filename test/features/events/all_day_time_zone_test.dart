import 'dart:io';

import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

/// #1350: one database file, opened in several time zones.
///
/// `tool/tests/test_all_day_time_zone.py` runs this file once per zone, each in
/// its own process, with the file in DAILY_ZONE_DB and the step in
/// DAILY_ZONE_STEP. Without them all steps run here, in this computer's zone.
void main() {
  final path = Platform.environment['DAILY_ZONE_DB'];
  final step = Platform.environment['DAILY_ZONE_STEP'];
  late File file;

  setUpAll(() async {
    file = File(
      path ??
          p.join(
            (await Directory.systemTemp.createTemp('daily-zone')).path,
            'daily.sqlite',
          ),
    );
  });
  tearDownAll(() async {
    if (path == null) await file.parent.delete(recursive: true);
  });

  Future<SyncDevice> open() => SyncDevice.create(
    'phone',
    FakeAppDataDrive(),
    executor: openAppDatabaseFile(file),
  );

  test('write', () async {
    final device = await open();
    await device.repository.saveAllAtomically([
      _allDay('single', DateTime(2026, 12, 25)),
      _allDay(
        'series',
        DateTime(2026, 12, 25),
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          until: DateTime(2026, 12, 29),
          excludedDates: [DateTime(2026, 12, 27)],
        ),
      ),
      // Daylight saving starts or ends inside these in New York and London.
      _allDay('march-us', DateTime(2026, 3, 7), days: 3),
      _allDay('march-uk', DateTime(2026, 3, 28), days: 3),
      _allDay('october-uk', DateTime(2026, 10, 24), days: 3),
      _allDay('november-us', DateTime(2026, 10, 31), days: 3),
      _allDay(
        'weekly',
        DateTime(2026, 3, 1),
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.weekly,
          until: DateTime(2026, 4, 5),
        ),
      ),
      harnessEvent(
        'timed',
        _timedStart.toLocal(),
      ).copyWith(alarmEnabled: true, alarmMinutesBefore: 10),
    ]);
  }, skip: step != null && step != 'write');

  test('read', () async {
    await _expectDates(await open());
  }, skip: step != null && step != 'read');

  test('edit', () async {
    final device = await open();
    final single = await device.event('single');
    await device.commands.save(single.copyWith(title: 'renamed'));
    await device.deleteOnly('series', DateTime(2026, 12, 28));
    await device.endAfter('weekly', DateTime(2026, 3, 29));
  }, skip: step != null && step != 'edit');

  test('read after the edit', () async {
    await _expectDates(await open(), edited: true);
  }, skip: step != null && step != 'read-edited');
}

final _timedStart = DateTime.utc(2026, 12, 24, 18, 30);

CalendarEvent _allDay(
  String id,
  DateTime start, {
  int days = 1,
  RecurrenceRule recurrence = const RecurrenceRule(),
}) => harnessEvent(id, start, recurrence: recurrence).copyWith(
  allDay: true,
  endAt: DateTime(start.year, start.month, start.day + days),
);

Future<void> _expectDates(SyncDevice device, {bool edited = false}) async {
  final repository = device.repository;
  final title = edited ? 'renamed' : 'single';

  Future<List<String>> on(DateTime day) async => [
    for (final event in await repository.eventsInRange(
      day,
      DateTime(day.year, day.month, day.day + 1),
    ))
      if (event.allDay) event.title,
  ]..sort();

  final seriesDays = [25, 26, if (!edited) 28, 29];
  for (var day = 22; day <= 31; day++) {
    final date = DateTime(2026, 12, day);
    final expected = [
      if (day == 25) title,
      if (seriesDays.contains(day)) 'series',
    ]..sort();
    expect(await on(date), expected, reason: '$date');
    final watched = await repository
        .watchEventsInRange(date, DateTime(2026, 12, day + 1))
        .first;
    expect(
      [
        for (final event in watched)
          if (event.allDay) event.title,
      ]..sort(),
      expected,
    );
  }

  for (final (id, start, end) in [
    ('march-us', DateTime(2026, 3, 7), DateTime(2026, 3, 10)),
    ('march-uk', DateTime(2026, 3, 28), DateTime(2026, 3, 31)),
    ('october-uk', DateTime(2026, 10, 24), DateTime(2026, 10, 27)),
    ('november-us', DateTime(2026, 10, 31), DateTime(2026, 11, 3)),
  ]) {
    final event = await device.event(id);
    expect((event.startAt, event.endAt), (start, end), reason: id);
  }
  final weekly = await repository.eventsInRange(
    DateTime(2026, 2, 20),
    DateTime(2026, 5),
  );
  expect(
    [
      for (final event in weekly)
        if (event.id == 'weekly') event.startAt,
    ],
    [
      for (final day in [1, 8, 15, 22, 29, if (!edited) 36])
        DateTime(2026, 3, day),
    ],
  );

  final single = (await repository.search(title)).single;
  expect(single.startAt, DateTime(2026, 12, 25));
  expect(single.alarmBaseTime, DateTime(2026, 12, 25, 9));

  final timed = await device.event('timed');
  expect(timed.startAt.toUtc(), _timedStart);
  expect(timed.endAt.toUtc(), _timedStart.add(const Duration(hours: 1)));
  expect(timed.alarmFireTimes.map((time) => time.toUtc()), [
    _timedStart.subtract(const Duration(minutes: 10)),
  ]);
  final around = await repository.eventsInRange(
    _timedStart.toLocal(),
    _timedStart.add(const Duration(minutes: 1)).toLocal(),
  );
  expect(around.map((event) => event.id), contains('timed'));

  // Nothing was uploaded yet: this device sends the dates on its first sync.
  await device.sync();
  Map<String, Object?> sent(String id) =>
      device.drive.payload(eventDriveFile(id))['event']!
          as Map<String, Object?>;
  expect(sent('single')['startDate'], '2026-12-25');
  expect(sent('single')['endDate'], '2026-12-26');
  // Versions before the date-only fields read the first ten letters of these.
  expect(sent('single')['startAt'], startsWith('2026-12-25'));
  expect(sent('series')['startDate'], '2026-12-25');
  expect(sent('series')['recurrenceUntilDate'], '2026-12-29');
  expect(sent('series')['recurrenceExcludedDatesOnly'], [
    '2026-12-27',
    if (edited) '2026-12-28',
  ]);
  expect(sent('march-us')['endDate'], '2026-03-10');
  expect(sent('timed')['startAt'], '2026-12-24T18:30:00.000Z');
  // The test database stays unsynced for the next zone.
  await device.database.customStatement(
    "UPDATE event_records SET sync_status = 'pending'",
  );
}
