import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../alarms/alarm_service.dart';
import '../calendar/calendar_event_movement.dart';
import '../calendar/calendar_period_label.dart';
import '../calendar/korean_holiday_service.dart';
import '../../features/events/data/recurrence_expander.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_category.dart';
import '../../features/events/domain/event_repository.dart';
import '../notifications/notification_service.dart';
import '../settings/app_settings.dart';
import '../theme/daily_design.dart';
import '../settings/settings_repository.dart';
import '../localization/app_localizations.dart';

abstract final class CalendarWidgetChannelContract {
  static const appleChannel = 'daily/apple_widgets';
  static const androidChannel = 'daily/android_widgets';
  static const windowsChannel = 'daily/windows_widgets';

  static const updateSnapshotMethod = 'updateSnapshot';
  static const pendingTodoActionsMethod = 'pendingTodoActions';
  static const acknowledgeTodoActionsMethod = 'acknowledgeTodoActions';
  static const todoActionsChangedCallback = 'todoActionsChanged';
  static const takeLaunchTargetMethod = 'takeLaunchTarget';
  static const launchTargetOpenedCallback = 'launchTargetOpened';

  static String? channelNameFor(TargetPlatform platform) {
    return switch (platform) {
      TargetPlatform.iOS || TargetPlatform.macOS => appleChannel,
      TargetPlatform.android => androidChannel,
      TargetPlatform.windows => windowsChannel,
      TargetPlatform.linux || TargetPlatform.fuchsia => null,
    };
  }
}

class CalendarWidgetService {
  CalendarWidgetService({
    required EventRepository eventRepository,
    required SettingsRepository settingsRepository,
    TargetPlatform? targetPlatform,
    MethodChannel? channel,
    bool Function(CalendarEvent)? isEventVisible,
    DateTime? Function()? lmsVerifiedAt,
    KoreanHolidayService? holidayService,
    Duration themeRefreshDelay = const Duration(milliseconds: 400),
  }) : _eventRepository = eventRepository,
       _settingsRepository = settingsRepository,
       _isEventVisible = isEventVisible,
       _lmsVerifiedAt = lmsVerifiedAt,
       _holidayService = holidayService ?? KoreanHolidayService(),
       _targetPlatform = targetPlatform ?? defaultTargetPlatform,
       _themeRefreshDelay = themeRefreshDelay {
    final channelName = CalendarWidgetChannelContract.channelNameFor(
      _targetPlatform,
    );
    _channel =
        channel ?? (channelName == null ? null : MethodChannel(channelName));
    if (isSupported) {
      _channel!.setMethodCallHandler(handleNativeMethodCall);
    }
  }

  final EventRepository _eventRepository;
  final bool Function(CalendarEvent)? _isEventVisible;
  final DateTime? Function()? _lmsVerifiedAt;
  final KoreanHolidayService _holidayService;
  final SettingsRepository _settingsRepository;
  final TargetPlatform _targetPlatform;
  late final MethodChannel? _channel;
  final Duration _themeRefreshDelay;
  final _todoActionChanges = StreamController<void>.broadcast(sync: true);
  final _launchTargetChanges = StreamController<void>.broadcast(sync: true);
  Future<void>? _refreshInFlight;
  bool _refreshRequested = false;
  DateTime? _requestedNow;
  int _themeRefreshGeneration = 0;
  bool _disposed = false;

  bool get isSupported =>
      !kIsWeb &&
      CalendarWidgetChannelContract.channelNameFor(_targetPlatform) != null;

  Stream<void> get todoActionChanges => _todoActionChanges.stream;

  /// Fires when an Android widget tap opened the running app; the target
  /// itself stays native-side until [takeLaunchTarget] reads it.
  Stream<void> get launchTargetChanges => _launchTargetChanges.stream;

  @visibleForTesting
  Future<Object?> handleNativeMethodCall(MethodCall call) async {
    if (call.method ==
            CalendarWidgetChannelContract.todoActionsChangedCallback &&
        !_todoActionChanges.isClosed) {
      _todoActionChanges.add(null);
    }
    if (call.method ==
            CalendarWidgetChannelContract.launchTargetOpenedCallback &&
        !_launchTargetChanges.isClosed) {
      _launchTargetChanges.add(null);
    }
    return null;
  }

  void dispose() {
    _disposed = true;
    _themeRefreshGeneration += 1;
    if (isSupported) {
      _channel?.setMethodCallHandler(null);
    }
    unawaited(_todoActionChanges.close());
    unawaited(_launchTargetChanges.close());
  }

