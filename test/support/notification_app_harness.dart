import 'package:daily/app/daily_app.dart';
import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'university_regions_override.dart';

/// Runs the real [DailyApp] over in-memory events and records every reminder,
/// alarm and briefing call it makes, in order.
class NotificationAppHarness {
  NotificationAppHarness(
    Iterable<CalendarEvent> events, {
    this.signedIn = false,
  }) {
    for (final event in events) {
      repository.events[event.id] = event;
    }
  }

  /// Starts with a linked Google account and a sync that already finished.
  final bool signedIn;
  final repository = MemoryEventRepository();
  late final notifications = RecordingNotifications(calls);
  late final alarms = RecordingAlarms(calls);
  late final SettingsRepository settings;
  final calls = <String>[];

  /// Added to the device clock the calendar date is read from.
  var clockOffset = Duration.zero;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Map<String, Object> preferences = const {},
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'onboardingCompleted': true,
      'language': 'korean',
      ...preferences,
    });
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    if (signedIn) {
      await settings.saveGoogleAccount(const GoogleAccount(email: _email));
    }
    // Without an answer a widget refresh, and what waits for it, never ends.
    final widgets = CalendarWidgetChannelContract.channelNameFor(
      defaultTargetPlatform,
    );
    if (widgets != null) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        MethodChannel(widgets),
        (_) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(MethodChannel(widgets), null),
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settings),
          notificationServiceProvider.overrideWithValue(notifications),
          alarmServiceProvider.overrideWithValue(alarms),
          syncServiceProvider.overrideWithValue(_Sync()),
          eventRepositoryProvider.overrideWithValue(repository),
          calendarNowProvider.overrideWithValue(
            () => DateTime.now().add(clockOffset),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(_Auth(signedIn)),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(DailyApp)));
  }
}

CalendarEvent harnessEvent(
  String id, {
  DateTime? start,
  List<int> reminders = const [10],
  bool alarm = false,
}) {
  final now = DateTime.now();
  final at = start ?? DateTime(now.year, now.month, now.day + 1, 15);
  return CalendarEvent(
    id: id,
    title: id,
    startAt: at,
    endAt: at.add(const Duration(hours: 1)),
    allDay: false,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: at,
    updatedAt: at,
    reminderMinutesBeforeList: reminders,
    alarmEnabled: alarm,
  );
}

class RecordingNotifications
    implements NotificationService, NotificationPermissionRequester {
  RecordingNotifications(this.calls);

  final List<String> calls;

  /// Throws for the calls it is given, for example `schedule a`.
  bool Function(String call) fails = (_) => false;

  Future<void> _record(String call) async {
    calls.add(call);
    if (fails(call)) throw StateError('$call failed');
  }

  /// Whether the system dialog was needed and the user allowed it.
  var permissionGranted = false;

  @override
  Future<bool> requestPermission() async {
    await _record('permission');
    return permissionGranted;
  }

  @override
  Future<void> initialize() => _record('initialize');

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) => _record('schedule ${event.id}');

  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) => _record('cancel $eventId');

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) => _record('briefing $hour:$minute');

  @override
  Future<void> cancelMorningBriefing() => _record('briefing off');

  @override
  Future<int> pendingNotificationCount() async => 0;

  @override
  Future<String> permissionSummary() async => '';
}

class RecordingAlarms extends UnsupportedAlarmService
    implements ReconciliableAlarmService {
  RecordingAlarms(this.calls);

  final List<String> calls;
  var state = AlarmAuthorizationState.unsupported;

  @override
  Future<AlarmAuthorizationState> authorizationState() async => state;

  @override
  Future<AlarmAuthorizationState> requestAuthorization({
    bool openSettings = false,
  }) async {
    calls.add('alarm permission');
    return state = AlarmAuthorizationState.authorized;
  }

  @override
  Future<void> scheduleEventAlarm(CalendarEvent event) async =>
      calls.add('alarm ${event.id}');

  @override
  Future<void> reconcileEventAlarm(CalendarEvent event) async =>
      calls.add('reconcile alarm ${event.id}');
}

class MemoryEventRepository implements EventRepository {
  final events = <String, CalendarEvent>{};

  /// How often a Drive upload looked for changes to send.
  var pendingSyncReads = 0;

  @override
  Future<List<CalendarEvent>> allEventsForSync() async => [...events.values];

  @override
  Future<CalendarEvent?> findById(String id) async => events[id];

  @override
  Future<void> save(CalendarEvent event) async => events[event.id] = event;

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async => [
    for (final event in remoteEvents)
      EventRestoreMutation(
        previous: events[event.id],
        current: events[event.id] = resolve(events[event.id], event),
      ),
  ];

  @override
  Future<List<CalendarEvent>> pendingSyncEvents() async {
    pendingSyncReads++;
    return const [];
  }

  @override
  Future<List<CalendarEvent>> eventsInRange(DateTime from, DateTime to) async =>
      [
        for (final event in events.values)
          if (!event.isDeleted &&
              event.startAt.isBefore(to) &&
              event.endAt.isAfter(from))
            event,
      ];

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(DateTime from, DateTime to) =>
      Stream.fromFuture(eventsInRange(from, to));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Leaves the app for the background and comes back to it.
Future<void> leaveAndReturn(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
}

class _Sync implements SyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

const _email = 'tester@example.com';

class _Auth extends GoogleDriveAuthService {
  _Auth(this.signedIn);

  final bool signedIn;

  @override
  GoogleDriveAccount? get currentAccount =>
      signedIn ? const GoogleDriveAccount(email: _email) : null;

  @override
  Future<void> initialize() async {}

  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => currentAccount;

  @override
  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) async => signedIn ? const {} : null;
}
