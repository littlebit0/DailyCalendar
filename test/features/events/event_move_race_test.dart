import 'package:daily/core/di/app_providers.dart';
import 'package:daily/features/calendar/presentation/calendar_drop_handler.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';

/// #1348: a drop or a completion is applied to the event as it is stored when
/// the write happens, not to the copy taken before.
void main() {
  final day = DateTime(2027, 3, 17, 9);
  final target = DateTime(2027, 3, 19, 9);
  const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily, count: 5);

  CalendarEvent event({bool repeating = false}) => harnessEvent(
    'event',
    day,
    title: '운동',
    recurrence: repeating ? daily : const RecurrenceRule(),
  );

  /// What another device changed in the meantime.
  CalendarEvent edited(CalendarEvent stored) => stored.copyWith(
    title: '필라테스',
    memo: '매트 챙기기',
    completed: true,
    updatedAt: DateTime(2027, 1, 2),
  );
  CalendarEvent deleted(CalendarEvent stored) => stored.copyWith(
    deletedAt: DateTime(2027, 1, 2),
    updatedAt: DateTime(2027, 1, 2),
  );

  Future<(BuildContext, WidgetRef)> pumpHost(
    WidgetTester tester,
    EventCommandHarness harness,
  ) async {
    late BuildContext hostContext;
    late WidgetRef hostRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(harness.settings),
          eventRepositoryProvider.overrideWithValue(harness.repository),
          eventCommandServiceProvider.overrideWithValue(harness.commands),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                hostContext = context;
                hostRef = ref;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    return (hostContext, hostRef);
  }

  const notice = '일정이 바뀌었어요. 다시 확인해 주세요.';
  final drops = {
    'month': (BuildContext context, WidgetRef ref, CalendarEvent event) =>
        debugDropCalendarEventOnDate(context, ref, event, target),
    'timeline': (BuildContext context, WidgetRef ref, CalendarEvent event) =>
        debugDropCalendarEventAtTime(context, ref, event, target),
  };

  for (final MapEntry(key: view, value: drop) in drops.entries) {
    testWidgets('$view drop keeps what changed while dragging', (tester) async {
      final harness = await EventCommandHarness.create();
      await harness.repository.save(event());
      final (context, ref) = await pumpHost(tester, harness);
      final dragged = (await harness.repository.findById('event'))!;
      await harness.repository.save(edited(dragged));

      await drop(context, ref, dragged);
      await tester.pumpAndSettle();

      final saved = (await harness.repository.findById('event'))!;
      expect(saved.startAt, target);
      expect(saved.endAt, target.add(const Duration(hours: 1)));
      expect(saved.title, '필라테스');
      expect(saved.memo, '매트 챙기기');
      expect(saved.completed, isTrue);
      expect(saved.syncStatus, 'pending');
      expect(find.text(notice), findsNothing);
      // A day drop records the event's place; a time drop chooses no order.
      expect(
        ref
            .read(appSettingsProvider)
            .calendarManualEventOrders['2027-03-19']
            ?.eventKeys,
        view == 'month' ? ['event'] : isNull,
      );
    });

    for (final repeating in [false, true]) {
      testWidgets('$view drop of a ${repeating ? 'series' : 'single event'} '
          'deleted while dragging is cancelled', (tester) async {
        final harness = await EventCommandHarness.create();
        await harness.repository.save(event(repeating: repeating));
        final (context, ref) = await pumpHost(tester, harness);
        final dragged = await harness.occurrence('event', day);

        final done = drop(context, ref, dragged);
        if (repeating) {
          await tester.pumpAndSettle();
          await harness.repository.save(
            deleted((await harness.repository.findById('event'))!),
          );
          await tester.tap(find.text('전체 반복'));
        } else {
          await harness.repository.save(deleted(dragged));
        }
        await tester.pumpAndSettle();
        await done;

        final saved = (await harness.repository.findById('event'))!;
        expect(saved.isDeleted, isTrue);
        expect(saved.startAt, day);
        expect(find.text(notice), findsOneWidget);
        expect(
          ref.read(appSettingsProvider).calendarManualEventOrders,
          isEmpty,
        );
      });
    }
  }

  group('a change between the read and the write', () {
    late EventCommandHarness harness;
    late _RacingRepository repository;
    late EventCommandService commands;

    Future<void> prepare({required bool repeating}) async {
      harness = await EventCommandHarness.create();
      repository = _RacingRepository(harness.database);
      commands = EventCommandService(
        repository: repository,
        settingsRepository: harness.settings,
        notificationService: harness.notifications,
        syncService: harness.sync,
      );
      await repository.save(event(repeating: repeating));
    }

    void race(CalendarEvent Function(CalendarEvent stored) change) =>
        repository.beforeMerge = () async =>
            repository.save(change((await repository.findById('event'))!));

    test('survives a completion', () async {
      await prepare(repeating: false);
      race((stored) => edited(stored).copyWith(completed: false));
      await commands.setCompleted(event(), true);
      final saved = (await repository.findById('event'))!;
      expect(saved.completed, isTrue);
      expect(saved.title, '필라테스');
      expect(saved.memo, '매트 챙기기');
    });

    test('a completion does not bring back a deleted event', () async {
      await prepare(repeating: false);
      race(deleted);
      await expectLater(
        commands.setCompleted(event(), true),
        throwsA(isA<EventEditTargetGone>()),
      );
      final saved = (await repository.findById('event'))!;
      expect(saved.isDeleted, isTrue);
      expect(saved.completed, isFalse);
    });

    test('survives a series move', () async {
      await prepare(repeating: true);
      final dragged = await harness.occurrence('event', DateTime(2027, 3, 18));
      final excluded = DateTime(2027, 3, 20);
      race(
        (stored) => stored.copyWith(
          title: '필라테스',
          recurrence: stored.recurrence.copyWith(excludedDates: [excluded]),
        ),
      );
      await commands.moveRecurringSeries(
        occurrence: dragged,
        targetStart: DateTime(2027, 3, 19, 10),
      );
      final saved = (await repository.findById('event'))!;
      expect(saved.title, '필라테스');
      expect(saved.startAt, DateTime(2027, 3, 18, 10));
      expect(saved.recurrence.excludedDates, [DateTime(2027, 3, 21)]);
    });

    for (final (name, change) in [
      ('deleted', deleted),
      (
        'moved off that occurrence',
        (CalendarEvent stored) => stored.copyWith(
          startAt: stored.startAt.add(const Duration(minutes: 30)),
          endAt: stored.endAt.add(const Duration(minutes: 30)),
        ),
      ),
      (
        'no longer repeating',
        (CalendarEvent stored) =>
            stored.copyWith(recurrence: const RecurrenceRule()),
      ),
    ]) {
      test('a series $name meanwhile is not moved', () async {
        await prepare(repeating: true);
        final dragged = await harness.occurrence('event', day);
        late CalendarEvent other;
        race((stored) => other = change(stored));
        await expectLater(
          commands.moveRecurringSeries(
            occurrence: dragged,
            targetStart: target,
          ),
          throwsA(isA<EventEditTargetGone>()),
        );
        final saved = (await repository.findById('event'))!;
        expect(saved.startAt, other.startAt);
        expect(saved.isDeleted, other.isDeleted);
        expect(saved.recurrence.isRepeating, other.recurrence.isRepeating);
      });
    }
  });
}

/// Lets another write land after a command read the event and before its own
/// write starts.
class _RacingRepository extends DriftEventRepository {
  _RacingRepository(super.database);
  Future<void> Function()? beforeMerge;

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async {
    final write = beforeMerge;
    beforeMerge = null;
    await write?.call();
    return super.mergeRestoredEventsAtomically(remoteEvents, resolve: resolve);
  }
}
