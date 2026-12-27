import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/event_time_label.dart';
import '../../../core/calendar/calendar_period_label.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/theme/event_completion_style.dart';
import '../../../core/time/calendar_clock.dart';
import '../domain/calendar_event.dart';
import 'event_completion_action.dart';
import 'lms_event_status.dart';

/// Month and day, with the year when it is not this one.
String designDateLabel(BuildContext context, DateTime date) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  return (date.year == CalendarClock.todayOf(context).year
          ? DateFormat.MMMd(locale)
          : DateFormat.yMMMd(locale))
      .format(date);
}

/// The last calendar day [event] covers; its end is exclusive.
DateTime eventLastDay(CalendarEvent event) {
  final end = event.endAt.isAfter(event.startAt)
      ? event.endAt.subtract(const Duration(microseconds: 1))
      : event.startAt;
  return DateTime(end.year, end.month, end.day);
}

int eventDayCount(CalendarEvent event) =>
    calendarDayDifference(eventLastDay(event), event.startAt) + 1;

/// Whether the redesigned screens draw [event] as a line across its days
/// instead of a row in each of them. A meeting that ends after midnight is
/// still a row.
bool isLastingEvent(CalendarEvent event) =>
    eventDayCount(event) > (event.allDay ? 1 : 2) &&
    (event.allDay || event.showOvernightOnFollowingDays);

bool isAcademicEvent(CalendarEvent event) =>
    event.category.id.startsWith('academic_');

/// Whether [event] comes from the school rather than from the user.
bool isSchoolEvent(CalendarEvent event) =>
    isAcademicEvent(event) ||
    event.lms != null ||
    event.category.id == 'timetable';

/// One line under a title: when, where, school status and category.
String designEventMeta(
  BuildContext context,
  CalendarEvent event, {
  bool alwaysCategory = false,
  bool besideTime = false,
}) {
  if (event.holiday) return context.tr('공휴일');
  final lms = event.lms;
  final location = event.location?.trim() ?? '';
  final timed = !event.allDay && lms?.dueAt == null && !isLastingEvent(event);
  return [
    if (event.showDday)
      calendarDdayLabel(event.startAt, CalendarClock.todayOf(context)),
    // The start is already in the column before the title.
    if (besideTime && timed) ...[
      if (event.endAt.isAfter(event.startAt))
        context.tr(
          '{date}까지',
          args: {'date': eventTimeLabel(context, event.endAt)},
        ),
    ] else if (lms?.dueAt != null)
      context.tr(
        '{time} 마감',
        args: {'time': eventTimeLabel(context, event.startAt)},
      )
    else if (isLastingEvent(event)) ...[
      context.tr(
        '{date}까지',
        args: {'date': designDateLabel(context, eventLastDay(event))},
      ),
      context.tr('{count}일', args: {'count': eventDayCount(event)}),
    ] else if (event.allDay) ...[
      if (!besideTime) context.tr('종일'),
    ] else if (event.endAt.isAfter(event.startAt))
      '${eventTimeLabel(context, event.startAt)} – '
          '${eventTimeLabel(context, event.endAt)}'
    else
      eventTimeLabel(context, event.startAt),
    if (location.isNotEmpty) location,
    if (lms != null) ...lmsShortStatus(context, lms),
    if (alwaysCategory || (location.isEmpty && lms == null))
      context.l10n.categoryName(
        id: event.category.id,
        label: event.category.label,
      ),
  ].join(' · ');
}

TextStyle designTitleStyle(BuildContext context, {required bool completed}) {
  final tokens = DailyDesignTokens.of(context);
  final sub = tokens?.sub ?? DailyUi.secondaryText(context);
  return TextStyle(
    fontSize: 17,
    height: 1.3,
    letterSpacing: -0.3,
    fontWeight: FontWeight.w600,
    color: completed ? sub : Theme.of(context).colorScheme.onSurface,
    decoration: completed ? TextDecoration.lineThrough : null,
    decorationColor: sub,
  );
}

TextStyle designMetaStyle(BuildContext context) => TextStyle(
  fontSize: 13,
  height: 1.35,
  color: DailyUi.secondaryText(context),
);

/// The circle that completes an event with one tap.
class DesignCompletionCircle extends StatelessWidget {
  const DesignCompletionCircle({
    super.key,
    required this.event,
    this.onCompletedChanged,
  });

  final CalendarEvent event;
  final VoidCallback? onCompletedChanged;