  /// The date or event of the Android widget tap that opened the app, read
  /// once (#874). Other platforms have no widget launch target.
  Future<CalendarWidgetLaunchTarget?> takeLaunchTarget() async {
    if (!isSupported || _targetPlatform != TargetPlatform.android) return null;
    try {
      final raw = await _channel!.invokeMapMethod<Object?, Object?>(
        CalendarWidgetChannelContract.takeLaunchTargetMethod,
      );
      return raw == null ? null : CalendarWidgetLaunchTarget.fromMap(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<List<CalendarWidgetTodoAction>> pendingTodoActions() async {
    if (!isSupported) {
      return const [];
    }
    try {
      final raw = await _channel!.invokeListMethod<Object?>(
        CalendarWidgetChannelContract.pendingTodoActionsMethod,
      );
      return (raw ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map(CalendarWidgetTodoAction.fromMap)
          .whereType<CalendarWidgetTodoAction>()
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  Future<void> acknowledgeTodoActions(Iterable<String> tokens) async {
    if (!isSupported) {
      return;
    }
    final values = tokens.where((token) => token.isNotEmpty).toList();
    if (values.isEmpty) return;
    try {
      await _channel!.invokeMethod<void>(
        CalendarWidgetChannelContract.acknowledgeTodoActionsMethod,
        {'tokens': values},
      );
    } on MissingPluginException {
      // An unavailable surface leaves no acknowledgement work to perform.
    } on PlatformException {
      // Leave actions pending so a later app resume can retry them.
    }
  }

  Future<void> refresh({DateTime? now}) {
    if (!isSupported) {
      return Future.value();
    }

    _refreshRequested = true;
    _requestedNow = now;
    return _refreshInFlight ??= _drainRefreshRequests().whenComplete(() {
      _refreshInFlight = null;
    });
  }

  Future<void> refreshTheme({DateTime? now}) async {
    if (!isSupported) {
      return;
    }

    final generation = ++_themeRefreshGeneration;
    await Future<void>.delayed(_themeRefreshDelay);
    if (_disposed || generation != _themeRefreshGeneration) {
      return;
    }
    await refresh(now: now);
  }

  Future<void> _drainRefreshRequests() async {
    while (_refreshRequested) {
      _refreshRequested = false;
      final now = _requestedNow;
      _requestedNow = null;
      await _refreshOnce(now: now);
    }
  }

  Future<void> _refreshOnce({DateTime? now}) async {
    final current = now ?? DateTime.now();
    final settings = _settingsRepository.load();
    final gridStart = CalendarWidgetSnapshotBuilder.monthGridStart(
      DateTime(current.year, current.month),
      settings,
    );
    final gridEnd = calendarDayAfter(gridStart, 42);
    final nextGridStart = CalendarWidgetSnapshotBuilder.monthGridStart(
      DateTime(current.year, current.month + 1),
      settings,
    );

    final repository = _eventRepository;
    final results = await Future.wait([
      repository.eventsInRange(gridStart, gridEnd),
      repository is WidgetEventSource
          ? (repository as WidgetEventSource).widgetEvents()
          : repository.allEventsForSync(),
      repository.eventsInRange(
        nextGridStart,
        calendarDayAfter(nextGridStart, 42),
      ),
    ]);
    // Holidays are calculated, not stored (#1455).
    List<CalendarEvent> gridEvents(
      List<CalendarEvent> stored,
      DateTime start,
    ) => [
      ...stored.where((event) => _isEventVisible?.call(event) ?? true),
      ..._holidayService.holidayEventsInRange(
        start,
        calendarDayAfter(start, 42),
        category: settings.holidayCategory,
      ),
    ];
    final snapshot = CalendarWidgetSnapshotBuilder.build(
      now: current,
      settings: settings,
      gridStart: gridStart,
      monthEvents: gridEvents(results[0], gridStart),
      allEvents: results[1]
          .where((event) => _isEventVisible?.call(event) ?? true)
          .toList(),
      nextMonthEvents: gridEvents(results[2], nextGridStart),
    );

    // Lets a widget completion cancel the occurrence's pending reminders
    // while the app is not running (#1266). Native code cancels an id only
    // while it is still pending at the recorded time.
    snapshot['pendingReminders'] = _settingsRepository
        .pendingNotificationTargets(DateTime.now());
    final verifiedAt = _lmsVerifiedAt?.call();
    final owner = _settingsRepository.dailyAccount()?.googleAccount?.email;
    snapshot['lmsVisibility'] = {
      'ownerId': owner?.trim().toLowerCase(),
      'checkedAt': verifiedAt?.millisecondsSinceEpoch,
      // A failed/expired school session stops refreshes, not access to an
      // owner's already synchronized events. The allowlist remains explicit.
      'eventIds': [
        for (final event in results[1])
          if (event.lms != null &&
              !event.isDeleted &&
              event.isVisibleToOwner(owner) &&
              (_isEventVisible?.call(event) ?? false))
            event.id,
      ],
    };
    try {
      await _channel!.invokeMethod<void>(
        CalendarWidgetChannelContract.updateSnapshotMethod,
        snapshot,
      );
    } on MissingPluginException {
      // Unit tests and partially configured embedders may omit the bridge.
    } on PlatformException {
      // Widget refresh must never block calendar mutations.
    }
  }
}

class CalendarWidgetSnapshotBuilder {
  const CalendarWidgetSnapshotBuilder._();

  /// First day of the six-week grid that shows the month starting at [month].
  static DateTime monthGridStart(DateTime month, AppSettings settings) =>
      calendarDayAfter(
        month,
        settings.weekStartsOnMonday
            ? DateTime.monday - month.weekday
            : -(month.weekday % DateTime.daysPerWeek),
      );

  /// [nextMonthEvents] are the events in the grid of the month after [now].
  static Map<String, Object?> build({
    required DateTime now,
    required AppSettings settings,
    required DateTime gridStart,
    required List<CalendarEvent> monthEvents,
    required List<CalendarEvent> allEvents,
    List<CalendarEvent>? nextMonthEvents,
  }) {
    final today = _dateOnly(now);
    final locale = resolvedLocaleForLanguage(
      settings.language,
      PlatformDispatcher.instance.locale,
    );
    final localeName = locale.toLanguageTag();
    final l10n = AppLocalizations(locale);
    // Holiday names are public, so they stay (#1363).
    String titleOf(CalendarEvent event) =>
        settings.widgetHideTitles && !event.holiday
        ? l10n.text('일정')
        : l10n.eventTitle(event.title, holiday: event.holiday);
    String weekTitleFor(DateTime day) {
      final offset = settings.weekStartsOnMonday
          ? day.weekday - DateTime.monday
          : day.weekday % DateTime.daysPerWeek;
      final start = calendarDayAfter(day, -offset);
      final end = calendarDayAfter(start, 6);
      return '${DateFormat.MMMd(localeName).format(start)} - '
          '${DateFormat.MMMd(localeName).format(end)}';
    }

    final visibleMonthEvents = monthEvents
        .where((event) => _isVisible(event, settings))
        .toList(growable: false);
    final monthEventsByDay = _eventsByDay(
      visibleMonthEvents,
      gridStart,
      calendarDayAfter(gridStart, 42),
    );
    List<CalendarEvent> eventsOn(DateTime day) =>
        List<CalendarEvent>.from(monthEventsByDay[_dateKey(day)] ?? const [])
          ..sort((left, right) {
            // Holidays first (#1300), completed events last, as in the app's
            // lists. Native widgets repeat this order when they toggle an
            // event (#1270).
            if (left.holiday != right.holiday) {
              return left.holiday ? -1 : 1;
            }
            if (left.completed != right.completed) {
              return left.completed ? 1 : -1;
            }
            if (left.allDay != right.allDay) {
              return left.allDay ? -1 : 1;
            }
            return left.startAt.compareTo(right.startAt);
          });
    final todayEvents = eventsOn(today);

    final ddayCandidates = allEvents
        .where((event) => event.showDday && _isVisible(event, settings))
        .toList(growable: false);
    // The six D-days shown on [day], nearest first, with the counter measured
    // from that day. Each cached day carries its own list, so a widget opened
    // days later neither keeps expired entries ahead of nearer targets nor
    // misses a target that only became one of the six since.
    final expander = RecurrenceExpander();
    // Last occurrence of a series that already ended, by event id. It is the
    // same for every later day, so the full expansion runs once.
    final endedOccurrences = <String, CalendarEvent>{};
    // The occurrence a repeating D-day counts towards on [day]: the next one,
    // as the calendar shows it, not the first date of the series.
    CalendarEvent ddayTarget(CalendarEvent event, DateTime day) {
      if (!event.recurrence.isRepeating) return event;
      // Widening windows: a daily series resolves in the first one. The last
      // one spans eight repeats of the longest period (a 29 February yearly
      // rule needs up to eight years per interval), so an occurrence that is
      // merely far away is not mistaken for an ended series.
      final interval = event.recurrence.interval < 1
          ? 1
          : event.recurrence.interval;
      for (final days in [1, 31, 366, 366 * 8 * interval]) {
        for (final occurrence in expander.expand(
          event,
          day,
          calendarDayAfter(day, days),
        )) {
          if (!_dateOnly(occurrence.startAt).isBefore(day)) return occurrence;
        }
      }
      return endedOccurrences.putIfAbsent(event.id, () {
        final past = expander.expand(
          event,
          event.startAt.subtract(const Duration(microseconds: 1)),
          day,
        );
        return past.isEmpty ? event : past.last;
      });
    }

    List<Map<String, Object?>> ddaysFor(DateTime day) {
      final sorted =
          ddayCandidates.map((event) => ddayTarget(event, day)).toList()
            ..sort((left, right) {
              final leftDistance = calendarDayDifference(
                day,
                _dateOnly(left.startAt),
              ).abs();
              final rightDistance = calendarDayDifference(
                day,
                _dateOnly(right.startAt),
              ).abs();
              final distanceOrder = leftDistance.compareTo(rightDistance);
              return distanceOrder != 0
                  ? distanceOrder
                  : left.startAt.compareTo(right.startAt);
            });
      return sorted
          .take(6)
          .map((event) {
            final target = _dateOnly(event.startAt);
            return {
              // The occurrence counted towards, as in the event lists: a tap
              // opens its day and completing it changes only it (#1474).
              'id': event.occurrenceId ?? event.id,
              'eventId': event.id,
              'startAt': event.startAt.millisecondsSinceEpoch,
              'title': titleOf(event),
              'dateLabel':
                  '${target.year}.${_two(target.month)}.${_two(target.day)}',
              'daysRemaining': calendarDayDifference(target, day),
              'color': event.colorValue,
              'completed': event.completed,
            };
          })
          .toList(growable: false);
    }

    List<Map<String, Object?>> monthDaysOf(
      DateTime month,
      DateTime start,
      Map<String, List<CalendarEvent>> eventsByDay,
    ) => List.generate(42, (index) {
      final date = calendarDayAfter(start, index);
      final events = eventsByDay[_dateKey(date)] ?? const [];
      return {
        'date': _dateKey(date),
        'day': date.day,
        'inMonth': date.year == month.year && date.month == month.month,
        'isToday': _dateOnly(date) == today,
        'eventCount': events.length,
        'events': events
            .map(
              (event) => {
                'id': event.occurrenceId ?? event.id,
                'eventId': event.id,
                'title': titleOf(event),
                'color': event.colorValue,
                'completed': event.completed,
              },
            )
            .toList(growable: false),
      };
    });

    final nextMonth = DateTime(now.year, now.month + 1);
    final nextGridStart = monthGridStart(nextMonth, settings);

    return {
      'generatedAt': now.millisecondsSinceEpoch,
      // The UTC offset the day buckets were built with. A widget that finds the
      // device now uses a different offset at that same instant (the time zone
      // changed) must not trust them and asks the app to refresh.
      'utcOffsetMinutes': now.timeZoneOffset.inMinutes,
      'utcOffsetAtMs': now.millisecondsSinceEpoch,
      'localeTag': localeName,
      'themeMode': settings.themeMode.name,
      // Colors of the chosen design.
      'design': _designJson(settings.design),
      'monthTitle': DateFormat.yMMMM(localeName).format(now),
      'weekTitle': weekTitleFor(today),
      // The day the derived "today" values were computed for. Native widgets
      // compare it with the device date and pick the matching `dailyViews`
      // entry instead of showing yesterday's values (#103).
      'snapshotDate': _dateKey(today),
      'dailyViews': List.generate(42, (index) {
        final day = _dateOnly(calendarDayAfter(gridStart, index));
        final dayEvents = eventsOn(day);
        return {
          'date': _dateKey(day),
          'todayTitle': DateFormat.MMMd(localeName).format(day),
          'weekTitle': weekTitleFor(day),
          'todayEvents': dayEvents
              .take(8)
              .map((event) => _eventJson(event, l10n, settings, titleOf(event)))
              .toList(growable: false),
          'todayRemainingCount': dayEvents.length > 8
              ? dayEvents.length - 8
              : 0,
          'ddays': ddaysFor(day),
        };
      }),
      'weekStartsOnMonday': settings.weekStartsOnMonday,
      'monthDays': monthDaysOf(now, gridStart, monthEventsByDay),
      // Replaces monthTitle and monthDays once the device date reaches that
      // month, so a widget does not keep last month's calendar (#1422).
      if (nextMonthEvents != null)
        'nextMonth': {
          'month': _dateKey(nextMonth).substring(0, 7),
          'monthTitle': DateFormat.yMMMM(localeName).format(nextMonth),
          'monthDays': monthDaysOf(
            nextMonth,
            nextGridStart,
            _eventsByDay(
              nextMonthEvents
                  .where((event) => _isVisible(event, settings))
                  .toList(growable: false),
              nextGridStart,
              calendarDayAfter(nextGridStart, 42),
            ),
          ),
        },
      'todayTitle': DateFormat.MMMd(localeName).format(now),
      'todayEvents': todayEvents
          .take(8)
          .map((event) => _eventJson(event, l10n, settings, titleOf(event)))
          .toList(growable: false),
      'todayRemainingCount': todayEvents.length > 8
          ? todayEvents.length - 8
          : 0,
      // The Lock Screen shows what is left to do today: an all-day holiday
      // would hide the actual next event there (#1455).
      'scheduleEvents':
          (visibleMonthEvents.where((event) => !event.holiday).toList()
                ..sort((left, right) {
                  if (left.allDay != right.allDay) {
                    return left.allDay ? -1 : 1;
                  }
                  return left.startAt.compareTo(right.startAt);
                }))
              .map(
                (event) => {
                  ..._eventJson(event, l10n, settings, titleOf(event)),
                  // Midnight after the last day the app shows the event on
                  // (#1421).
                  'displayEndAt': calendarDayAfter(
                    _lastDisplayDay(event),
                    1,
                  ).millisecondsSinceEpoch,
                },
              )
              .toList(growable: false),
      'ddays': ddaysFor(today),
    };
  }

  static bool _isVisible(CalendarEvent event, AppSettings settings) {
    if (event.isDeleted ||
        settings.hiddenCategoryIds.contains(event.category.id) ||
        // A misread imported category still names its id (#1534).
        (EventCategory.isImportedId(event.category.label) &&
            settings.hiddenCategoryIds.contains(event.category.label))) {
      return false;
    }
    if (event.holiday && !settings.calendarShowHolidays) {
      return false;
    }
    return true;
  }

  /// Same per-event following-day rule as the app's month view (#791).
  static DateTime _lastDisplayDay(CalendarEvent event) =>
      !event.allDay && !event.showOvernightOnFollowingDays
      ? _dateOnly(event.startAt)
      : _dateOnly(
          event.lms != null && event.startAt == event.endAt
              ? event.endAt
              : event.endAt.subtract(const Duration(microseconds: 1)),
        );

  static Map<String, List<CalendarEvent>> _eventsByDay(
    List<CalendarEvent> events,
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    final result = <String, List<CalendarEvent>>{};
    for (final event in events) {
      var cursor = _dateOnly(event.startAt);
      if (cursor.isBefore(rangeStart)) {
        cursor = rangeStart;
      }
      var eventEnd = _lastDisplayDay(event);
      final lastRangeDay = calendarDayAfter(rangeEnd, -1);
      if (eventEnd.isAfter(lastRangeDay)) {
        eventEnd = lastRangeDay;
      }
      while (!cursor.isAfter(eventEnd)) {
        result.putIfAbsent(_dateKey(cursor), () => []).add(event);
        cursor = calendarDayAfter(cursor, 1);
      }
    }
    for (final dayEvents in result.values) {
      dayEvents.sort((left, right) {
        if (left.holiday != right.holiday) {
          return left.holiday ? -1 : 1;
        }
        if (left.allDay != right.allDay) {
          return left.allDay ? -1 : 1;
        }
        return left.startAt.compareTo(right.startAt);
      });
    }
    return result;
  }

  static Map<String, Object?> _eventJson(
    CalendarEvent event,
    AppLocalizations localizations,
    AppSettings settings,
    String title,
  ) {
    return {
      'id': event.occurrenceId ?? event.id,
      'eventId': event.id,
      'title': title,
      'timeLabel': event.allDay
          ? localizations.text('종일')
          : calendarTimeLabel(
              event.startAt,
              locale: localizations.locale.toLanguageTag(),
              use24HourTime: settings.use24HourTime,
            ),
      'color': event.colorValue,
      'startAt': event.startAt.millisecondsSinceEpoch,
      'endAt': event.endAt.millisecondsSinceEpoch,
      'allDay': event.allDay,
      'completed': event.completed,
      'holiday': event.holiday,
      // Only non-repeating events have system alarms. The iOS widget completes
      // these through the app, which owns the alarm (#1351).
      if (event.alarmEnabled && !event.isRecurring) 'alarm': true,
    };
  }

  static DateTime _dateOnly(DateTime value) {
    return DateTime(value.year, value.month, value.day);
  }

  static String _dateKey(DateTime value) {
    return '${value.year}-${_two(value.month)}-${_two(value.day)}';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}

class CalendarWidgetLaunchTarget {
  const CalendarWidgetLaunchTarget({this.eventId, this.date});

  final String? eventId;

  /// Local calendar day of the tapped cell or occurrence.
  final DateTime? date;

  static CalendarWidgetLaunchTarget? fromMap(Map<Object?, Object?> map) {
    final rawId = map['eventId'];
    final eventId = rawId is String && rawId.isNotEmpty ? rawId : null;
    final rawDate = map['date'];
    final match = rawDate is String
        ? RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(rawDate)
        : null;
    final date = match == null
        ? null
        : DateTime(
            int.parse(match.group(1)!),
            int.parse(match.group(2)!),
            int.parse(match.group(3)!),
          );
    if (eventId == null && date == null) return null;
    return CalendarWidgetLaunchTarget(eventId: eventId, date: date);
  }
}

class CalendarWidgetTodoAction {
  const CalendarWidgetTodoAction({
    required this.token,
    required this.eventId,
    required this.completed,
    this.occurrenceId,
  });

  final String token;
  final String eventId;
  final bool completed;
  final String? occurrenceId;

  CalendarEvent? targetFor(CalendarEvent source) {
    final key = occurrenceId;
    if (!source.recurrence.isRepeating) {
      return key == null || key.isEmpty || key == source.id ? source : null;
    }
    // Legacy actions have no occurrence information. Never guess today's date
    // or treat a widget tap as an instruction to complete an entire series.
    if (key == null || !key.startsWith('${source.id}@')) return null;
    final start = DateTime.tryParse(key.substring(source.id.length + 1));
    if (start == null) return null;
    return source.copyWith(
      occurrenceId: key,
      startAt: start,
      endAt: calendarEventEndForStart(source, start),
    );
  }

  static CalendarWidgetTodoAction? fromMap(Map<Object?, Object?> map) {
    final token = map['token'];
    final eventId = map['eventId'];
    final completed = map['completed'];
    if (token is! String || eventId is! String || completed is! bool) {
      return null;
    }
    return CalendarWidgetTodoAction(
      token: token,
      eventId: eventId,
      completed: completed,
      occurrenceId: map['occurrenceId'] is String
          ? map['occurrenceId'] as String
          : null,
    );
  }
}

/// A widget completion already cancelled its occurrence's pending reminders and
/// its event's alarms natively (#1266, #1351). Once the app has applied the queued actions, an event a
/// completion left incomplete (a no-op, a stale occurrence, a later
/// un-complete, the other occurrences of a series) gets them back.
Future<void> restoreRemindersAfterWidgetCompletions({
  required List<CalendarWidgetTodoAction> actions,
  required List<String> acknowledged,
  required Future<CalendarEvent?> Function(String id) findEvent,
  required NotificationService notificationService,
  required AlarmService alarmService,
}) async {
  final eventIds = {
    for (final action in actions)
      if (action.completed && acknowledged.contains(action.token))
        action.eventId,
  };
  for (final eventId in eventIds) {
    final event = await findEvent(eventId);
    if (event == null || event.isDeleted || event.completed) continue;
    try {
      await notificationService.scheduleEventReminder(event);
    } on Object {
      // The next full reconciliation schedules it again.
    }
    try {
      await reconcileEventAlarm(alarmService, event);
    } on Object {
      // The next full reconciliation schedules it again.
    }
  }
}

Map<String, Object?> _designJson(DailyDesign design) {
  final light = DailyDesignTokens.forDesign(design, Brightness.light);
  final dark = DailyDesignTokens.forDesign(design, Brightness.dark);
  return {
    'markLight': light.mark.toARGB32(),
    'onMarkLight': light.onMark.toARGB32(),
    'markDark': dark.mark.toARGB32(),
    'onMarkDark': dark.onMark.toARGB32(),
  };
}
