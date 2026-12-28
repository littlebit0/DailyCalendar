import 'dart:convert';

import 'package:daily/core/calendar/detached_occurrence_id.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

/// #1848: 4.3.1 and older give a completed occurrence another ID than newer
/// versions. Completed on both, it must end up as one event.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final month = DateTime(2026, 12);
  // B completes now; the old device before or after that.
  final earlier = DateTime(2026, 12, 1, 9);
  final later = DateTime(2100);
  late FakeAppDataDrive drive;
  late SyncDevice b;
  late SyncDevice c;

  for (final allDay in [false, true]) {
    group(allDay ? 'all-day' : 'timed', () {
      DateTime day(int day) => DateTime(2026, 12, day, allDay ? 0 : 10);
      final shared = detachedOccurrenceId('series', day(14));
      final legacy = legacyCompletionId('series', day(14));
      const one = ['7 회의', '14 회의*', '21 회의', '28 회의'];

      CalendarEvent series(String id, {DateTime? until}) =>
          harnessEvent(
            id,
            day(7),
            title: '회의',
            recurrence: RecurrenceRule(
              frequency: RecurrenceFrequency.weekly,
              until: until,
            ),
          ).copyWith(
            allDay: allDay,
            category: EventCategory(
              id: 'work',
              label: '업무',
              colorValue: EventCategory.basic.colorValue,
            ),
            endAt: allDay ? day(8) : day(7).add(const Duration(hours: 1)),
            reminderMinutesBeforeList: [10],
          );

      setUp(() async {
        FlutterSecureStorage.setMockInitialValues({});
        drive = FakeAppDataDrive();
        b = await SyncDevice.create('B', drive);
        c = await SyncDevice.create('C', drive);
        await b.commands.save(series('series'));
        await settle([b, c]);
      });

      void put(String name, Map<String, Object?> data) {
        final old = drive.files.entries
            .where((file) => file.value.name == name)
            .firstOrNull;
        drive.put(old?.key ?? 'old-$name', name, data);
      }

      /// What 4.3.1 uploads after completing the [on]th of [of] at [at]. Its
      /// version of the series is there only [withSeries]: a newer one wins.
      Future<void> oldCompletes({
        int on = 14,
        String of = 'series',
        String? id,
        DateTime? at,
        bool withSeries = false,
        CalendarEvent Function(CalendarEvent event)? change,
      }) async {
        final time = at ?? earlier;
        final own = FakeAppDataDrive();
        final a = await SyncDevice.create('A', own);
        final base = series(of);
        final done = base.copyWith(
          id: id ?? legacyCompletionId(of, day(on)),
          recurrence: const RecurrenceRule(),
          startAt: day(on),
          endAt: allDay ? day(on + 1) : day(on).add(const Duration(hours: 1)),
          completed: true,
          createdAt: time,
          updatedAt: time,
        );
        await a.repository.save(
          base.copyWith(
            recurrence: base.recurrence.copyWith(
              excludedDates: [DateTime(2026, 12, on)],
            ),
            updatedAt: time,
          ),
        );
        await a.repository.save(change?.call(done) ?? done);
        await a.sync();
        for (final file in own.files.values) {
          final isSeries = file.name == eventDriveFile(of);
          if (!isSeries || withSeries) put(file.name, file.data);
        }
      }

      Future<void> expectKept(String id, {bool live = true}) async {
        for (final device in [b, c]) {
          final event = await device.repository.findById(id);
          expect(event != null && !event.isDeleted, live, reason: device.name);
        }
      }

      final orders = <String, Future<void> Function()>{
        'B first, the old one earlier': () async {
          await b.complete('series', day(14));
          await b.sync();
          await oldCompletes();
        },
        'B first, the old one later': () async {
          await b.complete('series', day(14));
          await b.sync();
          await oldCompletes(at: later, withSeries: true);
        },
        'the old one first': () async {
          await oldCompletes(withSeries: true);
          await b.complete('series', day(14));
        },
      };
      for (final MapEntry(key: order, value: complete) in orders.entries) {
        for (final cFirst in [false, true]) {
          test('one completion stays, $order, C first: $cFirst', () async {
            await complete();
            await settle(cFirst ? [c, b] : [b, c]);
            await expectSettled([b, c], month, one);
            await expectKept(shared);
            await expectKept(legacy, live: false);

            // An old device that did not get the deletion yet writes its own.
            final deleted = drive.payload(eventDriveFile(legacy));
            await oldCompletes(at: order.endsWith('later') ? later : earlier);
            await settle([b, c]);
            await expectSettled([b, c], month, one);
            final restored = drive.payload(eventDriveFile(legacy));
            Object? deletedAt(Map<String, Object?> file) =>
                ((file['event'] ?? file['deletion']) as Map?)?['deletedAt'];
            expect(deletedAt(deleted), isNotNull);
            expect(deletedAt(restored), deletedAt(deleted));
          });
        }
      }

      test('two devices that both delete it keep the same one', () async {
        await b.complete('series', day(14));
        await settle([b, c]);
        await oldCompletes();
        // Neither upload arrives, so each decides on its own.
        drive.intercept = (request) =>
            request.method == 'PUT' ? http.Response(jsonEncode({}), 400) : null;
        for (final device in [b, c]) {
          await expectLater(device.sync(), throwsA(anything));
          expect(await device.shown(month), one);
          expect(await device.service.hasPendingChanges(), isTrue);
        }
        await expectKept(shared);
        drive.intercept = null;
        await settle([c, b]);
        await expectSettled([b, c], month, one);
        await expectKept(shared);
      });

      test('a half finished upload is repeated', () async {
        await oldCompletes(withSeries: true);
        await b.complete('series', day(14));
        drive.intercept = (request) =>
            request.method == 'POST' &&
                request.body.contains(eventDriveFile(shared))
            ? http.Response('', 400)
            : null;
        await expectLater(b.sync(), throwsA(anything));
        await c.sync();
        expect(await c.shown(month), one);
        drive.intercept = null;
        await settle([b, c]);
        await expectSettled([b, c], month, one);
        await expectKept(shared);
      });

      for (final at in [earlier, later]) {
        test('undoing the completion leaves one event, old one $at', () async {
          await c.sync();
          final occurrence = await b.occurrence('series', day(14));
          await b.commands.setCompleted(occurrence, true);
          await oldCompletes(at: at);
          await settle([b, c]);
          // The undo of the completion still has the occurrence.
          await b.commands.setCompleted(occurrence, false);
          await settle([b, c]);
          await expectSettled(
            [b, c],
            month,
            ['7 회의', '14 회의', '21 회의', '28 회의'],
          );
          await c.commands.setCompleted(await c.event(shared), true);
          await settle([b, c]);
          await expectSettled([b, c], month, one);
        });
      }

      test('the day completed again after it came back stays one', () async {
        await b.complete('series', day(14));
        await oldCompletes();
        await settle([b, c]);
        final base = await b.event('series');
        await b.commands.save(
          base.copyWith(
            recurrence: base.recurrence.copyWith(excludedDates: []),
          ),
        );
        await b.complete('series', day(14));
        await settle([b, c]);
        await expectSettled([b, c], month, one);
      });

      test('an undo still works after the kept one was changed', () async {
        final occurrence = await b.occurrence('series', day(14));
        await b.commands.setCompleted(occurrence, true);
        await oldCompletes(at: later);
        await settle([b, c]);
        await c.commands.save((await c.event(shared)).copyWith(memo: '자료'));
        await settle([c, b]);
        await b.commands.setCompleted(occurrence, false);
        final kept = await b.event(shared);
        expect((kept.completed, kept.memo), (false, '자료'));
      });

      final changes = <String, CalendarEvent Function(CalendarEvent)>{
        'title': (event) => event.copyWith(title: '회식'),
        'memo': (event) => event.copyWith(memo: '자료'),
        'location': (event) => event.copyWith(location: '회의실'),
        'end': (event) =>
            event.copyWith(endAt: event.endAt.add(const Duration(days: 1))),
        'color': (event) => event.copyWith(colorValue: 1),
        'category of the same name': (event) => event.copyWith(
          category: EventCategory(
            id: 'another',
            label: event.category.label,
            colorValue: event.category.colorValue,
          ),
        ),
        'reminder': (event) => event.copyWith(reminderMinutesBeforeList: [30]),
        'completion': (event) => event.copyWith(completed: false),
      };
      for (final MapEntry(key: name, value: change) in changes.entries) {
        test('both stay when the $name differs', () async {
          await b.complete('series', day(14));
          await oldCompletes(change: change);
          await settle([b, c]);
          await expectKept(shared);
          await expectKept(legacy);
        });
      }

      test('a change the old device made meanwhile is kept', () async {
        await b.complete('series', day(14));
        await oldCompletes();
        await settle([b, c]);
        await oldCompletes(
          change: (event) => event.copyWith(
            memo: '자료',
            updatedAt: earlier.add(const Duration(minutes: 1)),
          ),
        );
        await settle([b, c]);
        await expectKept(shared);
        await expectKept(legacy);
        expect((await b.event(legacy)).memo, '자료');
      });

      test('another series or another day is not touched', () async {
        await b.commands.save(series('other'));
        await b.complete('series', day(14));
        await oldCompletes(of: 'other');
        await oldCompletes(on: 21);
        await settle([b, c]);
        await expectKept(shared);
        await expectKept(legacyCompletionId('other', day(14)));
        await expectKept(legacyCompletionId('series', day(21)));
      });

      test('also when the new one has a later number', () async {
        final second = detachedOccurrenceId('series', day(14), number: 2);
        await b.repository.save(
          series('series').copyWith(
            id: shared,
            recurrence: const RecurrenceRule(),
            startAt: day(10),
            endAt: allDay ? day(11) : day(10).add(const Duration(hours: 1)),
          ),
        );
        await b.complete('series', day(14));
        await oldCompletes();
        await settle([b, c]);
        await expectSettled([b, c], month, [one[0], '10 회의', ...one.skip(1)]);
        await expectKept(second);
      });

      test('also when that completed and deleted the whole series', () async {
        await b.commands.save(series('short', until: day(7)));
        await settle([b, c]);
        await b.complete('short', day(7));
        await b.sync();
        await oldCompletes(of: 'short', on: 7);
        // Older versions reduce such a series to its deletion.
        put(eventDriveFile('short'), {
          'schemaVersion': 2,
          'type': 'eventDeletion',
          'deletion': {
            'id': 'short',
            'deletedAt': later.toUtc().toIso8601String(),
          },
        });
        await settle([b, c]);
        await expectKept(detachedOccurrenceId('short', day(7)));
        await expectKept(legacyCompletionId('short', day(7)), live: false);
      });

      test('no reminder is left for the deleted one', () async {
        await b.complete('series', day(14));
        await b.sync();
        await oldCompletes();
        final refreshes = b.widgetRefreshes;
        await b.sync();
        expect(b.notifications.scheduled, isNot(contains(legacy)));
        expect(b.notifications.cancelled, contains(legacy));
        expect(b.widgetRefreshes, greaterThan(refreshes));
        expect(await b.shown(month), one);
      });

      if (!allDay) {
        test('also when the old one was made in another time zone', () async {
          await b.complete('series', day(14));
          final there = legacyCompletionId(
            'series',
            day(14).subtract(const Duration(hours: 3, minutes: 30)),
          );
          await oldCompletes(id: there);
          await settle([b, c]);
          await expectSettled([b, c], month, one);
          await expectKept(there, live: false);
        });
      }
    });
  }
}
