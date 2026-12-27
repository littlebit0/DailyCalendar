import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/calendar/presentation/calendar_drop_handler.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../support/calendar_page_host.dart';

const _saveFailure = '일정을 저장하지 못했어요. 입력한 내용은 그대로 있으니 다시 저장해 주세요.';
const _deleteFailure = '일정을 삭제하지 못했어요. 다시 시도해 주세요.';
const _moveFailure = '일정을 옮기지 못했어요. 다시 시도해 주세요.';

/// Stands for a full disk: every write fails while [failing].
class _Events extends Fake implements EventRepository {
  _Events(Iterable<CalendarEvent> events)
    : stored = {for (final event in events) event.id: event};

  final Map<String, CalendarEvent> stored;
  var failing = true;

  void _write() {
    if (failing) throw Exception('database or disk is full');
  }

  @override
  Future<List<CalendarEvent>> allEventsForSync() async => [...stored.values];

  @override
  Future<List<CalendarEvent>> eventsInRange(DateTime start, DateTime end) =>
      allEventsForSync();

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime start,
    DateTime end,
  ) => Stream.fromFuture(allEventsForSync());

  @override
  Future<CalendarEvent?> findById(String id) async => stored[id];

  @override
  Future<void> save(CalendarEvent event) async {
    _write();
    stored[event.id] = event;
  }

  @override
  Future<void> delete(String eventId, {void Function()? beforeWrite}) async {
    beforeWrite?.call();
    _write();
    stored.remove(eventId);
  }

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async {
    _write();
    return [
      for (final incoming in remoteEvents)
        EventRestoreMutation(
          previous: stored[incoming.id],
          current: stored[incoming.id] = resolve(stored[incoming.id], incoming),
        ),
    ];
  }
}

class _Notifications extends Fake implements NotificationService {
  var failing = false;

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {
    if (failing) throw StateError('notification service unavailable');
  }

  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {}

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}
}

class _Sync extends Fake implements SyncService {
  @override
  Future<void> queueEventUpsert(CalendarEvent event) async {}

  @override
  Future<void> queueEventDelete(String eventId) async {}

  @override
  Future<void> queueSettingsBackup() async {}
}

/// The follow-up of a change is journaled before its write.
class _Settings extends SettingsRepository {
  _Settings({required super.preferences, required this.journalFails});

  final bool journalFails;

  @override
  Future<void> stageEventFollowUp(
    String id,
    String token,
    List<int> reminders,
  ) => journalFails
      ? Future.error(StateError('journal not saved'))
      : super.stageEventFollowUp(id, token, reminders);
}

final _day = DateTime(2026, 7, 6, 9);

CalendarEvent _event({RecurrenceRule recurrence = const RecurrenceRule()}) =>
    CalendarEvent(
      id: 'meeting',
      title: '회의',
      startAt: _day,
      endAt: _day.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 7),
      updatedAt: DateTime(2026, 7),
      recurrence: recurrence,
    );

Future<({_Events events, _Notifications notifications})> _pump(
  WidgetTester tester, {
  CalendarEvent? event,
  Widget? page,
  bool journalFails = false,
}) async {
  final events = _Events([?event]);
  final notifications = _Notifications();
  late SettingsRepository settings;
  await pumpCalendarPage(
    tester,
    size: const Size(500, 1000),
    settingsRepository: (preferences) => settings = _Settings(
      preferences: preferences,
      journalFails: journalFails,
    ),
    repository: events,
    overrides: [
      syncServiceProvider.overrideWithValue(_Sync()),
      eventCommandServiceProvider.overrideWith(
        (_) => EventCommandService(
          repository: events,
          settingsRepository: settings,
          notificationService: notifications,
          syncService: _Sync(),
        ),
      ),
    ],
    page:
        page ??
        Scaffold(
          body: EventDetailsPanel(date: _day, events: [?event]),
        ),
  );
  return (events: events, notifications: notifications);
}

Future<void> _openDetails(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('event-open-meeting')));
  await tester.pump(kDoubleTapTimeout);
  await tester.pumpAndSettle();
}

Finder _titleField(String text) => find.widgetWithText(TextField, text);

