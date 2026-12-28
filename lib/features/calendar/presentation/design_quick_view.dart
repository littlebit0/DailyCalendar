import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/calendar/calendar_event_span.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/calendar/event_time_label.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/time/calendar_clock.dart';
import '../../../core/widgets/reorder_slide.dart';
import '../../ads/day_list_ad.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/design_event_row.dart';
import '../application/calendar_day_events.dart';
import '../widgets/calendar_week_strip.dart';
import '../widgets/edge_pull.dart';
import '../widgets/semester_rail.dart';
import 'calendar_load_error.dart';
import 'calendar_quick_view.dart';

/// Where to put ads in a list: after each of these rows. They are at least a
/// [screen] apart, so that no two are in sight. The first one is [first] of a
/// screen down, or at the end of a shorter list.
///
/// The rows are at least as high as [heights]. With [upward], they go up from
/// where the list starts.
@visibleForTesting
Set<int> quickViewAdRows(
  List<double> heights, {
  required double screen,
  double first = 0.4,
  bool upward = false,
}) {
  final rows = <int>{};
  var next = screen * first;
  var place = 0.0;
  for (final (index, height) in heights.indexed) {
    final below = place + height;
    // Upward, the ad below a row is nearer to the start than the row.
    final ad = upward ? place : below;
    if (ad >= next) {
      rows.add(index);
      next = ad + screen;
    }
    place = below;
  }
  if (rows.isEmpty && !upward && heights.isNotEmpty) {
    rows.add(heights.length - 1);
  }
  return rows;
}

/// The days of [month] that have events, each event once on its first day in
/// the month.
Map<DateTime, List<CalendarEvent>> quickViewDays(
  Iterable<CalendarEvent> events,
  DateTime month,
  AppSettings settings,
) => _byFirstDay(
  events,
  DateTime(month.year, month.month),
  DateTime(month.year, month.month + 1),
  settings,
);

