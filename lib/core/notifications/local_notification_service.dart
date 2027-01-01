import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_repository.dart';
import '../calendar/calendar_period_label.dart';
import '../settings/app_settings.dart';
import '../calendar/calendar_event_movement.dart';
import '../localization/app_localizations.dart';
import '../platform/windows_build_identity.dart';
import '../settings/settings_repository.dart';
import '../time/korea_time.dart';
import 'briefing_inbox.dart';
import 'notification_service.dart';
import 'linux_notification_scheduler.dart';
import 'morning_briefing_body.dart';
import 'reminder_delivery_plan.dart';
import 'schedule_digest.dart';

@immutable
class WindowsNotificationIdentity {
  const WindowsNotificationIdentity({
    required this.appName,
    required this.appUserModelId,
    required this.guid,
  });

  final String appName;
  final String appUserModelId;
  final String guid;
}

const windowsProductionNotificationIdentity = WindowsNotificationIdentity(
  appName: 'DailyCalendar',
  appUserModelId: 'Personal.Daily.Calendar',
  guid: '4c124e1f-e041-4f68-aa1e-9ee8ec1a4fb7',
);

const windowsTestNotificationIdentity = WindowsNotificationIdentity(
  appName: 'DailyCalendar Test',
  appUserModelId: 'Personal.Daily.Calendar.Test',
  guid: '0734c50a-0934-4e91-ad45-58f8d2ea41d5',
);

/// [hour]:[minute] on the calendar day [days] after [day].
///
/// Adding `Duration(days:)` instead would land an hour off once the span
/// crosses a daylight-saving change.
@visibleForTesting
DateTime wallClockOnDay(DateTime day, int days, int hour, int minute) =>
    DateTime(day.year, day.month, day.day + days, hour, minute);

@visibleForTesting
WindowsNotificationIdentity windowsNotificationIdentityForBuild({
  required bool isTestEdition,
}) {
  return isTestEdition
      ? windowsTestNotificationIdentity
      : windowsProductionNotificationIdentity;
}

const _reconciliationKey = #dailyNotificationReconciliation;

/// Runs [body] as one reminder reconciliation (for example rescheduling every
/// event at app start).
///
/// Every [LocalNotificationService] call made inside shares one snapshot of the
/// event list, the reminder settings, the current time and the iOS pending
/// request plan, so the app-wide limit is planned once per batch instead of
/// twice per event. A call from outside the scope (an edit, a sync restore, an
/// account reset), another batch starting, a changed reminder setting or an old
/// snapshot makes the next call inside take a fresh one.
Future<T> runNotificationReconciliation<T>(Future<T> Function() body) =>
    Zone.current[_reconciliationKey] != null
    ? body()
    : runZoned(
        () => runLinuxReminderBatch(body),
        zoneValues: {_reconciliationKey: <Object, _ReminderSnapshot>{}},
      );

class _ReminderSnapshot {
  _ReminderSnapshot(this.revision, this.settingsKey, this.now);

  final int revision;
  final String settingsKey;
  final DateTime now;
  List<CalendarEvent>? events;

  /// Old integer id -> positions in [events] of the events that used it.
  Map<int, List<int>>? legacyOwners;
  _PendingPlan? plan;

  /// Whether requests outside [plan] were already cancelled; nothing in this
  /// snapshot schedules past it again, so trimming once is enough.
  var trimmed = false;
}

/// The soonest requests that fit the app-wide pending limit.
class _PendingPlan {
  _PendingPlan({
    required this.scheduled,
    required this.deferred,
    required this.slots,
  });

  /// Notification id keys to keep pending, at most the limit.
  final Set<String> scheduled;

  /// Keys left unscheduled for now; a later reconciliation fills them in.
  final Set<String> deferred;

  /// Occurrence slots per repeating `<id>:reminder:<min>` key.
  final Map<String, int> slots;
}

