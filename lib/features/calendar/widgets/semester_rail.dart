import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/calendar/calendar_event_span.dart';
import '../../../core/calendar/calendar_period_label.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/event_completion_style.dart';
import '../../../core/time/calendar_clock.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/design_event_row.dart';
import '../../events/presentation/event_details_panel.dart';
import '../../settings/presentation/academic_calendar_page.dart';
import '../application/calendar_day_events.dart';
import '../presentation/calendar_quick_view.dart' show showQuickEventDetails;
import 'page_motion.dart';

/// Whether the semester rail shows [event]: a stretch of the academic
/// calendar. Shorter academic events stay in their days.
bool isSemesterPeriod(CalendarEvent event) =>
    isAcademicEvent(event) && event.allDay && eventDayCount(event) >= 4;

/// The academic events around today, read once for the page below it.
class SemesterScope extends ConsumerWidget {
  const SemesterScope({super.key, required this.child});

  final Widget child;

  static List<CalendarEvent> _eventsOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SemesterEvents>()?.events ??
      const [];

  /// Width the rail takes from a month [width] wide. A month without periods
  /// keeps it, so that turning months does not move the days.
  static double gutterOf(BuildContext context, double width) =>
      _eventsOf(context).any(isSemesterPeriod) ? (width > 900 ? 64 : 52) : 0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    var events = const <CalendarEvent>[];
    if (DailyDesignTokens.of(context).design == DailyDesign.rail) {
      final today = CalendarClock.todayOf(context);
      events = filterVisibleCalendarEvents(
        ref
                .watch(
                  eventsInRangeProvider(
                    CalendarRange(
                      calendarDayAfter(today, -60),
                      calendarDayAfter(today, 200),
                    ),
                  ),
                )
                .value ??
            const [],
        ref.watch(appSettingsProvider),
        '',
      ).where(isAcademicEvent).toList();
    }
    return _SemesterEvents(events: events, child: child);
  }
}

class _SemesterEvents extends InheritedWidget {
  const _SemesterEvents({required this.events, required super.child});

  final List<CalendarEvent> events;

  @override
  bool updateShouldNotify(_SemesterEvents oldWidget) {
    final old = oldWidget.events;
    final now = events;
    if (old.length != now.length) return true;
    for (var index = 0; index < now.length; index++) {
      if (!identical(old[index], now[index])) return true;
    }
    return false;
  }
}

/// The periods the rail has room for from [firstDay] on: at most two next to
/// each other. The others stay in the calendar. Bands in [fullHeight] never
/// share a lane, as they would cover each other.
List<CalendarEventSpan> semesterBands(
  Iterable<CalendarEvent> events,
  DateTime firstDay,
  int dayCount, {
  bool fullHeight = false,
}) {
  final spans =
      (events.where(isSemesterPeriod).toList()..sort((a, b) {
            final byStart = a.startAt.compareTo(b.startAt);
            return byStart != 0 ? byStart : b.endAt.compareTo(a.endAt);
          }))
          .map(
            (event) => CalendarEventSpan.fromEvent(
              event,
              firstDay,
              dayCount: dayCount,
            ),
          )
          .whereType<CalendarEventSpan>();
  if (fullHeight) {
    return [
      for (final (lane, span) in spans.take(2).indexed)
        span.copyWith(lane: lane),
    ];
  }
  return layoutCalendarEventLanes(
    spans,
  ).where((band) => band.lane < 2).toList();
}

/// [events] without those of [bands].
List<CalendarEvent> withoutBands(
  List<CalendarEvent> events,
  List<CalendarEventSpan> bands,
) {
  if (bands.isEmpty) return events;
  final keys = {for (final band in bands) calendarEventOrderKey(band.event)};
  return [
    for (final event in events)
      if (!keys.contains(calendarEventOrderKey(event))) event,
  ];
}

/// Reads the drop index of a list without the rail's periods as the index
/// among all events of the day, which the saved order counts.
CalendarEventDropCallback? dropBesideRail(
  CalendarEventDropCallback? dropped, {
  required List<CalendarEvent> all,
  required List<CalendarEvent> shown,
  required CalendarEventSortPriority priority,
  required List<String> categoryOrder,
  required Map<String, CalendarManualEventOrder> manualEventOrders,
}) {
  if (dropped == null || identical(all, shown)) return dropped;
  List<CalendarEvent> of(List<CalendarEvent> events, DateTime day) =>
      orderedCalendarEventsForDay(
        events,
        day,
        priority: priority,
        categoryOrder: categoryOrder,
        manualEventOrders: manualEventOrders,
      );
  return (drag, day, index) => dropped(
    drag,
    day,
    dropIndexAmongAll(of(all, day), of(shown, day), drag.event, index),
  );
}

