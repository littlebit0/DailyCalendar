import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/core/sync/event_merge.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/sync_version.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

/// #1507: two devices exclude different days of one series before they
/// receive each other's change.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final month = DateTime(2027, 3);
  DateTime day(int day) => DateTime(2027, 3, day);
  final series = harnessEvent(
    'series',
    DateTime(2027, 3, 1, 9),
    title: '운동',
    recurrence: const RecurrenceRule(
      frequency: RecurrenceFrequency.daily,
      count: 4,
    ),
  );

  late FakeAppDataDrive drive;
  late SyncDevice a;
  late SyncDevice b;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    drive = FakeAppDataDrive();
    a = await SyncDevice.create('A', drive);
    b = await SyncDevice.create('B', drive);
    await a.commands.save(series);
    await settle([a, b]);
    expect(await b.shown(month), ['1 운동', '2 운동', '3 운동', '4 운동']);
  });

  final actions = {
    ('completed', 'completed'): ['1 운동', '2 운동*', '3 운동*', '4 운동'],
    ('deleted', 'deleted'): ['1 운동', '4 운동'],
    ('deleted', 'completed'): ['1 운동', '3 운동*', '4 운동'],
    ('completed', 'deleted'): ['1 운동', '2 운동*', '4 운동'],
  };
  Future<void> act(SyncDevice device, String action, int on) =>
      action == 'completed'
      ? device.complete('series', day(on))
      : device.deleteOnly('series', day(on));

  // Who uploads first, and whether an open app uploads before it receives.
  final orders = {
    'A first': (SyncDevice a, SyncDevice b) => settle([a, b]),
    'B first': (SyncDevice a, SyncDevice b) => settle([b, a]),
    'both only upload first': (SyncDevice a, SyncDevice b) async {
      await a.upload();
      await b.upload();
      await settle([a, b]);
    },
  };

  for (final MapEntry(key: (first, second), value: expected)
      in actions.entries) {
    for (final MapEntry(key: order, value: sync) in orders.entries) {
      test('$first on A, then $second on B, $order', () async {
        await act(a, first, 2);
        await act(b, second, 3);
        await sync(a, b);
        await expectSettled([a, b], month, expected);
        expect(
          eventVersionValues(await a.event('series')),
          eventVersionValues(await b.event('series')),
        );
      });
    }
  }

  test('three devices keep all three days', () async {
    final c = await SyncDevice.create('C', drive);
    await c.sync();
    await a.complete('series', day(1));
    await b.complete('series', day(2));
    await c.complete('series', day(3));
    await settle([c, a, b]);
    await expectSettled([a, b, c], month, ['1 운동*', '2 운동*', '3 운동*', '4 운동']);
  });

  test(
    'widgets show the merged days also when the upload then fails',
    () async {
      await a.deleteOnly('series', day(2));
      await a.upload();
      await b.deleteOnly('series', day(3));
      final before = b.widgetRefreshes;
      // Only the upload of the merged event fails.
      drive.intercept = (request) =>
          request.method == 'GET' ? null : http.Response('', 503);
      await expectLater(
        b.service.syncPendingChangesNow(),
        throwsA(isA<GoogleDriveSyncException>()),
      );
      expect(await b.shown(month), ['1 운동', '4 운동']);
      expect(b.widgetRefreshes, greaterThan(before));
    },
  );

  test('an undone completion shows one open event', () async {
    await a.complete('series', day(2));
    await b.complete('series', day(3));
    final done = (await a.repository.eventsInRange(day(2), day(3))).single;
    await a.commands.setCompleted(done, false);
    await settle([a, b]);
    await expectSettled([a, b], month, ['1 운동', '2 운동', '3 운동*', '4 운동']);
  });

  test('a deleted series stays deleted', () async {
    await a.complete('series', day(2));
    await b.commands.delete('series');
    await settle([a, b]);
    await expectSettled([a, b], month, ['2 운동*']);
  });

  test('days are not mixed into a series whose start changed', () async {
    await a.deleteOnly('series', day(2));
    final moved = await b.event('series');
    await b.commands.save(
      moved.copyWith(
        startAt: DateTime(2027, 3, 1, 10),
        endAt: DateTime(2027, 3, 1, 11),
      ),
    );
    await settle([a, b]);
    final result = await a.event('series');
    expect(result.startAt.hour, 10);
    expect(result.recurrence.excludedDates, isEmpty);
    await expectSettled([a, b], month, ['1 운동', '2 운동', '3 운동', '4 운동']);
  });

  test('a repeat removed and set again gets the old days back when neither '
      'edit was uploaded (documented limit)', () async {
    await a.deleteOnly('series', day(2));
    await settle([a, b]);
    Future<void> setRepeat(RecurrenceRule rule) async {
      final base = await a.event('series');
      await a.commands.editRecurringOccurrence(
        occurrence: base,
        draft: EventDraft(
          title: base.title,
          startAt: base.startAt,
          endAt: base.endAt,
          recurrence: rule,
        ),
        scope: RecurringEditScope.all,
      );
    }

    await setRepeat(const RecurrenceRule());
    final single = await a.event('series');
    expect(single.recurrence.excludedDates, isEmpty);
    await a.commands.save(single.copyWith(recurrence: series.recurrence));
    expect(await a.shown(month), ['1 운동', '2 운동', '3 운동', '4 운동']);
    await settle([a, b]);
    await expectSettled([a, b], month, ['1 운동', '3 운동', '4 운동']);
  });

  group('the merged version', () {
    CalendarEvent version(
      List<int> days, {
      int minute = 0,
      String title = '',
    }) => series.copyWith(
      title: title,
      updatedAt: DateTime.utc(2027, 1, 1, 0, minute),
      recurrence: series.recurrence.copyWith(
        excludedDates: days.map(day).toList(),
      ),
    );
    List<int> days(CalendarEvent event) => [
      for (final date in event.recurrence.excludedDates) date.day,
    ];

    test('is the same from both sides and wins over both, also on a tie', () {
      for (final minute in [0, 1]) {
        final left = version([2], title: 'left');
        final right = version([3], title: 'right', minute: minute);
        final merged = mergeEventVersions(left, right);
        expect(days(merged), [2, 3]);
        expect(
          eventVersionValues(merged),
          eventVersionValues(mergeEventVersions(right, left)),
        );
        for (final old in [left, right]) {
          expect(compareEventVersions(merged, old), greaterThan(0));
          expect(mergeEventVersions(merged, old), same(merged));
          expect(mergeEventVersions(old, merged), same(merged));
        }
      }
    });

    test('is the winner itself when it already has every day', () {
      final old = version([2]);
      final winner = version([2, 3], minute: 1);
      expect(mergeEventVersions(old, winner), same(winner));
      expect(mergeEventVersions(winner, old), same(winner));
    });

    test('is not made for another rule, length or single events', () {
      final old = version([2]);
      final winner = version([3], minute: 1);
      for (final changed in [
        winner.copyWith(allDay: true),
        winner.copyWith(recurrence: winner.recurrence.copyWith(interval: 2)),
        winner.copyWith(recurrence: winner.recurrence.copyWith(until: day(3))),
        winner.copyWith(recurrence: const RecurrenceRule()),
        winner.copyWith(deletedAt: DateTime.utc(2027, 1, 2)),
      ]) {
        expect(mergeEventVersions(old, changed), same(changed));
      }
    });
  });
}
