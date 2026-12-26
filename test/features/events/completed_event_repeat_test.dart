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

/// #1440: making a completed event repeat keeps only its own day completed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime(2027, 1, 4, 9);
  DateTime week(int index, [int hour = 9]) =>
      DateTime(2027, 1, 4 + 7 * index, hour);
  const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);

  Future<EventCommandHarness> stored({bool completed = true}) async {
    final harness = await EventCommandHarness.create();
    await harness.repository.save(
      harnessEvent(
        'event',
        day,
        title: '운동',
      ).copyWith(completed: completed, reminderMinutesBeforeList: [10]),
    );
    return harness;
  }

  /// The save the details panel makes for a single event.
  Future<void> edit(
    EventCommandHarness harness, {
    required RecurrenceRule rule,
    DateTime? start,
    String title = '운동',
  }) async {
    final event = (await harness.repository.findById('event'))!;
    final draft = EventDraft(
      title: title,
      startAt: start ?? day,
      endAt: (start ?? day).add(const Duration(hours: 1)),
      reminderMinutesBeforeList: [10],
      recurrence: rule,
    );
    await harness.commands.save(draft.applyTo(event), editDraft: draft);
  }

  test('only the original day stays completed', () async {
    final harness = await stored();
    await edit(harness, rule: weekly, start: week(0, 18), title: '필라테스');

    expect(await harness.titlesOn(week(0)), ['필라테스*']);
    for (var index = 1; index < 5; index++) {
      expect(await harness.titlesOn(week(index)), ['필라테스']);
    }
    final series = (await harness.repository.findById('event'))!;
    expect(series.completed, isFalse);
    expect(harness.notifications.scheduled, ['event']);

    final done = (await harness.on(week(0))).single;
    expect(done.startAt, week(0, 18));
    expect(done.recurrence.isRepeating, isFalse);
    expect(harness.sync.upserts, unorderedEquals(['event', done.id]));

    // The completed day is an ordinary event that can be reopened, and the
    // next occurrence completes on its own.
    await harness.commands.setCompleted(done, false);
    await harness.commands.setCompleted(
      await harness.occurrence('event', week(1)),
      true,
    );
    expect(await harness.titlesOn(week(0)), ['필라테스']);
    expect(await harness.titlesOn(week(1)), ['필라테스*']);
    expect(await harness.titlesOn(week(2)), ['필라테스']);
  });

  test('repeating from another day leaves the done day as it was', () async {
    final harness = await stored();
    await edit(harness, rule: weekly, start: week(1, 18), title: '필라테스');
    expect(await harness.titlesOn(week(0)), ['운동*']);
    expect((await harness.on(week(0))).single.startAt, day);
    expect(await harness.titlesOn(week(1)), ['필라테스']);
    expect(await harness.titlesOn(week(2)), ['필라테스']);
  });

  test('a series from an earlier day skips the done day', () async {
    final harness = await stored();
    await edit(harness, rule: weekly, start: week(-1));
    expect(await harness.titlesOn(week(-1)), ['운동']);
    expect(await harness.titlesOn(week(0)), ['운동*']);
    expect(await harness.titlesOn(week(1)), ['운동']);
  });

  test('the done day counts as one of the repeats', () async {
    final harness = await stored();
    await edit(harness, rule: weekly.copyWith(count: 3));
    expect(await harness.titlesOn(week(0)), ['운동*']);
    expect(await harness.titlesOn(week(2)), ['운동']);
    expect(await harness.titlesOn(week(3)), isEmpty);
  });

  test('a series of that one day stays one completed event', () async {
    final harness = await stored();
    await edit(harness, rule: weekly.copyWith(count: 1));
    expect(await harness.titlesOn(week(0)), ['운동*']);
    expect(await harness.repository.search('운동'), hasLength(1));
  });

  test('a very long series is not expanded', () {
    final latest = harnessEvent('event', day).copyWith(completed: true);
    final split = splitCompletedDay(
      latest,
      latest.copyWith(
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          count: 1000000000,
        ),
      ),
    );
    expect(split, isNotNull);
  });

  test('two devices that chose other times keep one completed day', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final drive = FakeAppDataDrive();
    final a = await SyncDevice.create('A', drive);
    final b = await SyncDevice.create('B', drive);
    await a.commands.save(
      harnessEvent('event', day, title: '운동').copyWith(completed: true),
    );
    await settle([a, b]);
    for (final (device, hour) in [(a, 15), (b, 18)]) {
      final draft = EventDraft(
        title: '운동',
        startAt: week(0, hour),
        endAt: week(0, hour + 1),
        recurrence: weekly.copyWith(count: 3),
      );
      await device.commands.save(
        draft.applyTo(await device.event('event')),
        editDraft: draft,
      );
    }
    await settle([a, b]);
    await expectSettled([a, b], day, ['4 운동*', '11 운동', '18 운동']);
    expect((await a.occurrence('event', week(1))).startAt, week(1, 18));
  });

  test('an editor opened before the event repeated saves nothing', () async {
    final harness = await stored();
    final stale = (await harness.repository.findById('event'))!;
    await edit(harness, rule: weekly);
    final series = (await harness.repository.findById('event'))!;
    for (final rule in [const RecurrenceRule(), weekly]) {
      final draft = EventDraft(
        title: '필라테스',
        startAt: day,
        endAt: day.add(const Duration(hours: 1)),
        recurrence: rule,
      );
      await expectLater(
        harness.commands.save(draft.applyTo(stale), editDraft: draft),
        throwsA(isA<EventEditTargetGone>()),
      );
    }
    expect(await harness.titlesOn(week(0)), ['운동*']);
    expect(await harness.titlesOn(week(1)), ['운동']);
    final kept = (await harness.repository.findById('event'))!;
    expect(kept.recurrence.excludedDates, series.recurrence.excludedDates);
  });

  test('an open event repeats open, as one row', () async {
    final harness = await stored(completed: false);
    await edit(harness, rule: weekly);
    for (var index = 0; index < 3; index++) {
      expect(await harness.titlesOn(week(index)), ['운동']);
    }
    final series = (await harness.repository.findById('event'))!;
    expect(series.recurrence.excludedDates, isEmpty);
    expect(await harness.repository.search('운동'), hasLength(1));
  });

  test('a completed event that does not repeat stays completed', () async {
    final harness = await stored();
    await edit(harness, rule: const RecurrenceRule(), title: '필라테스');
    expect(await harness.titlesOn(week(0)), ['필라테스*']);
    expect(await harness.repository.search('필라테스'), hasLength(1));
  });

  test('editing every occurrence keeps the series completion', () async {
    final harness = await EventCommandHarness.create();
    await harness.repository.save(
      harnessEvent('series', day, recurrence: weekly).copyWith(completed: true),
    );
    final CalendarEvent occurrence = await harness.occurrence(
      'series',
      week(1),
    );
    await harness.commands.editRecurringOccurrence(
      occurrence: occurrence,
      draft: EventDraft(
        title: '새 제목',
        startAt: occurrence.startAt,
        endAt: occurrence.endAt,
        recurrence: occurrence.recurrence,
      ),
      scope: RecurringEditScope.all,
    );
    expect(await harness.titlesOn(week(0)), ['새 제목*']);
    expect(await harness.titlesOn(week(2)), ['새 제목*']);
  });
}
