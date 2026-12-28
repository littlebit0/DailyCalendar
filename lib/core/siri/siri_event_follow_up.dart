import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/coalescing_runner.dart';
import '../di/app_providers.dart';

/// Updates reminders, alarms, the briefing and widgets after Siri or a shortcut
/// changed an event in the shared database.
///
/// It needs no screen: iOS starts Daily in the background for a shortcut and
/// draws no frame there, so nothing in the widget tree runs until the user
/// opens the app (#1477).
class SiriEventFollowUp {
  SiriEventFollowUp(this._ref) {
    if (!isSupported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'eventsChanged') await request(showFailure: true);
    });
    _ref.onDispose(() => _channel.setMethodCallHandler(null));
  }

  static const _channel = MethodChannel('daily/siri_event_changes');

  // Only the iOS and macOS runners register daily/siri_event_changes.
  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  final Ref _ref;
  late final _runner = CoalescingRunner(() {
    final showFailure = _showFailure;
    _showFailure = false;
    return _process(showFailure);
  });
  var _showFailure = false;
  var _databaseReady = false;

  /// Shows a failure to the user; set while the calendar is on screen. Without
  /// it the Drive upload also waits: opening the calendar syncs anyway.
  void Function(String message)? onFailure;

  Future<void> request({bool showFailure = false}) {
    if (!isSupported) return Future.value();
    _showFailure = _showFailure || showFailure;
    return _runner.request();
  }

  /// A briefing that failed after a Siri change. It is retried on its own: the
  /// change itself is done, and reading it again would show a due reminder
  /// twice. A new start of the app rebuilds the briefing anyway.
  var _briefingPending = false;

  Future<void> _process(bool showFailure) async {
    void fail(String message) {
      if (showFailure) onFailure?.call(message);
    }

    try {
      final rawChanges = await _channel.invokeListMethod<Object?>(
        'pendingChanges',
      );
      if (rawChanges == null || rawChanges.isEmpty) {
        if (_briefingPending) await _updateBriefing(fail);
        return;
      }
      final changes = rawChanges
          .whereType<Map<Object?, Object?>>()
          .map(_SiriEventChange.fromMap)
          .whereType<_SiriEventChange>()
          .toList();
      if (changes.isEmpty) return;
      // The calendar opens only after the same two checks.
      if (onFailure == null) {
        if (!_ref.read(settingsRepositoryProvider).load().onboardingCompleted) {
          return;
        }
        if (!_databaseReady) {
          await _ref
              .read(todoDatabaseMigrationServiceProvider)
              .migrateIfNeeded();
          _databaseReady = true;
        }
      }

      _ref.read(reloadEventsWrittenOutsideProvider)();
      final repository = _ref.read(visibleEventRepositoryProvider);
      final notificationService = _ref.read(notificationServiceProvider);
      final alarmService = _ref.read(alarmServiceProvider);
      for (final change in changes) {
        final event = await repository.findById(change.eventId);
        await notificationService.cancelEventReminder(
          change.eventId,
          reminderMinutesBeforeList: {
            ...change.reminderMinutesBefore,
            ...?event?.reminderMinutesBeforeList,
          }.toList(),
        );
        final live = event != null && !event.isDeleted;
        try {
          if (live) {
            await notificationService.scheduleEventReminder(
              event,
              allowImmediate: true,
            );
          }
        } finally {
          // A reminder failure must not keep an alarm the edit turned off.
          if (live) {
            await alarmService.scheduleEventAlarm(event);
          } else {
            await alarmService.cancelEventAlarm(change.eventId);
          }
        }
      }
      await _updateBriefing(fail);
      await _ref.read(calendarWidgetServiceProvider).refresh();
      await _channel.invokeMethod<void>('acknowledgeChanges', {
        'tokens': changes.map((change) => change.token).toList(),
      });
      if (onFailure == null) return;
      try {
        await _ref.read(googleDriveSyncServiceProvider).syncPendingChangesNow();
      } catch (error, stackTrace) {
        // The event remains sync_status=pending, so Drive retry is independent
        // from the completed local notification/alarm/widget reconciliation.
        debugPrint('Siri event Drive sync deferred: $error\n$stackTrace');
        fail('일정은 저장했어요. 연결되면 다른 기기에도 반영돼요.');
      }
    } catch (error, stackTrace) {
      debugPrint('Siri event follow-up failed: $error\n$stackTrace');
      fail('일정은 저장했어요. 다른 기기에는 조금 뒤에 반영돼요.');
    }
  }

  /// The briefing's text is written when it is scheduled, so one pass over the
  /// changes needs one new briefing.
  Future<void> _updateBriefing(void Function(String message) fail) async {
    final settings = _ref.read(appSettingsProvider);
    _briefingPending = settings.morningBriefingEnabled;
    if (!_briefingPending) return;
    try {
      await _ref
          .read(notificationServiceProvider)
          .scheduleMorningBriefing(
            hour: settings.morningBriefingHour,
            minute: settings.morningBriefingMinute,
          );
      _briefingPending = false;
    } on Object catch (error, stackTrace) {
      debugPrint('Siri event briefing deferred: $error\n$stackTrace');
      fail('일정 변경은 저장했어요. 알림이나 다른 기기 반영을 일부 마치지 못했어요.');
    }
  }
}

final siriEventFollowUpProvider = Provider<SiriEventFollowUp>(
  SiriEventFollowUp.new,
);

class _SiriEventChange {
  const _SiriEventChange({
    required this.token,
    required this.eventId,
    required this.reminderMinutesBefore,
  });

  final String token;
  final String eventId;
  final List<int> reminderMinutesBefore;

  static _SiriEventChange? fromMap(Map<Object?, Object?> map) {
    final token = map['token'];
    final eventId = map['eventId'];
    if (token is! String || eventId is! String) return null;
    return _SiriEventChange(
      token: token,
      eventId: eventId,
      reminderMinutesBefore:
          (map['reminderMinutesBefore'] as List<Object?>? ?? const [])
              .whereType<num>()
              .map((value) => value.toInt())
              .toList(),
    );
  }
}
