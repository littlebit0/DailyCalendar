import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../features/events/domain/calendar_event.dart';
import 'alarm_service.dart';

class NativeAlarmService implements AlarmService, ReconciliableAlarmService {
  NativeAlarmService({
    MethodChannel? channel,
    this.onAlarmScheduled,
    this.localeTag,
  }) : _channel =
           channel ??
           MethodChannel(
             defaultTargetPlatform == TargetPlatform.android
                 ? 'daily/android_alarms'
                 : 'daily/alarm_kit',
           );

  /// Android 14: every alarm permission but the full-screen one. A new alarm
  /// still needs that one, so for the user this is [notDetermined]; an event
  /// that already has an alarm keeps it with its new content (#1479).
  static const _fullScreenOff = 'fullScreenOff';

  final MethodChannel _channel;
  final Future<void> Function(CalendarEvent)? onAlarmScheduled;

  /// The app language tag for the alarm's fixed wording (snooze, stop).
  final String Function()? localeTag;

  bool get _isSupportedPlatform =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<AlarmAuthorizationState> authorizationState() async {
    if (!_isSupportedPlatform) {
      return AlarmAuthorizationState.unsupported;
    }
    final value = await _channel.invokeMethod<String>('authorizationState');
    return _stateFromName(value);
  }

  @override
  Future<AlarmAuthorizationState> requestAuthorization({
    bool openSettings = false,
  }) async {
    if (!_isSupportedPlatform) {
      return AlarmAuthorizationState.unsupported;
    }
    final value = await _channel.invokeMethod<String>(
      'requestAuthorization',
      defaultTargetPlatform == TargetPlatform.android
          ? {'openSettings': openSettings}
          : null,
    );
    return _stateFromName(value);
  }

  @override
  Future<void> scheduleEventAlarm(CalendarEvent event) => _schedule(event);

  @override
  Future<void> reconcileEventAlarm(CalendarEvent event) =>
      _schedule(event, reconcile: true);

  Future<void> _schedule(CalendarEvent event, {bool reconcile = false}) async {
    if (!_isSupportedPlatform) return;
    // Callers no longer cancel before scheduling (#924): the native side
    // replaces the previous alarms only after the new ones are scheduled, so
    // every path that does not reach it removes them here instead.
    Future<void> clear() async {
      if (!reconcile) await cancelEventAlarm(event.id);
    }

    if (!event.alarmEnabled ||
        event.completed ||
        event.isRecurring ||
        event.isDeleted ||
        event.systemEvent ||
        event.readOnly) {
      return clear();
    }
    final state = await _channel.invokeMethod<String>('authorizationState');
    if (state != 'authorized' && state != _fullScreenOff) return clear();
    // One native alarm per fire time. Passed times are not scheduled; on
    // reconcile they are still sent so a ringing or snoozed alarm is kept.
    final now = DateTime.now();
    final fireTimes = [
      for (final fireAt in event.alarmFireTimes)
        if (reconcile || fireAt.isAfter(now)) fireAt.millisecondsSinceEpoch,
    ];
    if (fireTimes.isEmpty) {
      return clear();
    }
    final scheduled = await _channel
        .invokeMethod<bool>(reconcile ? 'reconcile' : 'schedule', {
          'eventId': event.id,
          'title': event.title,
          'memo': event.memo,
          'fireAtMillisecondsList': fireTimes,
          'snoozeMinutes': 10,
          if (localeTag != null) 'localeTag': localeTag!(),
        });
    if (scheduled == true) await onAlarmScheduled?.call(event);
  }

  @override
  Future<void> cancelEventAlarm(String eventId) async {
    if (!_isSupportedPlatform || eventId.trim().isEmpty) {
      return;
    }
    await _channel.invokeMethod<void>('cancel', {'eventId': eventId});
  }

  @override
  Future<void> cancelAllEventAlarms() async {
    if (!_isSupportedPlatform) {
      return;
    }
    await _channel.invokeMethod<void>('cancelAll');
  }

  AlarmAuthorizationState _stateFromName(String? value) {
    return switch (value) {
      'authorized' => AlarmAuthorizationState.authorized,
      'denied' => AlarmAuthorizationState.denied,
      'notDetermined' ||
      _fullScreenOff => AlarmAuthorizationState.notDetermined,
      _ => AlarmAuthorizationState.unsupported,
    };
  }
}