/// A view of [dayCount] days with its academic periods on a rail beside it.
/// [builder] gets the other events.
class BesideSemesterRail extends StatelessWidget {
  const BesideSemesterRail({
    super.key,
    required this.firstDay,
    required this.dayCount,
    required this.events,
    required this.builder,
  });

  final DateTime firstDay;
  final int dayCount;
  final List<CalendarEvent> events;
  final Widget Function(BuildContext context, List<CalendarEvent> rest) builder;

  @override
  Widget build(BuildContext context) {
    final bands = DailyDesignTokens.of(context).design == DailyDesign.rail
        ? semesterBands(events, firstDay, dayCount, fullHeight: true)
        : const <CalendarEventSpan>[];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (bands.isNotEmpty)
          SizedBox(
            width: 50,
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 4,
              ),
              child: PagePiece(
                part: PagePart.rail,
                child: SemesterRail(bands: bands, month: firstDay),
              ),
            ),
          ),
        Expanded(
          child: PagePiece(
            child: Builder(
              builder: (context) =>
                  builder(context, withoutBands(events, bands)),
            ),
          ),
        ),
      ],
    );
  }
}

/// The academic periods as upright bands. One button for all of them: a band
/// alone is too narrow for a finger.
class SemesterRail extends StatelessWidget {
  const SemesterRail({
    super.key,
    required this.bands,
    required this.month,
    this.dayCount,
    this.wide = false,
  });

  final List<CalendarEventSpan> bands;

  /// The month whose periods a tap lists, with those of the shown days around.
  final DateTime month;

  /// Days of the grid beside the rail, seven in a row: a band then reaches
  /// from its first to its last day. Null draws every band in full height.
  final int? dayCount;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    if (bands.isEmpty) return const SizedBox.shrink();
    final today = CalendarClock.todayOf(context);
    final width = wide ? 26.0 : 20.0;
    return Semantics(
      button: true,
      label: [
        context.tr('학사 기간'),
        for (final band in bands)
          [
            band.event.title,
            if (_passedDays(band.event, today) case final passed?)
              context.tr('{count}일째', args: {'count': passed}),
          ].join(' '),
      ].join(', '),
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('semester-rail'),
          onTap: () => _showPeriods(context),
          child: LayoutBuilder(
            builder: (context, box) {
              final rows = (dayCount ?? 7) / 7;
              final rowHeight = box.maxHeight / rows;
              return Stack(
                children: [
                  for (final band in bands)
                    if (dayCount == null)
                      _band(context, band, width, 0, box.maxHeight)
                    else
                      _band(
                        context,
                        band,
                        width,
                        band.startCol / 7 * rowHeight + 1,
                        math.min(
                              box.maxHeight,
                              (band.endCol + 1) / 7 * rowHeight,
                            ) -
                            2,
                      ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  void _showPeriods(BuildContext context) {
    var first = month;
    var last = month;
    for (final CalendarEventSpan(:event) in bands) {
      final end = eventLastDay(event);
      if (end.isBefore(DateTime(month.year, month.month)) &&
          end.isBefore(first)) {
        first = end;
      }
      if (!event.startAt.isBefore(DateTime(month.year, month.month + 1)) &&
          event.startAt.isAfter(last)) {
        last = event.startAt;
      }
    }
    showSemesterPeriods(context, first, lastDay: last);
  }

  Widget _band(
    BuildContext context,
    CalendarEventSpan band,
    double width,
    double top,
    double bottom,
  ) {
    final color = Color(band.event.colorValue);
    final background = calendarEventBackgroundColor(
      context,
      color,
      completed: band.event.completed,
      categoryAlpha: 0.16,
    );
    final size = wide ? 13.0 : 11.0;
    final height = math.max(0.0, bottom - top);
    final style = calendarEventCompletionStyle(
      context,
      TextStyle(
        fontSize: size,
        height: (size + 1) / size,
        fontWeight: FontWeight.w700,
      ),
      completed: band.event.completed,
      eventColor: color,
      backgroundColor: background,
    );
    final title = shortSemesterTitle(band.event.title);
    return PositionedDirectional(
      key: ValueKey(
        'semester-band-${band.event.occurrenceId ?? band.event.id}',
      ),
      start: (wide ? 6 : 5) + band.lane * (width + 2),
      top: top,
      width: width,
      height: height,
      child: Container(
        padding: const EdgeInsets.only(top: 5, bottom: 2),
        alignment: Alignment.topCenter,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(5),
          border: BorderDirectional(start: BorderSide(color: color, width: 3)),
        ),
        child: _upright.hasMatch(title)
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final letter in title.characters.take(
                    math.max(0, (height - 7) ~/ (size + 1)),
                  ))
                    letter == ' '
                        ? const SizedBox(height: 4)
                        : Text(
                            letter,
                            textScaler: TextScaler.noScaling,
                            style: style,
                          ),
                ],
              )
            : RotatedBox(
                quarterTurns: 1,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: style,
                ),
              ),
      ),
    );
  }

  /// Scripts whose letters can stand on top of each other.
  static final _upright = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7a3]');
}

