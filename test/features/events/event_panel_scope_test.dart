import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/lms/lms_sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../support/event_command_harness.dart';
import '../../support/event_row_actions.dart';

/// #1544: what the detail panel really stores for each button and range.
void main() {
  setUpAll(() => initializeDateFormatting('ko'));
  const id = 'series';
  // Daily on the 17th to the 21st; the 19th was deleted before.
  final day = DateTime(2027, 3, 18, 9);
  final series = harnessEvent(
    id,
    DateTime(2027, 3, 17, 9),
    title: '운동',
    recurrence: RecurrenceRule(
      frequency: RecurrenceFrequency.daily,
      count: 5,
      excludedDates: [DateTime(2027, 3, 19)],
    ),
  );
  final single = harnessEvent('single', day, title: '회의');

  Future<EventCommandHarness> pump(
    WidgetTester tester,
    CalendarEvent stored, {
    bool detail = false,
    CalendarEvent? shown,
    EventCommandService Function(EventCommandHarness)? commands,
    Future<void> Function(EventCommandHarness)? prepare,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final harness = await EventCommandHarness.create();
    await prepare?.call(harness);
    await harness.repository.save(stored);
    final event = shown ?? await harness.occurrence(stored.id, day);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(harness.settings),
          eventRepositoryProvider.overrideWithValue(harness.repository),
          eventCommandServiceProvider.overrideWithValue(
            commands?.call(harness) ?? harness.commands,
          ),
          // The rows of the day; read-only ones are never in the database.
          eventsInRangeProvider.overrideWith(
            (ref, range) => Stream.value([event]),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: EventDetailsPanel(
              date: day,
              events: [event],
              initialEvent: detail ? event : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return harness;
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder button(String name, String eventId) =>
      find.byKey(ValueKey('event-$name-$eventId'));
  final confirmDelete = find.widgetWithText(FilledButton, '삭제');

  Future<void> retitle(
    WidgetTester tester,
    String eventId,
    String title, {
    Future<void> Function()? meanwhile,
  }) async {
    await tapEventAction(tester, 'edit', eventId);
    await tester.pumpAndSettle();
    final editor = find.byType(EventEditorDialog);
    await tester.enterText(
      find.descendant(of: editor, matching: find.byType(TextField)).first,
      title,
    );
    await meanwhile?.call();
    await tester.pumpAndSettle();
    await tap(
      tester,
      find.descendant(of: editor, matching: find.text('저장')).last,
    );
  }

  /// `date title` of every occurrence in March.
  Future<List<String>> march(EventCommandHarness harness) async => [
    for (final event in await harness.repository.eventsInRange(
      DateTime(2027, 3),
      DateTime(2027, 4),
    ))
      '${event.startAt.day} ${event.title}',
  ];

  group('delete', () {
    for (final event in [single, series]) {
      testWidgets('canceling it for ${event.id} writes nothing', (
        tester,
      ) async {
        final harness = await pump(tester, event);
        final before = await harness.repository.findById(event.id);
        await tapEventAction(tester, 'delete', event.id);
        await tester.pumpAndSettle();
        expect(find.text('일정 삭제'), findsOneWidget);
        await tap(tester, find.widgetWithText(TextButton, '취소'));
        final after = await harness.repository.findById(event.id);
        expect(after!.deletedAt, isNull);
        expect(after.updatedAt, before!.updatedAt);
        expect(harness.sync.deletes, isEmpty);
        expect(harness.sync.upserts, isEmpty);
      });
    }

    testWidgets('confirming deletes a single event', (tester) async {
      final harness = await pump(tester, single);
      await tapEventAction(tester, 'delete', 'single');
      await tester.pumpAndSettle();
      await tap(tester, confirmDelete);
      expect(await march(harness), isEmpty);
      expect(harness.sync.deletes, ['single']);
    });

    testWidgets('only this one adds its date to the earlier exclusions', (
      tester,
    ) async {
      final harness = await pump(tester, series);
      await tapEventAction(tester, 'delete', id);
      await tester.pumpAndSettle();
      await tap(tester, confirmDelete);
      await tap(tester, find.text('이 일정만'));
      final stored = (await harness.repository.findById(id))!;
      expect(stored.deletedAt, isNull);
      expect(stored.recurrence.excludedDates, [
        DateTime(2027, 3, 18),
        DateTime(2027, 3, 19),
      ]);
      expect(await march(harness), ['17 운동', '20 운동', '21 운동']);
      expect(harness.sync.deletes, isEmpty);
    });

    testWidgets('the whole series is one deletion', (tester) async {
      final harness = await pump(tester, series);
      await tapEventAction(tester, 'delete', id);
      await tester.pumpAndSettle();
      await tap(tester, confirmDelete);
      await tap(tester, find.text('전체 삭제'));
      expect(await march(harness), isEmpty);
      expect(harness.sync.deletes, [id]);
      expect(harness.sync.upserts, isEmpty);
    });
  });

  group('edit', () {
    for (final (scope, titles) in [
      ('이 일정만', ['17 운동', '18 수영', '20 운동', '21 운동']),
      ('이 일정과 이후 일정', ['17 운동', '18 수영', '20 수영', '21 수영']),
      ('전체 반복', ['17 수영', '18 수영', '20 수영', '21 수영']),
    ]) {
      testWidgets('$scope changes only its range', (tester) async {
        final harness = await pump(tester, series);
        await retitle(tester, id, '수영');
        await tap(tester, find.text(scope));
        expect(await march(harness), titles);
        expect(find.byType(SnackBar), findsNothing);
      });
    }

    testWidgets('a title edit keeps a category changed meanwhile', (
      tester,
    ) async {
      const moved = EventCategory(
        id: 'moved',
        label: '옮긴 분류',
        colorValue: 0xff112233,
      );
      late EventCommandHarness harness;
      harness = await pump(tester, single);
      await retitle(
        tester,
        'single',
        '새 회의',
        meanwhile: () => harness.repository.save(
          single.copyWith(category: moved, colorValue: moved.colorValue),
        ),
      );
      final stored = (await harness.repository.findById('single'))!;
      expect(stored.title, '새 회의');
      expect(stored.category.id, 'moved');
    });

    testWidgets(
      'a saved series edit reports a failed follow-up and keeps it to retry',
      (tester) async {
        var notices = 0;
        final harness = await pump(
          tester,
          series,
          commands: (harness) => EventCommandService(
            onFollowUpFailure: () => notices++,
            repository: harness.repository,
            settingsRepository: harness.settings,
            notificationService: _FailingNotifications(),
            syncService: harness.sync,
          ),
        );
        await retitle(tester, id, '수영');
        await tap(tester, find.text('전체 반복'));
        expect((await march(harness)).first, '17 수영');
        expect(notices, 1);
        expect(harness.settings.pendingEventFollowUps(), contains('series'));
      },
    );
  });

  testWidgets('a failed completion takes the mark back and says so', (
    tester,
  ) async {
    await pump(
      tester,
      single,
      detail: true,
      commands: (harness) => _FailingCompletion(harness),
    );
    final done = find.widgetWithText(FilledButton, '완료');
    expect(done, findsOneWidget);
    await tap(tester, done);
    expect(tester.widget<FilledButton>(done).onPressed, isNotNull);
    expect(find.text('처리하지 못했어요. 잠시 후 다시 시도해 주세요.'), findsOneWidget);
  });

  group('buttons', () {
    const email = 'student@example.com';
    final lms = LmsEventMetadata(
      schoolId: 'smu',
      ownerId: email,
      lmsUserId: '70001',
      courseId: '8001',
      courseTitle: '수업',
      activityType: 'assignment',
      activityId: '9001',
      sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=9001',
      dueAt: day,
    );
    final cases = [
      ('a plain event', single, true, true),
      ('a read-only event', single.copyWith(readOnly: true), false, false),
      (
        'an LMS event',
        single.copyWith(id: LmsSyncService.eventId(lms), lms: lms),
        true,
        false,
      ),
    ];
    for (final (name, event, canEdit, canDelete) in cases) {
      Matcher shown(bool value) => value ? findsOneWidget : findsNothing;
      void expectDetail() {
        final detail = find.byKey(
          const ValueKey('event-detail-content-scroll'),
        );
        expect(detail, findsOneWidget);
        expect(
          find.descendant(of: detail, matching: find.byTooltip('수정')),
          shown(canEdit),
        );
        expect(
          find.descendant(of: detail, matching: find.byTooltip('삭제')),
          shown(canDelete),
        );
      }

      Future<void> signIn(EventCommandHarness harness) =>
          harness.settings.saveGoogleAccount(const GoogleAccount(email: email));

      testWidgets('of $name in the list and its detail', (tester) async {
        await pump(tester, event, shown: event, prepare: signIn);
        expect(button('menu', event.id), shown(canEdit));
        if (canEdit) {
          await tap(tester, button('menu', event.id));
          expect(button('edit', event.id), findsOneWidget);
          expect(button('delete', event.id), shown(canDelete));
          await tester.tapAt(const Offset(4, 4));
          await tester.pumpAndSettle();
        }
        await tester.tap(button('open', event.id));
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        expectDetail();
      });

      testWidgets('of $name opened from quick view', (tester) async {
        await pump(tester, event, detail: true, shown: event, prepare: signIn);
        expectDetail();
      });
    }
  });
}

class _FailingNotifications extends RecordingNotifications {
  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async => throw StateError('no permission');

  @override
  Future<void> cancelEventReminder(
    String id, {
    List<int> reminderMinutesBeforeList = const [],
  }) async => throw StateError('no permission');
}

class _FailingCompletion extends EventCommandService {
  _FailingCompletion(EventCommandHarness harness)
    : super(
        repository: harness.repository,
        settingsRepository: harness.settings,
        notificationService: harness.notifications,
        syncService: harness.sync,
      );

  @override
  Future<CalendarEvent> setCompleted(
    CalendarEvent event,
    bool completed,
  ) async => throw StateError('disk full');
}
