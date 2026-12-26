import 'package:flutter/foundation.dart';

import '../../features/events/data/recurrence_expander.dart';
import '../calendar/calendar_event_movement.dart';
import '../settings/app_settings.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/recurrence_rule.dart';

/// 일정에 저장된 알림 시각. LMS 과제는 LMS 설정 화면의 마감 알림이 더해진다.
/// 완료된 일정은 호출하기 전에 이미 제외된다.
List<int> effectiveReminderMinutes(
  CalendarEvent event,
  AppSettings settings, {
  required DateTime now,
}) {
  if (event.lms?.activityType != 'assignment') {
    return event.reminderMinutesBeforeList;
  }
  // 이미 지난 설정 시각은 마감 시각으로 몰아서 알리지 않고 건너뛴다.
  return normalizeReminderMinutes([
    ...event.reminderMinutesBeforeList,
    ...settings.lmsDueReminder.minutesBefore.where(
      (minutes) => event.startAt.subtract(Duration(minutes: minutes)).isAfter(now),
    ),
  ]);
}

enum ReminderDeliveryType { none, immediate, scheduled }

class ReminderDeliveryPlan {
  const ReminderDeliveryPlan._(this.type, this.deliverAt);

  const ReminderDeliveryPlan.none() : this._(ReminderDeliveryType.none, null);

  const ReminderDeliveryPlan.immediate(DateTime deliverAt)
    : this._(ReminderDeliveryType.immediate, deliverAt);

  const ReminderDeliveryPlan.scheduled(DateTime deliverAt)
    : this._(ReminderDeliveryType.scheduled, deliverAt);

  final ReminderDeliveryType type;
  final DateTime? deliverAt;
}

/// Whether a reminder whose own time has passed is sent at [base], the start of
/// the event, instead.
///
/// Only one of an event's [reminders] is, and only when nothing else covers it:
/// a reminder at the start itself, or its own delivery, which [fired] reports
/// for a reminder time.
bool movesPassedReminderToStart({
  required int reminderMinutes,
  required List<int> reminders,
  required DateTime base,
  required DateTime now,
  required bool Function(DateTime reminderAt) fired,
}) {
  if (reminders.contains(0)) return false;
  for (final minutes in reminders) {
    final at = base.subtract(Duration(minutes: minutes));
    if (!at.isAfter(now) && !fired(at)) return minutes == reminderMinutes;
  }
  return false;
}

ReminderDeliveryPlan resolveReminderDeliveryPlan({
  required DateTime reminderAt,
  required DateTime fallbackAt,
  required DateTime eventEndAt,
  required DateTime now,
  required bool allowImmediate,
  Duration dueGrace = const Duration(minutes: 2),
  bool Function()? fallbackAllowed,
}) {
  if (reminderAt.isAfter(now)) {
    return ReminderDeliveryPlan.scheduled(reminderAt);
  }

  if (allowImmediate && eventEndAt.isAfter(now)) {
    return ReminderDeliveryPlan.immediate(reminderAt);
  }

  if (fallbackAt.isAfter(now)) {
    return fallbackAllowed?.call() ?? true
        ? ReminderDeliveryPlan.scheduled(fallbackAt)
        : const ReminderDeliveryPlan.none();
  }

  if (allowImmediate && now.difference(fallbackAt) <= dueGrace) {
    return ReminderDeliveryPlan.immediate(fallbackAt);
  }

  return const ReminderDeliveryPlan.none();
}

/// Upcoming reminders kept scheduled per repeating event and reminder offset.
///
/// Notification requests are single shots (Windows has no repeating trigger and
/// an OS trigger cannot honour count, until or excluded dates), and iOS keeps
/// only 64 pending requests, so a repeating event keeps its next few
/// occurrences. They are refilled whenever the app starts, the event changes or
/// a sync restores it.
const recurringReminderSlotsPerOffset = 8;

class RecurringReminderRequest {
  const RecurringReminderRequest({
    required this.slot,
    required this.occurrence,
    required this.base,
    required this.plan,
  });

  /// 0-based position among the upcoming requests; keys the notification id.
  final int slot;
  final CalendarEvent occurrence;

  /// Start of the occurrence (or the all-day reminder time) the offset counts from.
  final DateTime base;
  final ReminderDeliveryPlan plan;
}