/// [title] without the year and semester that every period of it repeats.
String shortSemesterTitle(String title) {
  final short = title
      .replaceFirst(
        RegExp(r'^\s*(20\d\d\s*(학년도|년도|년)?\s*[-–]?\s*)?((제\s*)?[12]\s*학기\s+)?'),
        '',
      )
      .trim();
  return short.isEmpty ? title.trim() : short;
}

int? _passedDays(CalendarEvent event, DateTime today) {
  final passed = calendarDayDifference(today, event.startAt) + 1;
  return passed < 1 || passed > eventDayCount(event) ? null : passed;
}

/// The latest academic period that runs today, and the academic event ahead
/// that matters most: the start of classes when it is known.
({CalendarEvent? current, CalendarEvent? next}) semesterSummary(
  Iterable<CalendarEvent> academic,
  DateTime today,
) {
  final sorted = academic.toList()
    ..sort((a, b) => a.startAt.compareTo(b.startAt));
  final ahead = sorted.where(
    (event) => calendarDayDifference(event.startAt, today) > 0,
  );
  return (
    current: sorted
        .where(
          (event) =>
              eventDayCount(event) > 1 && _passedDays(event, today) != null,
        )
        .lastOrNull,
    next:
        ahead.where((event) => event.title.contains('개강')).firstOrNull ??
        ahead.firstOrNull,
  );
}

enum SemesterProgressStyle {
  /// Across the page, below its title.
  line,

  /// The same in a low window.
  thin,

  /// Beside the title on the season picture.
  picture,

  /// Among the controls of a wide window.
  chip,

  /// Two lines at the foot of the side bar.
  box,
}

/// How far the semester is: "동계 계절수업 3일째 … 1학기 개강 D-68".
class SemesterProgress extends StatelessWidget {
  const SemesterProgress({
    super.key,
    this.style = SemesterProgressStyle.line,
    this.margin = EdgeInsets.zero,
  });