  @override
  Widget build(BuildContext context) => EventCompletionAction(
    event: event,
    onCompletedChanged: (_) => onCompletedChanged?.call(),
    builder: (toggle) {
      if (toggle == null) return const SizedBox.shrink();
      final title = context.l10n.eventTitle(
        event.title,
        holiday: event.holiday,
      );
      return Semantics(
        button: true,
        checked: event.completed,
        label: '${context.tr(event.completed ? '미완료로 되돌리기' : '완료')}, $title',
        excludeSemantics: true,
        onTap: toggle,
        child: InkResponse(
          key: ValueKey('event-complete-${event.occurrenceId ?? event.id}'),
          onTap: toggle,
          radius: 22,
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: event.completed ? DailyUi.success : null,
                  border: event.completed
                      ? null
                      : Border.all(color: Color(event.colorValue), width: 2),
                ),
                child: event.completed
                    ? const Icon(Icons.check, size: 17, color: Colors.white)
                    : null,
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Title and one meta line, with the completion circle before or after them.
class DesignEventRow extends StatelessWidget {
  const DesignEventRow({
    super.key,
    required this.event,
    required this.onTap,
    this.tapKey,
    this.onCompletedChanged,
    this.circleFirst = false,
    this.alwaysCategory = false,
    this.trailing,
    this.minHeight = 48,
    this.completable = true,
    this.large = false,
    this.leading,
    this.leadingIsDate = false,
  });

  final CalendarEvent event;
  final VoidCallback? onTap;
  final Key? tapKey;

  /// For lists that do not follow the stored events.
  final VoidCallback? onCompletedChanged;
  final bool circleFirst;
  final bool alwaysCategory;
  final Widget? trailing;
  final double minHeight;

  /// False where the row does not follow the saved event.
  final bool completable;
  final bool large;

  /// Replaces the time in a column before the title.
  final String? leading;

  /// [leading] tells the day, so the line below the title keeps the time.
  final bool leadingIsDate;

  @override
  Widget build(BuildContext context) {
    final canComplete =
        completable && !event.readOnly && !event.holiday && !event.systemEvent;
    final tokens = DailyDesignTokens.of(context);
    // The two-pane design marks a row with a bar, after its time in a day list.
    final marked = tokens?.design == DailyDesign.twoPane;
    final circleFirst = this.circleFirst && !marked;
    return Row(
      children: [
        if (leading case final label?) _RowTime(label: label, width: 56),
        if (marked) ...[
          if (this.circleFirst)
            _RowTime(
              label: event.allDay
                  ? context.tr('종일')
                  : eventTimeLabel(context, event.startAt),
            )
          else
            const SizedBox(width: 2),
          Container(
            width: 3,
            height: 38,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: Color(event.colorValue),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
        if (circleFirst)
          canComplete
              ? DesignCompletionCircle(
                  event: event,
                  onCompletedChanged: onCompletedChanged,
                )
              : SizedBox.square(
                  dimension: 44,
                  child: Center(
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(event.colorValue),
                      ),
                    ),
                  ),
                ),
        Expanded(
          child: InkWell(
            key: tapKey,
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minHeight),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      context.l10n.eventTitle(
                        event.title,
                        holiday: event.holiday,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: designTitleStyle(
                        context,
                        completed: event.completed,
                      ).copyWith(fontSize: large ? 20 : null),
                    ),
                    Text(
                      designEventMeta(
                        context,
                        event,
                        alwaysCategory: alwaysCategory,
                        besideTime:
                            leading != null && !leadingIsDate ||
                            marked && this.circleFirst,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: designMetaStyle(
                        context,
                      ).copyWith(fontSize: large ? 15 : null),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!circleFirst && canComplete)
          DesignCompletionCircle(
            event: event,
            onCompletedChanged: onCompletedChanged,
          ),
        ?trailing,
      ],
    );
  }
}

/// When an event starts, in a column before its row.
class _RowTime extends StatelessWidget {
  const _RowTime({required this.label, this.width = 44});

  final String label;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 8, end: 8),
      child: SizedBox(
        width: MediaQuery.textScalerOf(
          context,
        ).scale(width).clamp(width, width * 1.6),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 15,
              letterSpacing: -0.3,
              fontWeight: FontWeight.w600,
              color: DailyUi.secondaryText(context),
            ),
          ),
        ),
      ),
    );
  }
}

/// A lasting event on one of its days: how far it is and when it ends.
class DesignLastingProgress extends ConsumerWidget {
  const DesignLastingProgress({
    super.key,
    required this.event,
    required this.day,
    required this.onTap,
  });

  final CalendarEvent event;
  final DateTime day;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appSettingsProvider);
    final total = eventDayCount(event);
    final passed = (calendarDayDifference(day, event.startAt) + 1).clamp(
      1,
      total,
    );
    final color = Color(event.colorValue);
    return InkWell(
      key: ValueKey('event-open-${event.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  context.l10n.eventTitle(event.title, holiday: event.holiday),
                  style: calendarEventCompletionStyle(
                    context,
                    const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                    completed: event.completed,
                    eventColor: color,
                  ),
                ),
                Text(
                  context.tr(
                    '{date}까지 · {total}일 중 {day}일째',
                    args: {
                      'date': designDateLabel(context, eventLastDay(event)),
                      'total': total,
                      'day': passed,
                    },
                  ),
                  style: designMetaStyle(context),
                ),
              ],
            ),
            const SizedBox(height: 5),
            ExcludeSemantics(
              child: SizedBox(
                height: 8,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(height: 2, color: color.withValues(alpha: 0.45)),
                    Align(
                      alignment: AlignmentDirectional(
                        total == 1 ? 1 : (passed - 1) / (total - 1) * 2 - 1,
                        0,
                      ),
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A lasting event as a short label: "강의평가 · 1월 5일까지".
class DesignLastingPill extends StatelessWidget {
  const DesignLastingPill({super.key, required this.event, this.onTap});

  final CalendarEvent event;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = Color(event.colorValue);
    final background = calendarEventBackgroundColor(
      context,
      color,
      completed: event.completed,
      categoryAlpha: 0.16,
    );
    return Material(
      color: background,
      shape: DailyDesignTokens.of(context)?.design == DailyDesign.scroll
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))
          : const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Text(
            '${context.l10n.eventTitle(event.title, holiday: event.holiday)} · '
            '${context.tr('{date}까지', args: {'date': designDateLabel(context, eventLastDay(event))})}',
            maxLines: 1,
            style: calendarEventCompletionStyle(
              context,
              const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
              ),
              completed: event.completed,
              eventColor: color,
              backgroundColor: background,
            ),
          ),
        ),
      ),
    );
  }
}

/// A day title over the marker of the scroll design.
class DesignHighlight extends StatelessWidget {
  const DesignHighlight({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = DailyDesignTokens.of(context)?.highlight;
    if (color == null) return child;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          left: -3,
          right: -3,
          child: Align(
            alignment: const Alignment(0, 0.94),
            child: FractionallySizedBox(
              heightFactor: 0.46,
              widthFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}
