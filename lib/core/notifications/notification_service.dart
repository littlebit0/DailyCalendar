import '../../features/events/domain/calendar_event.dart';

abstract interface class NotificationService {
  Future<void> initialize();

  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  });

  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  });

  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  });

  Future<void> cancelMorningBriefing();
}

/// A service that can ask for the system permission. The app asks only where
/// the user turns reminders on, never at start (#1412).
abstract interface class NotificationPermissionRequester {
  /// Returns true when the permission was off and the user has just allowed it.
  Future<bool> requestPermission();
}

/// A service that can tell when a semester pass goes on sale again.
abstract interface class SemesterReminderScheduler {
  /// Replaces the scheduled ones by [starts], at most two.
  Future<void> scheduleSemesterReminders(List<DateTime> starts);
}