class LocalNotificationService
    implements
        NotificationService,
        NotificationPermissionRequester,
        SemesterReminderScheduler {
  LocalNotificationService({
    required SettingsRepository settingsRepository,
    required EventRepository eventRepository,
    FlutterLocalNotificationsPlugin? plugin,
    ScheduleDigestService? digest,
    @visibleForTesting LinuxNotificationScheduler? linuxScheduler,
    @visibleForTesting int? pendingRequestLimit,
    @visibleForTesting DateTime Function()? now,
  }) : _settingsRepository = settingsRepository,
       _eventRepository = eventRepository,
       _digest = digest,
       _linuxScheduler = linuxScheduler ?? LinuxNotificationScheduler(),
       _pendingRequestLimit = pendingRequestLimit,
       _now = now ?? DateTime.now,
       _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final int? _pendingRequestLimit;
  final DateTime Function() _now;

  /// The app-wide pending request cap: iOS's 64, or a test override.
  int? get _pendingLimit {
    final limit =
        _pendingRequestLimit ??
        (defaultTargetPlatform == TargetPlatform.iOS ? _iosPendingLimit : null);
    // Months away, the semester reminders would be the first ones iOS drops.
    return limit == null
        ? null
        : limit -
              (_settingsRepository
                      .pendingNotificationTargets(_now())[_semesterTarget]
                      ?.length ??
                  0);
  }

  static const _briefingId = 800000;
  static const _briefingScheduleDays = 14;

  /// The briefings whose text is asked from the digest server.
  static const _digestDays = 3;
  static const _androidChannelId = 'daily_reminders';
  static const _androidChannelName = 'Daily reminders';
  static const _androidChannelDescription =
      'Calendar reminders and daily briefing';
  static const _nativeNotificationChannel = MethodChannel(
    'daily/native_notifications',
  );
  static const _dueReminderGrace = Duration(minutes: 2);
  static const _commonReminderMinutes = [0, 5, 10, 15, 30, 60, 1440];
  static const _commonDdayOffsets = [
    -365,
    -180,
    -90,
    -60,
    -30,
    -14,
    -7,
    -3,
    -1,
    0,
  ];

  final SettingsRepository _settingsRepository;
  final EventRepository _eventRepository;

  /// Writes the briefing text; null in builds without a digest server.
  final ScheduleDigestService? _digest;

  /// Keeps what the briefings said; null in builds without a digest server.
  late final BriefingInbox? _inbox = _settingsRepository.digestAvailable
      ? _settingsRepository.briefingInbox
      : null;
  final FlutterLocalNotificationsPlugin _plugin;
  final LinuxNotificationScheduler _linuxScheduler;
  var _prepared = false;
  var _initialized = false;

  /// Bumped by every call from outside a reconciliation and by a batch that has
  /// no snapshot yet, so a batch running alongside an edit, a restore or another
  /// batch does not keep a stale snapshot and overfill the pending limit.
  var _revision = 0;

  /// False recomputes everything per step as before; tests compare both.
  @visibleForTesting
  var shareReconciliationSnapshot = true;

  static const _snapshotMaxAge = Duration(minutes: 1);

  Future<T> _reconcile<T>(Future<T> Function() action) {
    final scope = Zone.current[_reconciliationKey] as Map?;
    if (scope?[this] == null) _revision++;
    return runNotificationReconciliation(action);
  }

  _ReminderSnapshot _snapshot(AppSettings settings) {
    final scope =
        Zone.current[_reconciliationKey] as Map<Object, _ReminderSnapshot>?;
    final settingsKey =
        '${settings.morningBriefingEnabled}|'
        '${settings.morningBriefingHour}:${settings.morningBriefingMinute}|'
        '${settings.eveningBriefingEnabled}|'
        '${settings.eveningBriefingHour}:${settings.eveningBriefingMinute}|'
        '${settings.allDayReminderHour}:${settings.allDayReminderMinute}|'
        '${settings.dDayReminderOffsets}|'
        '${settings.defaultReminderMinutesList}';
    final now = _now();
    final current = scope?[this];
    if (shareReconciliationSnapshot &&
        current != null &&
        current.revision == _revision &&
        current.settingsKey == settingsKey &&
        now.difference(current.now) < _snapshotMaxAge) {
      return current;
    }
    final fresh = _ReminderSnapshot(_revision, settingsKey, now);
    if (shareReconciliationSnapshot && scope != null) scope[this] = fresh;
    return fresh;
  }

  Future<List<CalendarEvent>> _events(_ReminderSnapshot snapshot) async =>
      snapshot.events ??= await _eventRepository.allEventsForSync();

  /// What cancelling needs. Never asks for a permission.
  Future<void> _prepare() async {
    if (_prepared) return;
    tz_data.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation(KoreaTime.timeZoneName));
    if (_usesNativeMacNotifications) {
      if (_inbox != null) await _listenForMacTaps();
      _prepared = true;
      return;
    }

    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    final windowsIdentity = windowsNotificationIdentityForBuild(
      isTestEdition: isWindowsTestEdition,
    );
    final windows = WindowsInitializationSettings(
      appName: windowsIdentity.appName,
      appUserModelId: windowsIdentity.appUserModelId,
      guid: windowsIdentity.guid,
    );
    final settings = InitializationSettings(
      android: android,
      iOS: darwin,
      macOS: darwin,
      windows: windows,
      linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
    );
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: _inbox == null
          ? null
          : (response) => _briefingTapped(response.payload),
    );
    _prepared = true;
    if (_inbox != null) await _readLaunchTap();
  }

  /// The tap that started the app, which the callback above does not get.
  Future<void> _readLaunchTap() async {
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        _briefingTapped(launch!.notificationResponse?.payload);
      }
    } on Object {
      // Linux has no launch details, and reminders must work without them.
    }
  }

  Future<void> _listenForMacTaps() async {
    _nativeNotificationChannel.setMethodCallHandler((call) async {
      if (call.method == 'tapped') await _takeMacTap();
    });
    await _takeMacTap();
  }

  Future<void> _takeMacTap() async {
    try {
      _briefingTapped(
        await _nativeNotificationChannel.invokeMethod<String>('takeTapped'),
      );
    } on Object {
      // Reminders must work without it.
    }
  }

  void _briefingTapped(String? payload) {
    final parts = payload?.split(':') ?? const [];
    if (parts.length != 3 ||
        !const {_morningPayload, _eveningPayload}.contains(parts.first)) {
      return;
    }
    final at = int.tryParse(parts[1]);
    final id = int.tryParse(parts[2]);
    if (at == null || id == null) return;
    _inbox?.tapped.value = (
      id: id,
      at: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }

  @override
  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    await _prepare();
    if (_usesLinuxNotifications) {
      await _linuxScheduler.initialize();
    }
    _initialized = true;
  }

  /// Android's exact alarm screen is not opened here: a reminder still comes
  /// without it, and turning an event alarm on asks for it.
  @override
  Future<bool> requestPermission({
    Duration checkTimeout = const Duration(seconds: 15),
  }) async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    Future<bool?> allowed() async {
      await _prepare();
      if (_usesNativeMacNotifications) {
        final permissions = await _nativeNotificationChannel
            .invokeMapMethod<String, Object?>('checkPermissions');
        return permissions?['isEnabled'] == true;
      }
      if (android != null) return android.areNotificationsEnabled();
      return ios == null ? null : (await ios.checkPermissions())?.isEnabled;
    }

    // Windows and Linux have no permission to ask for.
    if (await allowed().timeout(checkTimeout) != false) return false;
    // No limit from here: the user may take as long as they like to answer.
    final granted = _usesNativeMacNotifications
        ? await _nativeNotificationChannel.invokeMethod<bool>('initialize')
        : await (android?.requestNotificationsPermission() ??
              ios?.requestPermissions(alert: true, badge: true, sound: true));
    return granted ?? false;
  }

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) => _reconcile(
    () => _scheduleEventReminder(event, allowImmediate: allowImmediate),
  );

  Future<void> _scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
    bool retireLegacy = true,
  }) async {
    await initialize();
    if (event.deletedAt != null ||
        event.completed ||
        event.systemEvent ||
        event.readOnly) {
      return;
    }

    final settings = _settingsRepository.load();
    final snapshot = _snapshot(settings);
    final l10n = _localizations(settings);
    final reminderMinutesList = effectiveReminderMinutes(
      event,
      settings,
      now: _now(),
    );
    final title = l10n.eventTitle(event.title, holiday: event.holiday);
    final base = _baseReminderTime(event, settings);
    var deliveredImmediateReminder = false;
    // Free what no longer fits before adding this event's requests: iOS drops
    // a request made while its queue is full.
    final pendingPlan = await _trimToPendingPlan(snapshot, settings);
    for (final reminderMinutes in reminderMinutesList) {
      if (event.recurrence.isRepeating) {
        deliveredImmediateReminder = await _scheduleRepeatingReminders(
          event,
          reminderMinutes,
          reminders: reminderMinutesList,
          title: title,
          settings: settings,
          l10n: l10n,
          allowImmediate: allowImmediate,
          deliveredImmediateReminder: deliveredImmediateReminder,
          pendingPlan: pendingPlan,
        );
        continue;
      }
      final reminderAt = base.subtract(Duration(minutes: reminderMinutes));
      final plan = resolveReminderDeliveryPlan(
        reminderAt: reminderAt,
        fallbackAt: base,
        eventEndAt: event.endAt,
        now: _now(),
        // One that already came is not shown again after an edit (#1502).
        allowImmediate: allowImmediate && !_fired(event, reminderAt),
        dueGrace: _dueReminderGrace,
        fallbackAllowed: () =>
            _movesToStart(event, reminderMinutes, reminderMinutesList, base),
      );
      // Nothing to send, so no id to cancel at every later start either.
      if (plan.type == ReminderDeliveryType.none) continue;
      final key = '${event.id}:reminder:$reminderMinutes';
      if (plan.type == ReminderDeliveryType.immediate) {
        if (deliveredImmediateReminder) {
          // The one just sent covers this one too.
          await _recordTarget(
            await _settingsRepository.notificationId(key),
            event.id,
            plan.deliverAt!,
            _keepUntil(event, base),
          );
          continue;
        }
        deliveredImmediateReminder = true;
      }
      if (plan.type == ReminderDeliveryType.scheduled &&
          pendingPlan?.scheduled.contains(key) == false) {
        // Too far out to fit the limit; a later reconciliation schedules it.
        continue;
      }
      await _deliverPlan(
        id: await _settingsRepository.notificationId(key),
        title: title,
        body: plan.type == ReminderDeliveryType.immediate
            ? _immediateBody(event, l10n)
            : reminderMinutes == 0 || plan.deliverAt == base
            ? l10n.text('일정이 시작돼요.')
            : l10n.text(
                '일정 시작 {time}이에요.',
                args: {'time': _minutesLabel(reminderMinutes, l10n)},
              ),
        plan: plan,
        payload: '${event.id}:reminder:$reminderMinutes',
        target: event.id,
        keepUntil: _keepUntil(event, base),
      );
    }

    for (final offset
        in event.showDday ? settings.dDayReminderOffsets.toSet() : <int>{}) {
      final key = '${event.id}:dday:$offset';
      final reminder = _nextDdayReminder(event, settings, offset, now: _now());
      if (reminder == null) {
        // Nothing takes the place of a request for an occurrence that was
        // deleted, completed or moved.
        final id = event.recurrence.isRepeating
            ? _settingsRepository.existingNotificationId(key)
            : null;
        if (id != null) await _cancelPendingNotification(id);
        continue;
      }
      if (pendingPlan?.scheduled.contains(key) == false) continue;
      await _deliverPlan(
        id: await _settingsRepository.notificationId(key),
        title: '${ddayOffsetLabel(offset)} $title',
        body: l10n.text('D-day 일정 알림이에요.'),
        plan: ReminderDeliveryPlan.scheduled(reminder.at),
        payload: key,
        target: reminder.occurrence.occurrenceId ?? event.id,
        keepUntil: reminder.at,
      );
    }
    if (retireLegacy) {
      await _retireLegacy(
        _legacyIds(settings, event.id, reminderMinutesList),
        exceptEventId: event.id,
      );
    }
  }

  /// [movesPassedReminderToStart] for one [occurrence] with its fire records.
  bool _movesToStart(
    CalendarEvent occurrence,
    int reminderMinutes,
    List<int> reminders,
    DateTime base, {
    DateTime? now,
  }) => movesPassedReminderToStart(
    reminderMinutes: reminderMinutes,
    reminders: reminders,
    base: base,
    now: now ?? _now(),
    fired: (at) => _fired(occurrence, at),
  );

  bool _fired(CalendarEvent occurrence, DateTime at) => _settingsRepository
      .notificationFired(occurrence.occurrenceId ?? occurrence.id, at);

  /// A reminder that came is remembered while an edit could still repeat it.
  DateTime _keepUntil(CalendarEvent occurrence, DateTime base) =>
      occurrence.endAt.isAfter(base) ? occurrence.endAt : base;

  /// What a reminder shown right away says: its own time has passed, so the
  /// distance the user set is no longer true (#1502).
  String _immediateBody(CalendarEvent occurrence, AppLocalizations l10n) {
    final now = _now();
    final start = occurrence.startAt;
    final String time;
    if (occurrence.allDay) {
      final days = calendarDayDifference(start, now);
      if (days == 0) return l10n.text('오늘 종일 일정이에요.');
      if (days < 0) return l10n.text('이미 시작한 일정이에요.');
      time = _minutesLabel(days * 1440, l10n);
    } else {
      if (!start.isAfter(now)) {
        return l10n.text(
          now.difference(start) <= _dueReminderGrace
              ? '일정이 시작돼요.'
              : '이미 시작한 일정이에요.',
        );
      }
      time = _remainingLabel(start.difference(now), l10n);
    }
    return l10n.text('일정 시작 {time}이에요.', args: {'time': time});
  }

  String _remainingLabel(Duration remaining, AppLocalizations l10n) {
    // A started minute counts, so "0 minutes" is never said.
    final total = (remaining.inSeconds / 60).ceil().clamp(1, 1 << 31);
    final days = total ~/ 1440;
    final hours = total % 1440 ~/ 60;
    final minutes = total % 60;
    if (days > 0 && hours > 0) {
      return l10n.text(
        '{days}일 {hours}시간 전',
        args: {'days': days, 'hours': hours},
      );
    }
    if (days > 0) return _minutesLabel(days * 1440, l10n);
    if (hours > 0 && minutes > 0) {
      return l10n.text(
        '{hours}시간 {minutes}분 전',
        args: {'hours': hours, 'minutes': minutes},
      );
    }
    return _minutesLabel(total, l10n);
  }

  DateTime _ddayReminderTime(
    CalendarEvent event,
    AppSettings settings,
    int offset,
  ) => wallClockOnDay(
    event.startAt,
    offset,
    settings.allDayReminderHour,
    settings.allDayReminderMinute,
  );

  /// The D-day reminder [event] gets for [offset]: of its next occurrence when
  /// it repeats. Null when it has no reminder left in the future.
  ({CalendarEvent occurrence, DateTime at})? _nextDdayReminder(
    CalendarEvent event,
    AppSettings settings,
    int offset, {
    required DateTime now,
  }) {
    DateTime at(CalendarEvent occurrence) =>
        _ddayReminderTime(occurrence, settings, offset);
    if (event.recurrence.isRepeating) {
      return nextRecurringDdayReminder(
        event: event,
        offset: offset,
        at: at,
        now: now,
      );
    }
    final time = at(event);
    return time.isAfter(now) ? (occurrence: event, at: time) : null;
  }

  /// Cancels every pending request outside the plan, so adding the planned ones
  /// never exceeds the limit: other events, D-day reminders and briefings that
  /// must give way, and requests of events already changed or deleted in the
  /// database. Returns null, without cancelling, on platforms without a limit.
  Future<_PendingPlan?> _trimToPendingPlan(
    _ReminderSnapshot snapshot,
    AppSettings settings,
  ) async {
    final limit = _pendingLimit;
    if (limit == null) return null;
    final plan = snapshot.plan ??= await _planPending(
      limit,
      settings,
      snapshot,
    );
    if (snapshot.trimmed) return plan;
    final upcomingIds = {
      for (final requests
          in _settingsRepository.pendingNotificationTargets(_now()).values)
        for (final request in requests) request.first,
    };
    final pendingIds = await _pendingIds();
    final ids = _settingsRepository.notificationIdsWithPrefix('');
    final cancelled = <int>{};
    for (final MapEntry(:key, value: id) in ids.entries) {
      if (plan.scheduled.contains(key) || key.startsWith(_semesterKey)) {
        continue;
      }
      if (pendingIds?.contains(id) == false) continue;
      if (plan.deferred.contains(key) || upcomingIds.contains(id)) {
        await _cancelPendingNotification(id);
        cancelled.add(id);
      }
    }
    // They will not fire at the recorded time, so nothing may count on it.
    await _forgetTargets(cancelled.intersection(upcomingIds));
    await _inbox?.dropPending(cancelled);
    snapshot.trimmed = true;
    return plan;
  }

  /// Ids the system still holds, so requests already cancelled are not cancelled
  /// again on every save. Null when they cannot be read; every request outside
  /// the plan is then cancelled as before, which keeps the limit.
  Future<Set<int>?> _pendingIds() async {
    if (_usesNativeMacNotifications) return null;
    try {
      return {
        for (final request in await _plugin.pendingNotificationRequests())
          request.id,
      };
    } on Object {
      return null;
    }
  }

  /// Cancels slot [fromSlot] and later of one `<id>:reminder:<min>` key.
  Future<void> _cancelSlotsFrom(String baseKey, int fromSlot) async {
    final existing = _settingsRepository.notificationIdsWithPrefix(baseKey);
    final ids = <int>{};
    for (final entry in existing.entries) {
      final suffix = entry.key.substring(baseKey.length);
      final slot = suffix.isEmpty
          ? 0
          : suffix.startsWith(':s')
          ? int.tryParse(suffix.substring(2))
          : null;
      if (slot != null && slot >= fromSlot) ids.add(entry.value);
    }
    await _forgetUndelivered(ids);
    for (final id in ids) {
      await _cancelPendingNotification(id);
    }
  }

  /// iOS keeps only the soonest 64 pending requests for the whole app.
  static const _iosPendingLimit = 64;

  /// How many occurrence slots each repeating `<id>:reminder:<min>` key may use;
  /// null on platforms without the limit.
  @visibleForTesting
  Future<Map<String, int>?> repeatingSlotAllowance(AppSettings settings) async {
    final limit = _pendingLimit;
    if (limit == null) return null;
    final snapshot = _ReminderSnapshot(_revision, '', _now());
    return (await _planPending(limit, settings, snapshot)).slots;
  }

  /// Shares the app-wide [limit] by delivery time alone: morning briefings,
  /// D-day, single-shot and repeating reminders compete together and the
  /// soonest ones win. The rest are deferred until they are next scheduled
  /// (app start, edit, sync restore).
  Future<_PendingPlan> _planPending(
    int limit,
    AppSettings settings,
    _ReminderSnapshot snapshot,
  ) async {
    final now = snapshot.now;
    // `slotOf` is the repeating key the request belongs to, if any.
    final candidates = <({String key, String? slotOf, DateTime at})>[];
    final slots = <String, int>{};
    for (final (enabled, key, hour, minute) in [
      (
        settings.morningBriefingEnabled,
        _morningKey,
        settings.morningBriefingHour,
        settings.morningBriefingMinute,
      ),
      (
        settings.eveningBriefingEnabled,
        _eveningKey,
        settings.eveningBriefingHour,
        settings.eveningBriefingMinute,
      ),
    ]) {
      if (!enabled) continue;
      final first = _firstBriefingTime(now, hour, minute);
      for (var day = 0; day < _briefingScheduleDays; day++) {
        candidates.add((
          key: '$key$day',
          slotOf: null,
          at: wallClockOnDay(first, day, hour, minute),
        ));
      }
    }
    final owner = _settingsRepository.dailyAccount()?.googleAccount?.email;
    for (final other in await _events(snapshot)) {
      // Another account's cached LMS events are never scheduled.
      if (!other.isVisibleToOwner(owner) ||
          other.isDeleted ||
          other.completed ||
          other.systemEvent ||
          other.readOnly) {
        continue;
      }
      if (other.showDday) {
        // Only D-day reminders that are still in the future are pending.
        for (final offset in settings.dDayReminderOffsets.toSet()) {
          final reminder = _nextDdayReminder(other, settings, offset, now: now);
          if (reminder == null) continue;
          candidates.add((
            key: '${other.id}:dday:$offset',
            slotOf: null,
            at: reminder.at,
          ));
        }
      }
      final reminders = effectiveReminderMinutes(other, settings, now: now);
      for (final minutes in reminders) {
        final key = '${other.id}:reminder:$minutes';
        if (!other.recurrence.isRepeating) {
          final base = _baseReminderTime(other, settings);
          final plan = resolveReminderDeliveryPlan(
            reminderAt: base.subtract(Duration(minutes: minutes)),
            fallbackAt: base,
            eventEndAt: other.endAt,
            now: now,
            allowImmediate: false,
            dueGrace: _dueReminderGrace,
            fallbackAllowed: () =>
                _movesToStart(other, minutes, reminders, base, now: now),
          );
          if (plan.type == ReminderDeliveryType.scheduled) {
            candidates.add((key: key, slotOf: null, at: plan.deliverAt!));
          }
          continue;
        }
        slots[key] = 0;
        for (final request in planRecurringReminders(
          event: other,
          reminderMinutes: minutes,
          baseTime: (occurrence) => _baseReminderTime(occurrence, settings),
          now: now,
          allowImmediate: false,
          dueGrace: _dueReminderGrace,
          probeDays: _probeDays,
          fallbackAllowed: (occurrence, base) =>
              _movesToStart(occurrence, minutes, reminders, base, now: now),
        )) {
          candidates.add((
            key: _slotKey(key, request.slot),
            slotOf: key,
            at: request.plan.deliverAt!,
          ));
        }
      }
    }
    // Ties break on the key, so every caller picks the same requests.
    candidates.sort((a, b) {
      final byTime = a.at.compareTo(b.at);
      return byTime != 0 ? byTime : a.key.compareTo(b.key);
    });
    final scheduled = <String>{};
    for (final candidate in candidates.take(limit)) {
      final slotOf = candidate.slotOf;
      if (slotOf == null) {
        scheduled.add(candidate.key);
      } else {
        // Slots are filled from 0, so count them instead of keeping this one.
        final slot = slots[slotOf]!;
        scheduled.add(_slotKey(slotOf, slot));
        slots[slotOf] = slot + 1;
      }
    }
    return _PendingPlan(
      scheduled: scheduled,
      deferred: {
        for (final candidate in candidates)
          if (!scheduled.contains(candidate.key)) candidate.key,
      },
      slots: slots,
    );
  }

  static String _slotKey(String baseKey, int slot) =>
      slot == 0 ? baseKey : '$baseKey:s$slot';

  List<int> get _probeDays =>
      shareReconciliationSnapshot ? recurringReminderProbeDays : const [];

  /// Schedules the next occurrences of a repeating event for one offset.
  ///
  /// Slot 0 keeps the legacy single-event key; later slots get `:sN` keys, so
  /// the id table stays bounded. Slots no longer needed are cancelled.
  Future<bool> _scheduleRepeatingReminders(
    CalendarEvent event,
    int reminderMinutes, {
    required List<int> reminders,
    required String title,
    required AppSettings settings,
    required AppLocalizations l10n,
    required bool allowImmediate,
    required bool deliveredImmediateReminder,
    required _PendingPlan? pendingPlan,
  }) async {
    final baseKey = '${event.id}:reminder:$reminderMinutes';
    final slots = pendingPlan == null
        ? recurringReminderSlotsPerOffset
        : pendingPlan.slots[baseKey] ?? 0;
    final requests = planRecurringReminders(
      event: event,
      reminderMinutes: reminderMinutes,
      // A reminder due right now takes no pending slot, so look for it even
      // when every slot is deferred.
      slots: allowImmediate ? max(slots, 1) : slots,
      baseTime: (occurrence) => _baseReminderTime(occurrence, settings),
      now: _now(),
      allowImmediate: allowImmediate,
      dueGrace: _dueReminderGrace,
      probeDays: _probeDays,
      fallbackAllowed: (occurrence, base) =>
          _movesToStart(occurrence, reminderMinutes, reminders, base),
      fired: _fired,
    );
    for (final request in requests) {
      final key = _slotKey(baseKey, request.slot);
      if (request.plan.type == ReminderDeliveryType.immediate) {
        if (deliveredImmediateReminder) {
          // The one just sent covers this one too.
          await _recordTarget(
            await _settingsRepository.notificationId(key),
            request.occurrence.occurrenceId ?? event.id,
            request.plan.deliverAt!,
            _keepUntil(request.occurrence, request.base),
          );
          continue;
        }
        deliveredImmediateReminder = true;
      } else if (request.slot >= slots) {
        continue;
      }
      await _deliverPlan(
        id: await _settingsRepository.notificationId(key),
        title: title,
        body: request.plan.type == ReminderDeliveryType.immediate
            ? _immediateBody(request.occurrence, l10n)
            : reminderMinutes == 0 || request.plan.deliverAt == request.base
            ? l10n.text('일정이 시작돼요.')
            : l10n.text(
                '일정 시작 {time}이에요.',
                args: {'time': _minutesLabel(reminderMinutes, l10n)},
              ),
        plan: request.plan,
        payload: baseKey,
        target: request.occurrence.occurrenceId ?? event.id,
        keepUntil: _keepUntil(request.occurrence, request.base),
      );
    }
    // Slots past the planned requests (an excluded, deleted or ended occurrence).
    await _cancelSlotsFrom(baseKey, min(requests.length, slots));
    return deliveredImmediateReminder;
  }

  Future<void> confirmAlarmScheduled(CalendarEvent event) async {
    if (!event.reminderMinutesBeforeList.contains(0)) return;
    // An alarm at a different time (offset, custom or all-day clock time) does
    // not replace the user's 0-minute reminder. Suppress only the exact
    // confirmed replacement.
    final base = _baseReminderTime(event, _settingsRepository.load());
    if (!event.alarmFireTimes.contains(base)) return;
    final id = _settingsRepository.existingNotificationId(
      '${event.id}:reminder:0',
    );
    if (id != null) await _cancelPendingNotification(id);
  }

  Set<int> _legacyIds(
    AppSettings settings,
    String eventId,
    List<int> reminders, {
    List<int> dday = const [],
  }) => {
    _legacyEventNotificationId(eventId),
    for (final minutes in {
      ..._commonReminderMinutes,
      ...settings.defaultReminderMinutesList,
      ...reminders,
    })
      _eventNotificationId(eventId, minutes),
    for (final offset in {
      ..._commonDdayOffsets,
      ...settings.dDayReminderOffsets,
      ...dday,
    })
      _eventDdayNotificationId(eventId, offset),
  };

  Map<int, List<int>> _legacyOwners(
    AppSettings settings,
    List<CalendarEvent> events,
  ) {
    final owners = <int, List<int>>{};
    for (final (index, event) in events.indexed) {
      if (event.isDeleted || event.completed) continue;
      for (final id in _legacyIds(
        settings,
        event.id,
        event.reminderMinutesBeforeList,
      )) {
        (owners[id] ??= []).add(index);
      }
    }
    return owners;
  }

  Future<void> _retireLegacy(
    Set<int> ids, {
    String? exceptEventId,
    bool includeDelivered = false,
  }) async {
    ids = ids.difference(
      _settingsRepository.retiredLegacyNotificationIds(
        delivered: includeDelivered,
      ),
    );
    if (ids.isEmpty) return;
    // An old integer may belong to a different event. Reestablish every known
    // colliding owner's requests under unique IDs before removing that integer.
    final settings = _settingsRepository.load();
    if (!includeDelivered) {
      final snapshot = _snapshot(settings);
      final events = await _events(snapshot);
      final owners = snapshot.legacyOwners ??= _legacyOwners(settings, events);
      for (final index in {
        for (final id in ids) ...?owners[id],
      }.toList()..sort()) {
        final other = events[index];
        if (other.id == exceptEventId) continue;
        await _scheduleEventReminder(other, retireLegacy: false);
      }
    }
    final briefingIds = {
      _briefingId,
      for (var i = 0; i < _briefingScheduleDays; i++)
        _morningBriefingNotificationId(i),
    };
    if (!includeDelivered &&
        exceptEventId != null &&
        settings.morningBriefingEnabled &&
        ids.intersection(briefingIds).isNotEmpty) {
      await _scheduleMorningBriefing(
        hour: settings.morningBriefingHour,
        minute: settings.morningBriefingMinute,
        retireLegacy: false,
      );
    }
    for (final id in ids) {
      if (includeDelivered) {
        await _cancelNotification(id);
      } else {
        await _cancelPendingNotification(id);
      }
    }
    await _settingsRepository.retireLegacyNotificationIds(
      ids,
      delivered: includeDelivered,
    );
  }

  /// The requests [ids] are about to be cancelled. The ones that did not fire
  /// yet never will, so nothing may count on them. The system may deliver a
  /// reminder late (Android without exact alarms), so one that is still waiting
  /// after its time did not fire either.
  Future<void> _forgetUndelivered(Set<int> ids) async {
    final passed = _settingsRepository.passedNotificationIds(ids);
    final pending = passed.isEmpty ? null : await _pendingIds();
    await _forgetTargets({
      ...ids.difference(passed),
      ...?pending?.intersection(passed),
    });
  }

  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
    List<int> dDayOffsets = const [],
    bool includeDelivered = false,
  }) => _reconcile(() async {
    await _prepare();
    final settings = _settingsRepository.load();
    if (!includeDelivered) {
      await _forgetUndelivered(
        _settingsRepository
            .notificationIdsWithPrefix('$eventId:reminder:')
            .values
            .toSet(),
      );
    }
    final cancelled = <int>{};
    Future<void> cancel(int id) async {
      // The lists below overlap.
      if (!cancelled.add(id)) return;
      await (includeDelivered
          ? _cancelNotification(id)
          : _cancelPendingNotification(id));
    }

    for (final minutes in {
      ..._commonReminderMinutes,
      ...settings.defaultReminderMinutesList,
      ...reminderMinutesBeforeList,
    }) {
      final id = _settingsRepository.existingNotificationId(
        '$eventId:reminder:$minutes',
      );
      if (id != null) await cancel(id);
    }
    // Occurrence slots of a repeating event (`...:reminder:<min>:s<n>`).
    for (final id
        in _settingsRepository
            .notificationIdsWithPrefix('$eventId:reminder:')
            .values) {
      await cancel(id);
    }
    for (final offset in {
      ..._commonDdayOffsets,
      ...settings.dDayReminderOffsets,
      ...dDayOffsets,
    }) {
      final id = _settingsRepository.existingNotificationId(
        '$eventId:dday:$offset',
      );
      if (id != null) await cancel(id);
    }
    // An offset removed from the settings (for example by a Drive restore) is
    // in none of the lists above, so cancel every D-day id still registered.
    for (final id
        in _settingsRepository
            .notificationIdsWithPrefix('$eventId:dday:')
            .values) {
      await cancel(id);
    }
    await _retireLegacy(
      _legacyIds(
        settings,
        eventId,
        reminderMinutesBeforeList,
        dday: dDayOffsets,
      ),
      exceptEventId: eventId,
      includeDelivered: includeDelivered,
    );
  });

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) => _reconcile(() => _scheduleMorningBriefing(hour: hour, minute: minute));

  Future<void> _scheduleMorningBriefing({
    required int hour,
    required int minute,
    bool retireLegacy = true,
  }) async {
    await initialize();
    final settings = _settingsRepository.load();
    final l10n = _localizations(settings);
    final pendingPlan = await _trimToPendingPlan(_snapshot(settings), settings);
    final since = _now();
    await _cancelBriefings(_cancelPendingNotification);
    final scheduled = <BriefingMessage>[];
    final digests = <(DateTime, DigestRequest)>[];
    Future<void> schedule(int hour, int minute, {required bool evening}) async {
      final first = _firstBriefingTime(_now(), hour, minute);
      for (var index = 0; index < _briefingScheduleDays; index++) {
        final key = '${evening ? _eveningKey : _morningKey}$index';
        if (pendingPlan?.scheduled.contains(key) == false) continue;
        final briefingAt = wallClockOnDay(first, index, hour, minute);
        final digest = index < _digestDays && _digest?.enabled == true
            ? await _digestRequest(briefingAt, l10n, evening: evening)
            : null;
        if (digest != null) digests.add((briefingAt, digest));
        final text = digest == null ? null : _digest?.textFor(digest);
        final heading = l10n.text(evening ? '내일의 일정' : '오늘의 일정');
        final body =
            text ??
            await _briefingBody(
              briefingAt,
              evening: evening,
              heading: _inbox == null ? null : heading,
            );
        final payload = evening ? _eveningPayload : _morningPayload;
        final id = await _settingsRepository.notificationId(key);
        await _scheduleNotification(
          id: id,
          title: _inbox == null ? heading : l10n.text('Daily 비서'),
          body: body,
          scheduled: briefingAt,
          payload: _inbox == null
              ? payload
              : '$payload:${briefingAt.millisecondsSinceEpoch}:$id',
          fromAssistant: _inbox != null,
        );
        scheduled.add((id: id, at: briefingAt, text: body));
      }
    }

    try {
      if (settings.morningBriefingEnabled) {
        await schedule(hour, minute, evening: false);
      }
      if (settings.eveningBriefingEnabled) {
        await schedule(
          settings.eveningBriefingHour,
          settings.eveningBriefingMinute,
          evening: true,
        );
      }
    } finally {
      // After a failure too: these are what the system has now.
      await _inbox?.replacePending(scheduled, since: since);
    }
    digests.sort((a, b) => a.$1.compareTo(b.$1));
    _digest?.request([for (final (_, request) in digests) request]);
    if (retireLegacy) {
      await _retireLegacy({
        _briefingId,
        for (var index = 0; index < _briefingScheduleDays; index++)
          _morningBriefingNotificationId(index),
      });
    }
  }

  DateTime _firstBriefingTime(DateTime now, int hour, int minute) {
    final today = wallClockOnDay(now, 0, hour, minute);
    return today.isAfter(now) ? today : wallClockOnDay(now, 1, hour, minute);
  }

  static const _morningKey = 'briefing:';
  static const _eveningKey = 'briefing:evening:';
  static const _morningPayload = 'morning_briefing';
  static const _eveningPayload = 'evening_briefing';

  Future<void> _cancelBriefings(Future<void> Function(int id) cancel) async {
    for (final prefix in [_morningKey, _eveningKey]) {
      for (var index = 0; index < _briefingScheduleDays; index++) {
        final id = _settingsRepository.existingNotificationId('$prefix$index');
        if (id != null) await cancel(id);
      }
    }
  }

  /// What the digest server is asked for the briefing at [briefingAt].
  Future<DigestRequest?> _digestRequest(
    DateTime briefingAt,
    AppLocalizations l10n, {
    required bool evening,
  }) async {
    final day = wallClockOnDay(briefingAt, evening ? 1 : 0, 0, 0);
    return buildDigestRequest(
      day: day,
      deliverAt: briefingAt,
      tomorrow: evening,
      locale: l10n.locale.toLanguageTag(),
      hour24: _settingsRepository.load().use24HourTime,
      dayEvents: await _eventRepository.eventsInRange(
        day,
        wallClockOnDay(day, 1, 0, 0),
      ),
      earlierEvents: await _eventRepository.eventsInRange(
        wallClockOnDay(day, -7, 0, 0),
        day,
      ),
      titleOf: (event) => l10n.eventTitle(event.title, holiday: event.holiday),
    );
  }

  static const _semesterKey = 'semester:';
  static const _semesterTarget = 'semester';

  @override
  Future<void> scheduleSemesterReminders(List<DateTime> starts) =>
      _reconcile(() async {
        await initialize();
        final settings = _settingsRepository.load();
        final l10n = _localizations(settings);
        final ids = <int>[];
        for (var index = 0; index < 2; index++) {
          final key = '$_semesterKey$index';
          final old = _settingsRepository.existingNotificationId(key);
          if (old != null) {
            await _cancelPendingNotification(old);
            await _settingsRepository.forgetNotificationTargets({old});
          }
          if (index < starts.length) {
            final id = await _settingsRepository.notificationId(key);
            await _settingsRepository.recordNotificationTarget(
              id,
              _semesterTarget,
              starts[index],
            );
            ids.add(id);
          }
        }
        // The records change [_pendingLimit]; a full queue has to give up its
        // last requests before these are added.
        _revision++;
        if (ids.isEmpty) return;
        await _trimToPendingPlan(_snapshot(settings), settings);
        for (final (index, id) in ids.indexed) {
          await _scheduleNotification(
            id: id,
            title: l10n.text('새 학기 이용권'),
            body: l10n.text('이번 학기 이용권을 살 수 있어요. 설정의 Daily 프리미엄에서 확인해 주세요.'),
            scheduled: starts[index],
            payload: 'semester_pass',
          );
        }
      });

  /// Cancels the evening briefing as well.
  @override
  Future<void> cancelMorningBriefing({bool includeDelivered = false}) =>
      _reconcile(() async {
        // No briefing is left to use what is still to be asked.
        _digest?.request(const []);
        await _prepare();
        await _cancelBriefings(
          includeDelivered ? _cancelNotification : _cancelPendingNotification,
        );
        await _inbox?.replacePending(const []);
        await _retireLegacy({
          _briefingId,
          for (var index = 0; index < _briefingScheduleDays; index++)
            _morningBriefingNotificationId(index),
        }, includeDelivered: includeDelivered);
      });

  /// Cancels every event and briefing notification, delivered ones included,
  /// without going through the events (#1573).
  ///
  /// Not the plugin's `cancelAll` on Android, iOS and macOS: it would also take
  /// wallpaper results and event alarms, which the app names differently.
  Future<void> cancelAllReminders() => _reconcile(() async {
    _digest?.request(const []);
    await _prepare();
    if (_usesNativeDarwinNotificationControl) {
      await _nativeNotificationChannel.invokeMethod<void>('cancelReminders');
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      await _plugin.cancelAllPendingNotifications();
      for (final shown in await _plugin.getActiveNotifications()) {
        if (shown.id case final id?
            when shown.tag == null && shown.channelId == _androidChannelId) {
          await _plugin.cancel(id: id);
        }
      }
    } else {
      if (_usesLinuxNotifications) await _linuxScheduler.cancelAll();
      // Windows and Linux show nothing but these.
      await _plugin.cancelAll();
    }
    await _inbox?.replacePending(const []);
    await _forgetTargets(
      _settingsRepository.notificationIdsWithPrefix('').values.toSet(),
    );
  });

  Future<String> _briefingBody(
    DateTime briefingAt, {
    required bool evening,
    String? heading,
  }) async {
    final day = wallClockOnDay(briefingAt, evening ? 1 : 0, 0, 0);
    final settings = _settingsRepository.load();
    final l10n = _localizations(settings);
    final events = remainingBriefingEvents(
      await _eventRepository.eventsInRange(day, wallClockOnDay(day, 1, 0, 0)),
      evening ? day : briefingAt,
    );
    if (events.isEmpty) {
      return l10n.text(evening ? '내일 등록된 일정이 없어요.' : '오늘 등록된 일정이 없어요.');
    }

    const maxItems = 4;
    final visible = events
        .take(maxItems)
        .map((event) => _briefingEventLabel(event, settings, day));
    final hiddenCount = events.length - maxItems;
    final suffix = hiddenCount > 0
        ? l10n.text(' 외 {count}개 더 있어요.', args: {'count': hiddenCount})
        : '';
    return '${heading == null ? '' : '$heading\n'}${visible.join(' · ')}$suffix';
  }

  String _briefingEventLabel(
    CalendarEvent event,
    AppSettings settings,
    DateTime briefingDay,
  ) {
    final l10n = _localizations(settings);
    final title = l10n.eventTitle(event.title, holiday: event.holiday);
    if (event.allDay) {
      return '${l10n.text('종일')} $title';
    }
    final time = briefingTimeRange(
      event,
      briefingDay,
      clock: (value) => calendarTimeLabel(
        value,
        locale: l10n.locale.toLanguageTag(),
        use24HourTime: settings.use24HourTime,
      ),
    );
    return '$time $title';
  }

  Future<void> _deliverPlan({
    required int id,
    required String title,
    required String body,
    required ReminderDeliveryPlan plan,
    required String payload,
    required String target,
    required DateTime keepUntil,
  }) async {
    final deliverAt = plan.deliverAt;
    if (deliverAt == null) {
      return;
    }
    switch (plan.type) {
      case ReminderDeliveryType.none:
        return;
      case ReminderDeliveryType.immediate:
        await _showNotification(
          id: id,
          title: title,
          body: body,
          payload: payload,
        );
        await _recordTarget(id, target, deliverAt, keepUntil);
      case ReminderDeliveryType.scheduled:
        await _scheduleNotification(
          id: id,
          title: title,
          body: body,
          scheduled: deliverAt,
          payload: payload,
        );
        await _recordTarget(id, target, deliverAt, keepUntil);
    }
  }

  /// Best effort: without the record a widget cannot cancel the reminder, and a
  /// passed one is announced once more when its event starts.
  Future<void> _recordTarget(
    int id,
    String target,
    DateTime at,
    DateTime keepUntil,
  ) async {
    try {
      await _settingsRepository.recordNotificationTarget(
        id,
        target,
        at,
        keepUntil: keepUntil.isAfter(at) ? keepUntil : null,
      );
    } on Object {
      // See above.
    }
  }

  Future<void> _forgetTargets(Set<int> ids) async {
    if (ids.isEmpty) return;
    try {
      await _settingsRepository.forgetNotificationTargets(ids);
    } on Object {
      // Best effort, like the record itself.
    }
  }

  Future<void> _showNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) async {
    if (_usesNativeMacNotifications) {
      await _nativeNotificationChannel.invokeMethod<void>('show', {
        'id': id,
        'title': title,
        'body': body,
        'payload': payload,
      });
      return;
    }
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: _notificationDetails(),
      payload: payload,
    );
  }

  Future<void> _scheduleNotification({
    required int id,
    required String title,
    required String body,
    required DateTime scheduled,
    required String payload,
    bool fromAssistant = false,
  }) async {
    if (_usesLinuxNotifications) {
      await _linuxScheduler.schedule(
        id: id,
        title: title,
        body: body,
        scheduled: scheduled,
      );
      return;
    }
    if (_usesNativeMacNotifications) {
      await _nativeNotificationChannel.invokeMethod<void>('schedule', {
        'id': id,
        'title': title,
        'body': body,
        'payload': payload,
        'scheduledAtMillis': scheduled.millisecondsSinceEpoch,
      });
      return;
    }
    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: tz.TZDateTime.from(scheduled, tz.local),
      notificationDetails: _notificationDetails(
        assistant: fromAssistant
            ? (name: title, text: body, at: scheduled)
            : null,
      ),
      androidScheduleMode: await _androidScheduleMode(),
      payload: payload,
    );
  }

  Future<void> _cancelNotification(int id) async {
    if (_usesLinuxNotifications) {
      await _linuxScheduler.cancel(id);
    }
    if (_usesNativeMacNotifications) {
      await _nativeNotificationChannel.invokeMethod<void>('cancel', {'id': id});
      return;
    }
    await _plugin.cancel(id: id);
  }

  Future<void> _cancelPendingNotification(int id) async {
    if (_usesNativeDarwinNotificationControl) {
      await _nativeNotificationChannel.invokeMethod<void>('cancelPending', {
        'id': id,
      });
      return;
    }
    await _cancelNotification(id);
  }

  Future<AndroidScheduleMode> _androidScheduleMode() async {
    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (androidPlugin == null) {
      return AndroidScheduleMode.exactAllowWhileIdle;
    }
    final canScheduleExact = await androidPlugin
        .canScheduleExactNotifications();
    return canScheduleExact == true
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  DateTime _baseReminderTime(CalendarEvent event, AppSettings settings) {
    if (!event.allDay) {
      return event.startAt;
    }
    return DateTime(
      event.startAt.year,
      event.startAt.month,
      event.startAt.day,
      settings.allDayReminderHour,
      settings.allDayReminderMinute,
    );
  }

  bool get _usesNativeMacNotifications =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  bool get _usesLinuxNotifications =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  bool get _usesNativeDarwinNotificationControl =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  NotificationDetails _notificationDetails({
    ({String name, String text, DateTime at})? assistant,
  }) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        _androidChannelId,
        _androidChannelName,
        channelDescription: _androidChannelDescription,
        importance: Importance.high,
        priority: Priority.high,
        category: assistant == null
            ? null
            : AndroidNotificationCategory.message,
        // A message from the assistant, which also opens to its whole text.
        styleInformation: assistant == null
            ? null
            : MessagingStyleInformation(
                // Android needs a name for the user, who never writes here.
                const Person(name: 'Daily'),
                messages: [
                  Message(
                    assistant.text,
                    assistant.at,
                    Person(name: assistant.name, bot: true),
                  ),
                ],
              ),
      ),
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        presentBanner: true,
        presentList: true,
        interruptionLevel: InterruptionLevel.active,
      ),
      macOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        presentBanner: true,
        presentList: true,
        interruptionLevel: InterruptionLevel.active,
      ),
      windows: const WindowsNotificationDetails(
        duration: WindowsNotificationDuration.short,
      ),
    );
  }

  int _legacyEventNotificationId(String eventId) {
    return _notificationId(eventId, 1000);
  }

  int _eventNotificationId(String eventId, int reminderMinutes) {
    return _notificationId('$eventId:reminder:$reminderMinutes', 1000);
  }

  int _morningBriefingNotificationId(int dayOffset) {
    return _briefingId + 100 + dayOffset;
  }

  int _eventDdayNotificationId(String eventId, int offset) {
    return _notificationId('$eventId:dday:$offset', 500000);
  }

  int _notificationId(String value, int seed) {
    final maxId = pow(2, 31).toInt();
    return value.codeUnits.fold<int>(
      seed,
      (hash, code) => (hash * 31 + code) % maxId,
    );
  }

  String _minutesLabel(int minutes, [AppLocalizations? localizations]) {
    final l10n = localizations ?? _localizations(_settingsRepository.load());
    if (minutes == 0) {
      return l10n.text('시작할 때');
    }
    if (minutes < 60) {
      return l10n.text('{count}분 전', args: {'count': minutes});
    }
    if (minutes % 1440 == 0) {
      return l10n.text('{count}일 전', args: {'count': minutes ~/ 1440});
    }
    if (minutes % 60 == 0) {
      return l10n.text('{count}시간 전', args: {'count': minutes ~/ 60});
    }
    return l10n.text('{count}분 전', args: {'count': minutes});
  }

  AppLocalizations _localizations(AppSettings settings) => AppLocalizations(
    resolvedLocaleForLanguage(
      settings.language,
      PlatformDispatcher.instance.locale,
    ),
  );
}
