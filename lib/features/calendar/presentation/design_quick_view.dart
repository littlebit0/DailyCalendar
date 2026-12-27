import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/time/calendar_clock.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/design_event_row.dart';
import '../application/calendar_day_events.dart';
import '../widgets/calendar_week_strip.dart';
import 'calendar_load_error.dart';
import 'calendar_quick_view.dart';

/// The days of [month] that have events, each event once on its first day in
/// the month.
Map<DateTime, List<CalendarEvent>> quickViewDays(
  Iterable<CalendarEvent> events,
  DateTime month,
  AppSettings settings,
) {
  final start = DateTime(month.year, month.month);
  final end = DateTime(month.year, month.month + 1);
  final byDay = <DateTime, List<CalendarEvent>>{};
  for (final event in events) {
    if (!event.overlaps(start, end)) continue;
    final first = event.startAt.isBefore(start) ? start : event.startAt;
    byDay.putIfAbsent(calendarDateOnly(first), () => []).add(event);
  }
  final categoryOrder = [
    for (final category in settings.categories) category.id,
  ];
  return {
    for (final day in byDay.keys.toList()..sort())
      day: sortedCalendarEvents(
        byDay[day]!,
        priority: settings.calendarEventSortPriority,
        categoryOrder: categoryOrder,
      ),
  };
}

/// The redesigned quick view: the month as one list of days, opened at today.
class DesignQuickView extends ConsumerWidget {
  const DesignQuickView({
    super.key,
    required this.settings,
    required this.query,
    required this.month,
  });

  final AppSettings settings;
  final String query;
  final DateTime month;

  static const _todayKey = ValueKey('quick-view-from-today');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = calendarMonthRange(month, settings.weekStartsOnMonday);
    final tokens = DailyDesignTokens.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return ColoredBox(
      color: tokens.background,
      child: ref
          .watch(eventsInRangeProvider(range))
          .when(
            skipLoadingOnReload: true,
            error: (error, stackTrace) => CalendarLoadError(range: range),
            loading: () => const Center(child: CircularProgressIndicator()),
            data: (events) {
              final days = quickViewDays(
                filterVisibleCalendarEvents(events, settings, query),
                month,
                settings,
              );
              final count = days.values.fold<int>(
                0,
                (sum, items) =>
                    sum + items.where((event) => !event.holiday).length,
              );
              final today = CalendarClock.todayOf(context);
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Text(
                          context.tr(
                            '{month} · 일정 {count}개',
                            args: {
                              'month': DateFormat.yMMMM(locale).format(month),
                              'count': count,
                            },
                          ),
                          style: TextStyle(fontSize: 15, color: tokens.sub),
                        ),
                      ),
                      Expanded(
                        child: days.isEmpty
                            ? _empty(context)
                            : LayoutBuilder(
                                builder: (context, box) {
                                  final past = query.trim().isEmpty
                                      ? _pastDays(days, today, box.maxHeight)
                                      : const <DateTime>[];
                                  final rest = days.keys
                                      .skip(past.length)
                                      .toList();
                                  return CustomScrollView(
                                    key: const ValueKey('quick-view-list'),
                                    primary: false,
                                    center: past.isEmpty ? null : _todayKey,
                                    slivers: [
                                      if (past.isNotEmpty)
                                        // Before the center, slivers grow upward.
                                        _days(context, days, [
                                          ...past.reversed,
                                        ]),
                                      _days(
                                        context,
                                        days,
                                        rest,
                                        key: _todayKey,
                                      ),
                                      SliverPadding(
                                        padding: EdgeInsets.only(
                                          bottom:
                                              MediaQuery.paddingOf(
                                                context,
                                              ).bottom +
                                              16,
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
    );
  }

  /// Days before [today] that wait above the first screen. Fewer of them do
  /// when the days left cannot fill [height].
  List<DateTime> _pastDays(
    Map<DateTime, List<CalendarEvent>> days,
    DateTime today,
    double height,
  ) {
    final past = days.keys.where((day) => day.isBefore(today)).toList();
    double heightOf(DateTime day) =>
        17.0 + math.max(48, 52 * days[day]!.length);
    var filled = days.keys
        .skip(past.length)
        .map(heightOf)
        .fold(0.0, (a, b) => a + b);
    while (past.isNotEmpty && filled < height) {
      filled += heightOf(past.removeLast());
    }
    return past;
  }

  Widget _empty(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.event_available_outlined,
          size: 48,
          color: DailyUi.tertiaryText(context),
        ),
        const SizedBox(height: 12),
        Text(
          context.tr('일정이 없어요.'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );

  Widget _days(
    BuildContext context,
    Map<DateTime, List<CalendarEvent>> events,
    List<DateTime> days, {
    Key? key,
  }) => SliverPadding(
    key: key,
    padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
    sliver: SliverList.builder(
      itemCount: days.length,
      itemBuilder: (context, index) => DesignDayBlock(
        day: days[index],
        child: Column(
          children: [
            for (final event in events[days[index]]!)
              DesignEventRow(
                key: ValueKey('quick-todo-${event.occurrenceId ?? event.id}'),
                tapKey: ValueKey(
                  'quick-todo-open-${event.occurrenceId ?? event.id}',
                ),
                event: event,
                onTap: () => showQuickEventDetails(context, event),
              ),
          ],
        ),
      ),
    ),
  );
}
