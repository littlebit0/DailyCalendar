import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

/// #1504: an occurrence that daylight saving shows an hour later must not move
/// the series when its time was left alone. CI also runs this file in
/// America/New_York, where 2027-03-14 has no 02:30 and shows 03:30.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The shown time of the 14th follows the zone the test runs in.
  DateTime at(int day, [int hour = 2]) => DateTime(2027, 3, day, hour, 30);
  final hasGap = at(14).hour != 2;

  Future<EventCommandHarness> series({RecurrenceRule? rule}) async {
    final h = await EventCommandHarness.create();
    await h.repository.save(
      harnessEvent(
        'series',
        at(12),
        title: '운동',
        recurrence:
            rule ??
            const RecurrenceRule(
              frequency: RecurrenceFrequency.daily,
              count: 5,
            ),
      ),
    );
    return h;
  }

  Future<List<DateTime>> starts(EventCommandHarness h) async => [
    for (final event in await h.repository.eventsInRange(
      DateTime(2027, 3),
      DateTime(2027, 4),
    ))
      event.startAt,
  ]..sort();

  Future<RecurringMoveResult> edit(
    EventCommandHarness h,
    CalendarEvent occurrence,
    RecurringEditScope scope, {
    DateTime? start,
    RecurrenceRule? rule,
  }) => h.commands.editRecurringOccurrence(
    occurrence: occurrence,
    draft: EventDraft(
      title: '병원',
      startAt: start ?? occurrence.startAt,
      endAt: (start ?? occurrence.startAt).add(const Duration(hours: 1)),
      recurrence: rule ?? occurrence.recurrence,
      recurrenceCountChanged: rule != null,
    ),
    scope: scope,
  );

  final days = [for (var day = 12; day <= 16; day++) at(day)];

  for (final scope in [RecurringEditScope.all, RecurringEditScope.future]) {
    for (final day in [13, 14]) {
      test(
        'a title edit on the ${day}th keeps every time: ${scope.name}',
        () async {
          final h = await series();
          final occurrence = await h.occurrence('series', at(day));
          final saved = await edit(h, occurrence, scope);
          expect(await starts(h), days);
          for (final start in days) {
            expect(await h.titlesOn(start), [
              scope == RecurringEditScope.all || !start.isBefore(at(day))
                  ? '병원'
                  : '운동',
            ]);
          }
          final split =
              scope == RecurringEditScope.future && day == 14 && hasGap;
          expect(saved.event.recurrence.isRepeating, !split);
          // Running the same change again adds nothing.
          if (scope == RecurringEditScope.future) {
            expect((await edit(h, occurrence, scope)).event.id, saved.event.id);
            expect(await starts(h), days);
          }
          expect(h.settings.pendingEventFollowUps(), isEmpty);
        },
      );
    }

    test('a changed time is used: ${scope.name}', () async {
      final h = await series();
      await edit(
        h,
        await h.occurrence('series', at(14)),
        scope,
        start: at(14, 5),
      );
      expect(await starts(h), [
        for (var day = 12; day <= 16; day++)
          at(day, scope == RecurringEditScope.all || day >= 14 ? 5 : 2),
      ]);
    });
  }

  test('a drag to another day keeps the time of the series', () async {
    for (final scope in RecurringMoveScope.values) {
      if (scope == RecurringMoveScope.onlyThis) continue;
      final h = await series();
      final occurrence = await h.occurrence('series', at(14));
      final target = DateTime(
        2027,
        3,
        20,
        occurrence.startAt.hour,
        occurrence.startAt.minute,
      );
      await h.commands.moveRecurringOccurrence(
        occurrence: occurrence,
        targetStart: target,
        scope: scope,
      );
      expect(await starts(h), [at(12), at(13), at(20), at(21), at(22)]);
    }
    final h = await series();
    final occurrence = await h.occurrence('series', at(14));
    await h.commands.moveRecurringSeries(
      occurrence: occurrence,
      targetStart: DateTime(
        2027,
        3,
        15,
        occurrence.startAt.hour,
        occurrence.startAt.minute,
      ),
    );
    expect(await starts(h), [for (var day = 13; day <= 17; day++) at(day)]);
  });

  test('the split keeps exclusions, the end and a changed rule', () async {
    var h = await series(
      rule: RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        until: DateTime(2027, 3, 17),
        excludedDates: [DateTime(2027, 3, 15)],
      ),
    );
    await edit(
      h,
      await h.occurrence('series', at(14)),
      RecurringEditScope.future,
    );
    expect(await starts(h), [at(12), at(13), at(14), at(16), at(17)]);

    h = await series();
    await edit(
      h,
      await h.occurrence('series', at(14)),
      RecurringEditScope.future,
      rule: const RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        interval: 2,
        count: 3,
      ),
    );
    expect(await starts(h), [at(12), at(13), at(14), at(16), at(18)]);

    // Nothing follows the last occurrence.
    h = await series(
      rule: const RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        count: 3,
      ),
    );
    await edit(
      h,
      await h.occurrence('series', at(14)),
      RecurringEditScope.future,
    );
    expect(await starts(h), [at(12), at(13), at(14)]);
  });

  for (final (aFirst, aSyncsFirst, changedLater) in [
    (true, true, false),
    (true, false, false),
    (false, true, false),
    (false, false, false),
    (true, true, true),
  ]) {
    test("'이 일정과 이후 일정' on one device and '이 일정만' on another show no day twice, "
        'A first: $aFirst, A syncs first: $aSyncsFirst, '
        'split day changed later: $changedLater', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final drive = FakeAppDataDrive();
      final a = await SyncDevice.create('A', drive);
      final b = await SyncDevice.create('B', drive);
      await a.commands.save(
        harnessEvent(
          'series',
          at(12),
          title: '운동',
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.daily,
            count: 5,
          ),
        ),
      );
      await settle([a, b]);
      Future<void> change(
        SyncDevice device,
        String title,
        RecurringEditScope scope,
      ) async {
        final occurrence = await device.occurrence('series', at(14));
        await device.commands.editRecurringOccurrence(
          occurrence: occurrence,
          draft: EventDraft(
            title: title,
            startAt: occurrence.startAt,
            endAt: occurrence.endAt,
            recurrence: occurrence.recurrence,
          ),
          scope: scope,
        );
      }

      Future<void> future() => change(a, '병원', RecurringEditScope.future);
      Future<void> only() => change(b, '휴식', RecurringEditScope.onlyThis);
      await (aFirst ? future() : only());
      await (aFirst ? only() : future());
      final split = (await a.repository.allEventsForSync())
          .where((event) => event.title == '병원' && event.startAt == at(14))
          .where((event) => !event.recurrence.isRepeating)
          .firstOrNull;
      expect(split != null, hasGap);
      if (changedLater && split != null) {
        await a.commands.save(split.copyWith(title: '검진'));
      }
      await settle(aSyncsFirst ? [a, b] : [b, a]);
      await expectSettled(
        [a, b],
        DateTime(2027, 3),
        aFirst
            ? [
                '12 운동',
                '13 운동',
                // A change made after the other device's stays as its own event.
                if (changedLater && hasGap) '14 검진',
                '14 휴식',
                '15 운동',
                '16 운동',
              ]
            : ['12 운동', '13 운동', '14 병원', '15 병원', '16 병원'],
      );
    });
  }
}
