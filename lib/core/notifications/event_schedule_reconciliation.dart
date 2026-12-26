import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_repository.dart';
import '../alarms/alarm_service.dart';
import 'local_notification_service.dart';
import 'notification_service.dart';

/// Rebuilds the reminders and alarms of every stored event from its current
/// state, for example at app start or after another account signed in.
///
/// The list is read once, but it can be long: an event deleted, completed or
/// moved while this runs is reread after its turn and rebuilt again, so old
/// values never stay scheduled. One failing event does not stop the others;
/// it is handed to [onEventFailure] for a later retry.
Future<void> reconcileEventSchedules({
  required EventRepository repository,
  required NotificationService notificationService,
  required AlarmService alarmService,
  required String? Function() currentOwner,
  required Future<void> Function(CalendarEvent event) onEventFailure,
}) => runNotificationReconciliation(() async {
  for (final listed in await repository.allEventsForSync()) {
    var event = listed;
    try {
      while (true) {
        await _reconcileEvent(
          event,
          notificationService: notificationService,
          alarmService: alarmService,
          owner: currentOwner(),
        );
        final latest = await repository.findById(event.id);
        if (latest == null) {
          if (event.isDeleted) break;
          event = event.copyWith(deletedAt: DateTime.now());
        } else if (latest.updatedAt == event.updatedAt &&
            latest.deletedAt == event.deletedAt &&
            latest.completed == event.completed) {
          break;
        } else {
          event = latest;
        }
      }
    } on Object {
      if (!event.isVisibleToOwner(currentOwner())) continue;
      try {
        await onEventFailure(event);
      } on Object {
        // Without the record the next full rebuild is the retry.
      }
    }
  }
});

Future<void> _reconcileEvent(
  CalendarEvent event, {
  required NotificationService notificationService,
  required AlarmService alarmService,
  required String? owner,
}) async {
  // App Intents writes outside EventCommandService, so first remove every
  // previous reservation for the event before applying its current state.
  await notificationService.cancelEventReminder(
    event.id,
    reminderMinutesBeforeList: event.reminderMinutesBeforeList,
  );
  if (event.isDeleted || !event.isVisibleToOwner(owner)) {
    await alarmService.cancelEventAlarm(event.id);
    return;
  }
  await notificationService.scheduleEventReminder(event);
  await reconcileEventAlarm(alarmService, event);
}