/// The next reminders of a repeating [event] for one [reminderMinutes] offset.
///
/// Occurrences come from the same expander the calendar uses, so count, until,
/// excluded dates and month-end rules match what the user sees.
List<RecurringReminderRequest> planRecurringReminders({
  required CalendarEvent event,
  required int reminderMinutes,
  required DateTime Function(CalendarEvent occurrence) baseTime,
  required DateTime now,
  required bool allowImmediate,
  Duration dueGrace = const Duration(minutes: 2),
  int slots = recurringReminderSlotsPerOffset,
  List<int> probeDays = recurringReminderProbeDays,
  bool Function(CalendarEvent occurrence, DateTime base)? fallbackAllowed,
  bool Function(CalendarEvent occurrence, DateTime reminderAt)? fired,
}) {
  if (slots <= 0) return <RecurringReminderRequest>[];
  List<CalendarEvent> expand(int days) {
    final occurrences = RecurrenceExpander().expand(
      event,
      now.subtract(event.duration + const Duration(days: 2)),
      now.add(Duration(days: days)),
    )..sort((a, b) => a.startAt.compareTo(b.startAt));
    debugRecurringReminderOccurrences += occurrences.length;
    return occurrences;
  }

  List<RecurringReminderRequest> plan(List<CalendarEvent> occurrences) {
    final requests = <RecurringReminderRequest>[];
    for (final occurrence in occurrences) {
      final base = baseTime(occurrence);
      final reminderAt = base.subtract(Duration(minutes: reminderMinutes));
      final plan = resolveReminderDeliveryPlan(
        reminderAt: reminderAt,
        fallbackAt: base,
        eventEndAt: occurrence.endAt,
        now: now,
        allowImmediate:
            allowImmediate && !(fired?.call(occurrence, reminderAt) ?? false),
        dueGrace: dueGrace,
        fallbackAllowed: fallbackAllowed == null
            ? null
            : () => fallbackAllowed(occurrence, base),
      );
      if (plan.type == ReminderDeliveryType.none) continue;
      requests.add(
        RecurringReminderRequest(
          slot: requests.length,
          occurrence: occurrence,
          base: base,
          plan: plan,
        ),
      );
      if (requests.length >= slots) break;
    }
    return requests;
  }

  // A shorter window from the same start yields the start-ordered prefix of a
  // wider one, so once it already holds [slots] reminders every wider search
  // below would pick exactly the same ones.
  for (final days in probeDays) {
    final requests = plan(expand(days));
    if (requests.length >= slots) return requests;
  }
  // Widen the search until a valid reminder exists, so a series whose next
  // occurrence is years away (yearly, multi-year interval) keeps its reminder.
  var occurrences = <CalendarEvent>[];
  for (final days in const [800, 3700, 36600]) {
    occurrences = expand(days);
    final hasUpcoming = occurrences.any(
      (o) =>
          baseTime(o).isAfter(now.subtract(dueGrace)) || o.endAt.isAfter(now),
    );
    if (hasUpcoming) break;
  }
  return plan(occurrences);
}

/// Short windows tried before the full 800-day search: a month covers the
/// default slots of a daily series, four months those of a weekly one.
const recurringReminderProbeDays = [32, 128];

/// Occurrences expanded by [planRecurringReminders]; tests measure work with it.
@visibleForTesting
int debugRecurringReminderOccurrences = 0;

/// The next D-day reminder of a repeating [event] for one day [offset]
/// (negative before the occurrence, positive after it): the first occurrence
/// whose reminder time [at] is still ahead (#1500).
///
/// An offset counts only while it is shorter than the distance to the
/// neighbouring repeat, so a reminder never falls on or past another
/// occurrence: a daily series sends D-day only, a weekly one D-3, D-1 and
/// D-day. Excluded and completed dates still count as repeats here, otherwise
/// completing one week would add a D-7 to the next.
({CalendarEvent occurrence, DateTime at})? nextRecurringDdayReminder({
  required CalendarEvent event,
  required int offset,
  required DateTime Function(CalendarEvent occurrence) at,
  required DateTime now,
}) {
  final rule = event.recurrence;
  final distance = offset.abs();
  final interval = rule.interval < 1 ? 1 : rule.interval;
  // Weekly repeats are never further apart than this, with weekdays or not;
  // a rule limited to some months or dates can skip weeks.
  if (rule.frequency == RecurrenceFrequency.weekly &&
          rule.byMonth.isEmpty &&
          rule.byMonthDay.isEmpty &&
          rule.bySetPos.isEmpty &&
          distance >= 7 * interval ||
      rule.frequency == RecurrenceFrequency.daily &&
          !rule.hasDetails &&
          distance >= interval) {
    return null;
  }
  // Days after which the distances of a rule with conditions start over. Two of
  // them do not fit in 800 days for January and February of every third year.
  final cycleDays =
      interval *
      switch (rule.frequency) {
        _ when rule.byMonth.isNotEmpty => 366,
        RecurrenceFrequency.yearly => 366,
        RecurrenceFrequency.monthly => 31,
        _ => 7,
      };
  final longCycle = rule.hasDetails && cycleDays * 2 > 800;
  final repeats = event.copyWith(
    recurrence: rule.copyWith(
      excludedDates: const [],
      // Clearing exclusions also drops a week-start marker; keep its week.
      weekStart: rule.hasDetails ? rule.weekStartFor(event.startAt) : null,
    ),
  );
  final today = DateTime(now.year, now.month, now.day);
  final from = shiftCalendarDateByDays(today, -2 * distance - 1);
  // The same widening windows as [planRecurringReminders]: they reach a
  // series whose next occurrence is years away.
  for (final days in const [32, 128, 800, 3700, 36600]) {
    // The extra days show whether another repeat follows the last one.
    final to = shiftCalendarDateByDays(today, days);
    final occurrences = RecurrenceExpander().expand(
      repeats,
      from,
      shiftCalendarDateByDays(to, distance + 1),
    )..sort((a, b) => a.startAt.compareTo(b.startAt));
    debugRecurringReminderOccurrences += occurrences.length;
    var upcoming = false;
    for (final (index, occurrence) in occurrences.indexed) {
      if (!occurrence.startAt.isBefore(to)) break;
      final time = at(occurrence);
      if (!time.isAfter(now) || rule.excludes(occurrence.startAt)) continue;
      upcoming = true;
      // The first repeat has none before it; the next one tells how often the
      // series repeats.
      final neighbour =
          offset > 0 || occurrence.startAt.isAtSameMomentAs(event.startAt)
          ? index + 1
          : index - 1;
      if (neighbour < 0 ||
          neighbour >= occurrences.length ||
          calendarDayDifference(
                occurrences[neighbour].startAt,
                occurrence.startAt,
              ).abs() >
              distance) {
        return (occurrence: occurrence, at: time);
      }
    }
    // Repeats that exist but are all too close stay too close, once the window
    // shows every distance of the series.
    if (upcoming && days >= 800 && !longCycle) return null;
  }
  return null;
}