  final SemesterProgressStyle style;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    final today = CalendarClock.todayOf(context);
    final (:current, :next) = semesterSummary(
      SemesterScope._eventsOf(context),
      today,
    );
    if ((current == null && next == null)) {
      return const SizedBox.shrink();
    }
    final picture = style == SemesterProgressStyle.picture;
    final box = style == SemesterProgressStyle.box;
    final line =
        style == SemesterProgressStyle.line ||
        style == SemesterProgressStyle.thin;
    Widget text(String value, {bool strong = true}) => Text(
      value,
      maxLines: line ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: strong && line ? 15 : 13,
        height: 1.35,
        fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
        color: picture ? Colors.white : tokens.accentText,
      ),
    );
    final first = current == null
        ? null
        : text(
            '${shortSemesterTitle(current.title)} '
            '${context.tr('{count}일째', args: {'count': _passedDays(current, today)!})}',
          );
    final second = next == null
        ? null
        : text(
            '${_withoutYear(next.title)} '
            '${calendarDdayLabel(next.startAt, today)}',
            strong: false,
          );
    return Padding(
      padding: margin,
      child: Semantics(
        button: true,
        child: Material(
          key: const ValueKey('semester-progress'),
          color: picture ? const Color(0xff10223a) : tokens.soft,
          borderRadius: BorderRadius.circular(line || picture ? 14 : 12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => showSemesterPeriods(context, today),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: style == SemesterProgressStyle.thin ? 32 : 44,
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: line ? 14 : 12,
                  vertical: style == SemesterProgressStyle.thin ? 2 : 6,
                ),
                child: box
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [?first, ?second],
                      )
                    : Row(
                        mainAxisSize: line || picture
                            ? MainAxisSize.max
                            : MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        spacing: 10,
                        children: [
                          if (first != null) Flexible(child: first),
                          if (second != null) Flexible(child: second),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _withoutYear(String title) {
  final short = title
      .replaceFirst(RegExp(r'^\s*20\d\d\s*(학년도|년도|년)?\s*[-–]?\s*'), '')
      .trim();
  return short.isEmpty ? title.trim() : short;
}

/// The academic periods of [month], or of the months up to [lastDay], with
/// their dates and progress.
Future<void> showSemesterPeriods(
  BuildContext context,
  DateTime month, {
  DateTime? lastDay,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 560),
  builder: (_) => _SemesterPeriods(
    month: DateTime(month.year, month.month),
    lastMonth: DateTime((lastDay ?? month).year, (lastDay ?? month).month),
    next: semesterSummary(
      context.getInheritedWidgetOfExactType<_SemesterEvents>()?.events ??
          const [],
      CalendarClock.todayOf(context),
    ).next,
  ),
);

class _SemesterPeriods extends ConsumerWidget {
  const _SemesterPeriods({
    required this.month,
    required this.lastMonth,
    required this.next,
  });

  final DateTime month;
  final DateTime lastMonth;
  final CalendarEvent? next;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = DailyDesignTokens.of(context);
    final today = CalendarClock.todayOf(context);
    final settings = ref.watch(appSettingsProvider);
    final range = CalendarRange(
      month,
      DateTime(lastMonth.year, lastMonth.month + 1),
    );
    final periods =
        filterVisibleCalendarEvents(
            ref.watch(eventsInRangeProvider(range)).value ?? const [],
            settings,
            '',
          ).where(isSemesterPeriod).toList()
          ..sort((a, b) => a.startAt.compareTo(b.startAt));
    bool ended(CalendarEvent event) =>
        calendarDayDifference(today, eventLastDay(event)) > 0;
    final rows = [
      ...periods.where((event) => _passedDays(event, today) != null).toList()
        ..sort((a, b) => b.startAt.compareTo(a.startAt)),
      ...periods.where((event) => event.startAt.isAfter(today)),
      ...periods.where(ended).toList().reversed,
    ];
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    context.tr(
                      '{month} 학사 기간',
                      args: {
                        'month': {month, lastMonth}
                            .map(
                              DateFormat.MMMM(
                                Localizations.localeOf(context).toLanguageTag(),
                              ).format,
                            )
                            .join(' – '),
                      },
                    ),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: context.tr('닫기'),
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          if (next case final next?)
            Container(
              constraints: const BoxConstraints(minHeight: 44),
              margin: const EdgeInsets.symmetric(vertical: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: tokens.soft,
                borderRadius: BorderRadius.circular(14),
              ),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: tokens.accentText,
                ),
                child: Row(
                  spacing: 10,
                  children: [
                    Expanded(child: Text(_withoutYear(next.title))),
                    Text(
                      '${designDateLabel(context, next.startAt)} · '
                      '${calendarDdayLabel(next.startAt, today)}',
                    ),
                  ],
                ),
              ),
            ),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                context.tr('이달에는 학사 기간이 없어요.'),
                textAlign: TextAlign.center,
                style: designMetaStyle(context).copyWith(fontSize: 15),
              ),
            ),
          for (final event in rows) _period(context, tokens, event, today),
          const SizedBox(height: 12),
          FilledButton.tonal(
            key: const ValueKey('semester-open-calendar'),
            onPressed: () {
              final navigator = Navigator.of(context);
              navigator.pop();
              navigator.push(
                MaterialPageRoute<void>(
                  builder: (_) => const AcademicCalendarPage(),
                ),
              );
            },
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            child: Text(context.tr('학사일정 모두 보기')),
          ),
        ],
      ),
    );
  }

  Widget _period(
    BuildContext context,
    DailyDesignTokens tokens,
    CalendarEvent event,
    DateTime today,
  ) {
    final color = Color(event.colorValue);
    final total = eventDayCount(event);
    final passed = _passedDays(event, today);
    final ahead = event.startAt.isAfter(today);
    return InkWell(
      key: ValueKey('semester-period-${event.id}'),
      onTap: () => showQuickEventDetails(context, event),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tokens.line)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              spacing: 10,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        event.title,
                        style: designTitleStyle(
                          context,
                          completed: event.completed,
                        ),
                      ),
                      Text(
                        '${designDateLabel(context, event.startAt)} – '
                        '${designDateLabel(context, eventLastDay(event))}',
                        style: designMetaStyle(context),
                      ),
                    ],
                  ),
                ),
                Text(
                  passed != null
                      ? context.tr(
                          '{total}일 중 {day}일째',
                          args: {'total': total, 'day': passed},
                        )
                      : ahead
                      ? calendarDdayLabel(event.startAt, today)
                      : context.tr('끝남'),
                  style: designMetaStyle(context),
                ),
              ],
            ),
            ExcludeSemantics(
              child: LinearProgressIndicator(
                value: ahead ? 0 : (passed ?? total) / total,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
                color: color,
                backgroundColor: tokens.line,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
