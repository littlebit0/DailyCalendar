import 'package:daily/core/calendar/detached_occurrence_id.dart';
import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

/// #1847: a device that has a series, but not an event detached from it, gives
/// that event's ID away again. So Drive never gets the series first.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final month = DateTime(2026, 12);
  late FakeAppDataDrive drive;
  late SyncDevice a;
  late SyncDevice b;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    drive = FakeAppDataDrive();
    a = await SyncDevice.create('A', drive);
    b = await SyncDevice.create('B', drive);
  });

  /// Runs [action] while Drive takes no new file for the event [id].
  Future<void> rejecting(String id, Future<void> Function() action) async {
    drive.intercept = (request) =>
        request.method == 'POST' && request.body.contains(eventDriveFile(id))
        ? http.Response('', 400)
        : null;
    await expectLater(action(), throwsA(anything));
    drive.intercept = null;
    expect(drive.names, isNot(contains(eventDriveFile(id))));
  }

  int written(String id) => drive.writes.indexOf(eventDriveFile(id));

  for (final allDay in [false, true]) {
    group(allDay ? 'all-day' : 'timed', () {
      DateTime day(int day) => DateTime(2026, 12, day, allDay ? 0 : 10);

      // Mondays: 7, 14, 21, 28.
      setUp(() async {
        await a.commands.save(
          harnessEvent(
            'series',
            day(7),
            title: '회의',
            recurrence: const RecurrenceRule(
              frequency: RecurrenceFrequency.weekly,
            ),
          ).copyWith(
            allDay: allDay,
            endAt: allDay ? day(8) : day(7).add(const Duration(hours: 1)),
          ),
        );
        await settle([a, b]);
      });

      Future<void> move(
        SyncDevice device,
        int from,
        int to, {
        RecurringMoveScope scope = RecurringMoveScope.onlyThis,
      }) async => device.commands.moveRecurringOccurrence(
        occurrence: await device.occurrence('series', day(from)),
        targetStart: day(to),
        scope: scope,
      );
      Future<void> moveAll(SyncDevice device, int from, int to) async =>
          device.commands.moveRecurringSeries(
            occurrence: await device.occurrence('series', day(from)),
            targetStart: day(to),
          );

      /// A detaches the 14th a second time and brings it back once more.
      Future<void> detachAgain() async {
        await moveAll(a, 7, 14);
        await move(a, 14, 11);
        await moveAll(a, 28, 14);
        expect(await a.shown(month), contains('14 회의'));
      }

      /// B moves the 14th as soon as it has it.
      Future<void> detachOnB() async {
        if ((await b.shown(month)).contains('14 회의')) await move(b, 14, 16);
      }

      Future<void> finish(List<String> expected) async {
        await settle([a, b]);
        await detachOnB();
        await settle([a, b]);
        await expectSettled([a, b], month, expected);
      }

      final second = detachedOccurrenceId('series', day(14), number: 2);

      for (final bFirst in [false, true]) {
        test('both events stay when the earlier one could not be uploaded, '
            'B first: $bFirst', () async {
          await move(a, 14, 10);
          await settle([a, b]);
          await detachAgain();
          await rejecting(second, a.upload);
          await b.sync();
          await detachOnB();
          if (bFirst) await b.sync();
          await finish(['10 회의', '11 회의', '16 회의', '21 회의', '28 회의']);
        });
      }

      test('also for the first event of a day, after two failures', () async {
        await moveAll(a, 7, 8);
        await move(a, 15, 10);
        final first = detachedOccurrenceId('series', day(15));
        await rejecting(first, a.upload);
        await moveAll(a, 22, 15);
        await rejecting(first, a.sync);
        await b.sync();
        Future<void> detach() async {
          if ((await b.shown(month)).contains('15 회의')) await move(b, 15, 16);
        }

        await detach();
        await settle([a, b]);
        await detach();
        await settle([a, b]);
        await expectSettled(
          [a, b],
          month,
          ['1 회의', '10 회의', '16 회의', '22 회의', '29 회의'],
        );
      });

      test('also when the earlier one was deleted', () async {
        await move(a, 14, 10);
        await settle([a, b]);
        await detachAgain();
        await a.commands.delete(second);
        await rejecting(second, a.upload);
        await b.sync();
        await detachOnB();
        await finish(['10 회의', '16 회의', '21 회의', '28 회의']);
        expect(
          (await b.repository.findById(second))?.isDeleted ?? true,
          isTrue,
        );
      });

      test("also when the earlier one is a series of '이후 일정'", () async {
        await move(a, 14, 10);
        await moveAll(a, 21, 14);
        await settle([a, b]);
        await move(a, 14, 15, scope: RecurringMoveScope.future);
        // The new series has an event of its own that must go before it.
        await a.complete(second, day(22));
        final series = await a.event('series');
        await a.commands.editRecurringOccurrence(
          occurrence: series,
          draft: EventDraft(
            title: series.title,
            startAt: series.startAt,
            endAt: series.endAt,
            allDay: allDay,
            recurrence: series.recurrence.copyWith(
              until: DateTime(2026, 12, 28),
            ),
          ),
          scope: RecurringEditScope.all,
        );
        expect(await a.shown(month), contains('14 회의'));
        await rejecting(second, a.upload);
        await b.sync();
        // Only the changed series has the new 14th; the one before it is the
        // occurrence that A moved.
        if ((await b.event('series')).recurrence.until != null) {
          await detachOnB();
        }
        await a.upload();
        await b.sync();
        await finish([
          '10 회의',
          '15 회의',
          '16 회의',
          '21 회의',
          '22 회의*',
          '28 회의',
          '29 회의',
        ]);
        final done = written(detachedOccurrenceId(second, day(22)));
        expect(done, isNonNegative);
        expect(done, lessThan(written(second)));
        expect(
          written(second),
          lessThan(drive.writes.lastIndexOf(eventDriveFile('series'))),
        );
      });

      test('also when only the series was queued', () async {
        await move(a, 14, 10);
        await settle([a, b]);
        await detachAgain();
        final before = drive.writes.length;
        await a.service.backupNow(eventIds: {'series'}, includeSettings: false);
        expect(drive.writes.skip(before), [
          eventDriveFile(second),
          eventDriveFile('series'),
        ]);
      });

      test(
        'also when it was detached while the series was uploading',
        () async {
          await move(a, 14, 10);
          await settle([a, b]);
          await a.commands.save(
            (await a.event('series')).copyWith(memo: '자료 챙기기'),
          );
          var listed = false;
          drive.intercept = (request) async {
            if (!listed && request.url.path == '/drive/v3/files') {
              listed = true;
              await detachAgain();
            }
            return request.method == 'POST' &&
                    request.body.contains(eventDriveFile(second))
                ? http.Response('', 400)
                : null;
          };
          await expectLater(a.upload(), throwsA(anything));
          expect(listed, isTrue);
          drive.intercept = null;
          await b.sync();
          await detachOnB();
          await finish(['10 회의', '11 회의', '16 회의', '21 회의', '28 회의']);
        },
      );

      test('and a newer version of it on Drive is reported', () async {
        await move(a, 14, 10);
        await settle([a, b]);
        final id = detachedOccurrenceId('series', day(14));
        final file = drive.files.entries.singleWhere(
          (entry) => entry.value.name == eventDriveFile(id),
        );
        drive.put(file.key, file.value.name, {
          ...file.value.data,
          'event': {
            ...file.value.data['event']! as Map<String, Object?>,
            'updatedAt': '2100-01-01T00:00:00.000Z',
          },
        });
        Future<void> memo(String id) async =>
            a.commands.save((await a.event(id)).copyWith(memo: '자료 챙기기'));
        await memo('series');
        var listed = false;
        drive.intercept = (request) async {
          if (!listed && request.url.path == '/drive/v3/files') {
            listed = true;
            await memo(id);
            await moveAll(a, 7, 8);
          }
          return null;
        };
        await expectLater(
          a.service.syncPendingChangesNow(),
          throwsA(
            isA<GoogleDriveSyncException>().having(
              (error) => error.message,
              'message',
              contains('다른 기기에 더 새로운 변경이 있어'),
            ),
          ),
        );
      });

      for (final bFirst in [false, true]) {
        test('one occurrence that both detach stays one event, '
            'B first: $bFirst', () async {
          await move(a, 14, 10);
          await settle([a, b]);
          await detachAgain();
          await settle([a, b]);
          await a.complete('series', day(14));
          await b.complete('series', day(14));
          await settle(bFirst ? [b, a] : [a, b]);
          await expectSettled(
            [a, b],
            month,
            ['10 회의', '11 회의', '14 회의*', '21 회의', '28 회의'],
          );
        });
      }
    });
  }
}