/// [events] of the days from [start] to [end], each on its first day there.
Map<DateTime, List<CalendarEvent>> _byFirstDay(
  Iterable<CalendarEvent> events,
  DateTime start,
  DateTime end,
  AppSettings settings,
) {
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

/// The quick view: the month as one list of days, opened at today.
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
    final tokens = DailyDesignTokens.of(context);
    final today = CalendarClock.todayOf(context);
    // The scroll design counts from today: this week, the next, then the rest.
    bool counts(DateTime month) =>
        tokens.design == DailyDesign.scroll &&
        query.trim().isEmpty &&
        month.year == today.year &&
        month.month == today.month;
    final upcoming = counts(month);
    final nextWeekEnd = calendarDayAfter(
      calendarWeekRange(today, settings.weekStartsOnMonday).end,
      7,
    );
    CalendarRange rangeOf(DateTime month) {
      final range = calendarMonthRange(month, settings.weekStartsOnMonday);
      return counts(month) && range.end.isBefore(nextWeekEnd)
          ? CalendarRange(range.start, nextWeekEnd)
          : range;
    }

    final range = rangeOf(month);
    // The months beside this one are read ahead, so that they come in filled.
    void readBeside(int direction) => ref.read(
      eventsInRangeProvider(
        rangeOf(DateTime(month.year, month.month + direction)),
      ),
    );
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
              readBeside(-1);
              readBeside(1);
              final visible = filterVisibleCalendarEvents(
                events,
                settings,
                query,
              );
              if (upcoming) {
                return _upcoming(context, visible, today, nextWeekEnd);
              }
              final monthDays = DateUtils.getDaysInMonth(
                month.year,
                month.month,
              );
              // The rail shows what is still ahead in this month.
              final first =
                  month.year == today.year && month.month == today.month
                  ? today.day
                  : 1;
              final railStart = DateTime(month.year, month.month, first);
              final railDays = monthDays - first + 1;
              final bands = tokens.design == DailyDesign.rail
                  ? semesterBands(
                      visible,
                      railStart,
                      railDays,
                      fullHeight: true,
                    )
                  : const <CalendarEventSpan>[];
              final days = quickViewDays(
                withoutBands(visible, bands),
                month,
                settings,
              );
              final count = days.values.fold<int>(
                0,
                (sum, items) =>
                    sum + items.where((event) => !event.holiday).length,
              );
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
                        child: EdgePull(
                          period: EdgePullPeriod.month(month),
                          builder: (context, pull) =>
                              days.isEmpty && bands.isEmpty
                              ? _empty(context, pull)
                              : BesideSemesterRail(
                                  firstDay: railStart,
                                  dayCount: railDays,
                                  events: [
                                    for (final band in bands) band.event,
                                  ],
                                  builder: (context, _) => days.isEmpty
                                      ? _empty(context, pull)
                                      : LayoutBuilder(
                                          builder: (context, box) => _list(
                                            context,
                                            days,
                                            today,
                                            box.maxHeight,
                                            pull,
                                          ),
                                        ),
                                ),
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

  Widget _upcoming(
    BuildContext context,
    List<CalendarEvent> events,
    DateTime today,
    DateTime nextWeekEnd,
  ) {
    final tokens = DailyDesignTokens.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final monthEnd = DateTime(month.year, month.month + 1);
    final tomorrow = calendarDayAfter(today, 1);
    final weekEnd = calendarDayAfter(nextWeekEnd, -7);
    final days = _byFirstDay(
      events,
      today,
      monthEnd.isAfter(nextWeekEnd) ? monthEnd : nextWeekEnd,
      settings,
    );
    final past = _byFirstDay(
      events.where((event) => !event.endAt.isAfter(today)),
      month,
      today,
      settings,
    );
    String date(DateTime day) => DateFormat.MMMEd(locale).format(day);
    Widget heading(String title, String detail, {bool marked = false}) {
      final text = Text(
        context.tr(title),
        style: TextStyle(
          fontSize: 22,
          height: 1.3,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          color: tokens.ink,
        ),
      );
      return Semantics(
        header: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 10, 8, 6),
          child: Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              marked ? DesignHighlight(child: text) : text,
              if (detail.isNotEmpty)
                Text(
                  detail,
                  style: designMetaStyle(context).copyWith(fontSize: 15),
                ),
            ],
          ),
        ),
      );
    }

    Widget row(DateTime day, CalendarEvent event, {required bool dated}) {
      // One that runs on from an earlier day tells when it started.
      final ongoing = !dated && !event.allDay && event.startAt.isBefore(day);
      return DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tokens.line)),
        ),
        child: DesignEventRow(
          key: ValueKey('quick-todo-${event.occurrenceId ?? event.id}'),
          tapKey: ValueKey('quick-todo-open-${event.occurrenceId ?? event.id}'),
          event: event,
          minHeight: 54,
          leadingIsDate: dated || ongoing,
          leading: dated || ongoing
              ? DateFormat.MEd(locale).format(ongoing ? event.startAt : day)
              : event.allDay
              ? context.tr('종일')
              : eventTimeLabel(context, event.startAt),
          onTap: () => showQuickEventDetails(context, event),
        ),
      );
    }

    List<Widget> group(
      String title,
      bool Function(DateTime day) holds, {
      String detail = '',
      bool marked = false,
      bool dated = true,
    }) {
      final shown = days.keys.where(holds).toList();
      return shown.isEmpty
          ? const []
          : [
              heading(title, detail, marked: marked),
              for (final day in shown)
                for (final event in days[day]!) row(day, event, dated: dated),
            ];
    }

    final count = days.values.fold<int>(
      0,
      (sum, items) => sum + items.where((event) => !event.holiday).length,
    );
    final coming = [
      ...group(
        '오늘',
        (day) => day == today,
        detail: date(today),
        marked: true,
        dated: false,
      ),
      ...group(
        '내일',
        (day) => day == tomorrow,
        detail: date(tomorrow),
        dated: false,
      ),
      ...group('이번 주', (day) => day.isAfter(tomorrow) && day.isBefore(weekEnd)),
      ...group(
        '다음 주',
        (day) =>
            day.isAfter(tomorrow) &&
            !day.isBefore(weekEnd) &&
            day.isBefore(nextWeekEnd),
      ),
      ...group('이후 일정', (day) => !day.isBefore(nextWeekEnd)),
    ];
    final earlier = [
      if (past.isNotEmpty) heading('지난 일정', ''),
      for (final day in past.keys)
        for (final event in past[day]!) row(day, event, dated: true),
    ].reversed.toList();
    if (coming.isEmpty && earlier.isEmpty) {
      return EdgePull(period: EdgePullPeriod.month(month), builder: _empty);
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(
                context.tr('다가오는 일정 {count}개', args: {'count': count}),
                style: TextStyle(fontSize: 15, color: tokens.sub),
              ),
            ),
            Expanded(
              child: EdgePull(
                period: EdgePullPeriod.month(month),
                builder: (context, pull) => LayoutBuilder(
                  builder: (context, box) {
                    // Headings are lower than this, but have rows below them.
                    List<Widget> withAds(
                      List<Widget> rows, {
                      bool upward = false,
                    }) {
                      final ads = quickViewAdRows(
                        List.filled(rows.length, 44),
                        screen: box.maxHeight,
                        first: upward ? 0.6 : 0.4,
                        upward: upward,
                      );
                      return [
                        for (final (index, row) in rows.indexed)
                          if (!ads.contains(index))
                            row
                          else if (upward) ...[
                            const AdBanner(),
                            row,
                          ] else ...[
                            row,
                            const AdBanner(),
                          ],
                      ];
                    }

                    return CustomScrollView(
                      primary: false,
                      controller: pull?.controller,
                      physics: pull?.physics(),
                      // With nothing ahead, the list starts at the earlier events.
                      center: coming.isEmpty ? null : _todayKey,
                      slivers: [
                        if (pull != null) SliverToBoxAdapter(child: pull.start),
                        SliverPadding(
                          padding: const EdgeInsets.only(left: 16, right: 8),
                          sliver: SliverList.list(
                            children: coming.isEmpty
                                ? withAds(earlier.reversed.toList())
                                : withAds(earlier, upward: true),
                          ),
                        ),
                        SliverPadding(
                          key: _todayKey,
                          padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                          sliver: SliverList.list(children: withAds(coming)),
                        ),
                        if (pull != null) SliverToBoxAdapter(child: pull.end),
                        _bottomSpace(context),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Opens at [today], with the earlier days above it. Near the end of the
  /// month the days left may not fill [height]: then it opens at its end.
  Widget _list(
    BuildContext context,
    Map<DateTime, List<CalendarEvent>> days,
    DateTime today,
    double height,
    EdgePullParts? pull,
  ) {
    // Rows with long titles are taller than this.
    double dayHeight(DateTime day) =>
        17 + math.max(48, 52.0 * days[day]!.length);
    double heightOf(Iterable<DateTime> some) =>
        some.fold(0, (sum, day) => sum + dayHeight(day));
    Widget list(
      List<DateTime> shown, {
      double first = 0.4,
      bool upward = false,
      Key? key,
    }) => _days(
      context,
      days,
      shown,
      ads: quickViewAdRows(
        shown.map(dayHeight).toList(),
        screen: height,
        first: first,
        upward: upward,
      ),
      key: key,
    );
    final past = query.trim().isEmpty
        ? days.keys.where((day) => day.isBefore(today)).toList()
        : const <DateTime>[];
    final rest = days.keys.skip(past.length).toList();
    final atEnd =
        past.isNotEmpty &&
        heightOf(rest) < height * 0.75 &&
        heightOf(days.keys) > height;
    final atToday =
        !atEnd && past.isNotEmpty && heightOf(rest) >= height * 0.75;
    final bottom = _bottomSpace(context);
    final start = [if (pull != null) SliverToBoxAdapter(child: pull.start)];
    final end = [if (pull != null) SliverToBoxAdapter(child: pull.end)];
    return CustomScrollView(
      key: ValueKey('quick-view-list-$atEnd-$atToday'),
      primary: false,
      controller: pull?.controller,
      physics: pull?.physics(),
      reverse: atEnd,
      center: atToday ? _todayKey : null,
      slivers: atEnd
          ? [
              bottom,
              ...end,
              list(days.keys.toList().reversed.toList(), upward: true),
              ...start,
            ]
          : [
              ...start,
              // Before the center, slivers grow upward.
              if (atToday)
                list(past.reversed.toList(), first: 0.6, upward: true),
              list(atToday ? rest : days.keys.toList(), key: _todayKey),
              ...end,
              bottom,
            ],
    );
  }

  Widget _bottomSpace(BuildContext context) => SliverPadding(
    padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
  );

  Widget _empty(BuildContext context, [EdgePullParts? pull]) {
    final message = _noEvents(context);
    if (pull == null) return message;
    // Nothing to scroll, but it can be pulled.
    return CustomScrollView(
      primary: false,
      controller: pull.controller,
      physics: pull.physics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Column(
            children: [
              pull.start,
              Expanded(child: message),
              pull.end,
              SizedBox(height: MediaQuery.paddingOf(context).bottom + 16),
            ],
          ),
        ),
      ],
    );
  }

  Widget _noEvents(BuildContext context) => Center(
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
    required Set<int> ads,
    Key? key,
  }) => SliverPadding(
    key: key,
    padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
    sliver: SliverList.builder(
      itemCount: days.length,
      // ReorderSlide reads where a row is each time it is painted.
      addRepaintBoundaries: false,
      itemBuilder: (context, index) {
        final day = _dayBlock(context, days[index], events[days[index]]!);
        return ads.contains(index)
            ? Column(children: [day, const AdBanner()])
            : day;
      },
    ),
  );

  Widget _dayBlock(
    BuildContext context,
    DateTime day,
    List<CalendarEvent> events,
  ) {
    final completed = Object.hashAll([
      for (final event in events)
        if (event.completed) event.occurrenceId ?? event.id,
    ]);
    return DesignDayBlock(
      day: day,
      child: Column(
        children: [
          for (final (index, event) in events.indexed)
            // A completed event slides to the end of its day (#1270).
            ReorderSlide(
              key: ValueKey('quick-todo-${event.occurrenceId ?? event.id}'),
              index: index,
              trigger: completed,
              child: DesignEventRow(
                tapKey: ValueKey(
                  'quick-todo-open-${event.occurrenceId ?? event.id}',
                ),
                event: event,
                onTap: () => showQuickEventDetails(context, event),
              ),
            ),
        ],
      ),
    );
  }
}