void main() {
  setUpAll(() => initializeDateFormatting('ko'));

  testWidgets('a new event that could not be saved can be saved again once', (
    tester,
  ) async {
    final (:events, :notifications) = await _pump(tester);
    await tester.tap(find.byIcon(Icons.add).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '치과');
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();

    expect(find.text(_saveFailure), findsOneWidget);
    expect(find.byType(EventEditorDialog), findsOneWidget);
    expect(_titleField('치과'), findsOneWidget);
    expect(find.textContaining('disk is full'), findsNothing);
    expect(events.stored, isEmpty);
    expect(tester.takeException(), isNull);

    // The write works again but the reminder does not: the event is stored,
    // so the editor must not come back and add another one.
    events.failing = false;
    notifications.failing = true;
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();
    expect(find.byType(EventEditorDialog), findsNothing);
    expect(events.stored.values.map((event) => event.title), ['치과']);
  });

  testWidgets('a failed edit keeps the event and what was entered', (
    tester,
  ) async {
    final (:events, notifications: _) = await _pump(tester, event: _event());
    await _openDetails(tester);
    await tester.tap(find.text('수정'));
    await tester.pumpAndSettle();
    await tester.enterText(_titleField('회의'), '회의실 변경');
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();

    expect(find.text(_saveFailure), findsOneWidget);
    expect(_titleField('회의실 변경'), findsOneWidget);
    expect(events.stored['meeting']!.title, '회의');
    expect(tester.takeException(), isNull);

    events.failing = false;
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();
    expect(find.byType(EventEditorDialog), findsNothing);
    expect(events.stored.values.map((event) => event.title), ['회의실 변경']);
  });

  testWidgets('closing the editor after a failed save asks first', (
    tester,
  ) async {
    await _pump(tester, event: _event());
    await _openDetails(tester);
    await tester.tap(find.text('수정'));
    await tester.pumpAndSettle();
    await tester.enterText(_titleField('회의'), '회의실 변경');
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();
    expect(find.text(_saveFailure), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('입력한 내용을 버릴까요?'), findsOneWidget);
    await tester.tap(find.text('계속 편집'));
    await tester.pumpAndSettle();
    expect(_titleField('회의실 변경'), findsOneWidget);
  });

  for (final scope in ['이 일정만', '이 일정과 이후 일정', '전체 반복']) {
    testWidgets('a repeating edit that could not be journaled keeps what was '
        'entered: $scope', (tester) async {
      final series = _event(
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      );
      final (:events, notifications: _) = await _pump(
        tester,
        event: series,
        journalFails: true,
      );
      events.failing = false;
      await _openDetails(tester);
      await tester.tap(find.text('수정'));
      await tester.pumpAndSettle();
      await tester.enterText(_titleField('회의'), '회의실 변경');
      await tester.tap(find.widgetWithText(FilledButton, '저장'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(scope));
      await tester.pumpAndSettle();

      expect(find.text(_saveFailure), findsOneWidget);
      expect(_titleField('회의실 변경'), findsOneWidget);
      expect(events.stored['meeting']!.title, '회의');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a failed delete says so and keeps the event', (tester) async {
    final (:events, notifications: _) = await _pump(tester, event: _event());
    await _openDetails(tester);
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pumpAndSettle();

    expect(find.text(_deleteFailure), findsOneWidget);
    expect(events.stored, contains('meeting'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed series delete says so and keeps the event', (
    tester,
  ) async {
    final series = _event(
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
    );
    final (:events, notifications: _) = await _pump(tester, event: series);
    await _openDetails(tester);
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('전체 삭제'));
    await tester.pumpAndSettle();

    expect(find.text(_deleteFailure), findsOneWidget);
    expect(events.stored, contains('meeting'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed move says so and leaves the event where it was', (
    tester,
  ) async {
    late BuildContext hostContext;
    late WidgetRef hostRef;
    final event = _event();
    final (:events, notifications: _) = await _pump(
      tester,
      event: event,
      page: Scaffold(
        body: Consumer(
          builder: (context, ref, _) {
            hostContext = context;
            hostRef = ref;
            return const SizedBox();
          },
        ),
      ),
    );
    await debugDropCalendarEventOnDate(
      hostContext,
      hostRef,
      event,
      DateTime(2026, 7, 8),
    );
    await tester.pumpAndSettle();
    expect(find.text(_moveFailure), findsOneWidget);
    expect(events.stored['meeting']!.startAt, _day);
    expect(tester.takeException(), isNull);
  });
}
