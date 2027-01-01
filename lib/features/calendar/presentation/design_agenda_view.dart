import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/calendar/event_time_label.dart';
import '../../../core/calendar/korean_lunar_calendar.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/time/calendar_clock.dart';
import '../../../core/weather/weather_widgets.dart';
import '../../ads/day_list_ad.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/design_event_row.dart';
import '../../timetable/presentation/timetable_schedule.dart';
import '../application/calendar_day_events.dart';
import '../widgets/calendar_month_grid.dart' show CalendarWeekdayHeader;
import '../widgets/calendar_top_screen.dart' show todayCardSummary;
import '../widgets/calendar_week_strip.dart';
import '../widgets/page_motion.dart';
import 'calendar_page_navigation.dart' show pageTurnAxis;
import 'calendar_drop_handler.dart';
import 'calendar_load_error.dart';
import 'calendar_quick_view.dart';
import 'calendar_week_day_view.dart';

typedef _Entry = ({DateTime day, bool emptyMonth, bool startsMonth});

/// Where the small month of a [DesignAgendaView] is.
enum AgendaCalendar {
  /// Above the list, folding to one week as the list is pulled up.
  above,
  beside,

  /// The navigation at the side of the window already has one.
  none,
}

/// The month of the scroll design: a small calendar to find a date, and one
/// list that goes on from day to day.
class DesignAgendaView extends ConsumerStatefulWidget {
  const DesignAgendaView({
    super.key,
    required this.month,
    required this.selectedDate,
    required this.settings,
    required this.searchQuery,
    required this.calendar,
    required this.fold,
    required this.headerFoldExtent,
    required this.todayLimit,
    required this.swipeWeeks,
    required this.onMonthChanged,
    required this.onDatePicked,
    required this.onDateShown,
    required this.onDayOpened,
    required this.externalEventDragActive,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
  });

  final DateTime month;
  final DateTime selectedDate;
  final AppSettings settings;
  final String searchQuery;
  final AgendaCalendar calendar;

  /// 0 shows the month, 1 one week. The screen above the calendar follows it.
  final ValueNotifier<double> fold;

  /// Height that screen loses while it folds.
  final double headerFoldExtent;

  /// Events of today shown before the rest is asked for.
  final int todayLimit;

  /// Builds the week so that it can be swiped; it asks for the week shown (0)
  /// or the one beside it.
  final Widget Function(Widget Function(int delta) week) swipeWeeks;
  final ValueChanged<DateTime> onMonthChanged;

  /// A date picked in the calendar.
  final ValueChanged<DateTime> onDatePicked;

  /// The day at the top of the list after it was scrolled.
  final ValueChanged<DateTime> onDateShown;
  final void Function(DateTime date, List<CalendarEvent> events) onDayOpened;
  final bool externalEventDragActive;
  final ValueChanged<bool> onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;

  @override
  ConsumerState<DesignAgendaView> createState() => _DesignAgendaViewState();
}

class _DesignAgendaViewState extends ConsumerState<DesignAgendaView>
    with SingleTickerProviderStateMixin {
  static const _rowHeight = 44.0;
  static const _centerKey = ValueKey('agenda-from-anchor');

  late final AnimationController _motion;
  final _scroll = ScrollController();
  final _built = <DateTime, BuildContext>{};

  /// The list starts at this day; earlier days are above it.
  late DateTime _anchor = calendarDateOnly(widget.selectedDate);

  /// The day at the top of the list.
  late final _shown = ValueNotifier<DateTime>(_anchor);

  /// First and last month read.
  late DateTime _first;
  late DateTime _last;

  /// First and last month whose events are there. The list ends with them.
  late DateTime _listFirst;
  late DateTime _listLast;

  /// Counts the starts, so that each one is a list at its first day again.
  var _start = 0;
  List<CalendarEvent>? _events;
  DateTime? _reported;
  var _todayOpen = false;
  var _foldable = false;

  @override
  void initState() {
    super.initState();
    _resetWindow();
    _motion = AnimationController.unbounded(vsync: this)
      ..addListener(() => widget.fold.value = _motion.value.clamp(0.0, 1.0));
  }

  @override
  void dispose() {
    _motion.dispose();
    _scroll.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = null;
  }

  @override
  void didUpdateWidget(covariant DesignAgendaView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final date = widget.selectedDate;
    if (isSameCalendarDay(date, oldWidget.selectedDate)) return;
    final reported = _reported;
    _reported = null;
    if (reported != null && isSameCalendarDay(date, reported)) return;
    _startAt(date);
  }

  void _resetWindow() {
    _first = DateTime(_anchor.year, _anchor.month - 2);
    _last = DateTime(_anchor.year, _anchor.month + 3);
  }

  void _startAt(DateTime date) {
    _anchor = calendarDateOnly(date);
    _start++;
    _shown.value = _anchor;
    if (_anchor.isBefore(_first) ||
        !_anchor.isBefore(DateTime(_last.year, _last.month + 1))) {
      _events = null;
      _resetWindow();
    }
  }

  void _pick(DateTime date) {
    if (isSameCalendarDay(date, widget.selectedDate)) {
      setState(() => _startAt(date));
    }
    widget.onDatePicked(date);
  }

  void _openDay(DateTime date, List<CalendarEvent> events) {
    // The list stays where the day was tapped.
    _reported = date;
    widget.onDayOpened(date, events);
  }

  void _report(DateTime date) {
    if (isSameCalendarDay(date, widget.selectedDate)) return;
    _reported = date;
    widget.onDateShown(date);
  }

  // --- Folding

  double get _foldExtent {
    final weeks = CalendarCompactMonth.weeksOf(
      widget.month,
      widget.settings.weekStartsOnMonday,
    );
    return (weeks - 1) * _rowHeight + widget.headerFoldExtent;
  }

  /// Takes what the calendar needs of a drag and returns the rest.
  double _consume(double offset) {
    final fold = widget.fold.value;
    if (!_foldable || (offset < 0 ? fold == 1 : fold == 0 || fold == 1)) {
      return offset;
    }
    _motion.stop();
    final next = fold - offset / _foldExtent;
    widget.fold.value = next.clamp(0.0, 1.0);
    // What went past either end moves the list.
    return (widget.fold.value - next) * _foldExtent;
  }

  void _foldTo(double target) {
    if (!_foldable) return;
    _motion.value = widget.fold.value;
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.value = target;
      return;
    }
    _motion.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  void _settleFold() {
    final fold = widget.fold.value;
    if (fold > 0 && fold < 1) _foldTo(fold < 0.5 ? 0 : 1);
  }

  // --- Scrolling

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is UserScrollNotification &&
        notification.direction == ScrollDirection.reverse &&
        !_dragging) {
      // A wheel moves the list without a drag to follow.
      _foldTo(1);
    } else if (notification is ScrollStartNotification) {
      _dragging = notification.dragDetails != null;
    } else if (notification is ScrollUpdateNotification) {
      _followTop();
      _extendWindow(notification.metrics);
    } else if (notification is ScrollEndNotification) {
      _dragging = false;
      _settleFold();
      // The days are at their last places after the next layout.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) return;
          _followTop();
          _report(_shown.value);
        })
        ..ensureVisualUpdate();
    }
    return false;
  }

  var _dragging = false;

  void _followTop() {
    final list = _scroll.position.context.notificationContext
        ?.findRenderObject();
    if (list is! RenderBox) return;
    DateTime? top;
    var topEdge = double.infinity;
    for (final MapEntry(key: day, value: context) in _built.entries) {
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final edge = box.localToGlobal(Offset.zero, ancestor: list).dy;
      if (edge + box.size.height > 12 && edge < topEdge) {
        topEdge = edge;
        top = day;
      }
    }
    if (top == null || isSameCalendarDay(top, _shown.value)) return;
    _shown.value = top;
    // The header and the calendar name the month right away.
    if (top.month != widget.month.month || top.year != widget.month.year) {
      _report(top);
    }
  }

  void _extendWindow(ScrollMetrics metrics) {
    final before = metrics.extentBefore < 600;
    final after = metrics.extentAfter < 600;
    if (!before && !after) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Wait for the months already asked for.
      if (!mounted || _loading) return;
      setState(() {
        if (before) _first = DateTime(_first.year, _first.month - 3);
        if (after) _last = DateTime(_last.year, _last.month + 3);
        _loading = true;
      });
    });
  }

  var _loading = false;

  // --- Days

  static bool _listed(CalendarEvent event, DateTime day) =>
      !isLastingEvent(event) || isSameCalendarDay(event.startAt, day);

  /// The days to list. A month without any is one line.
  List<_Entry> _entries(List<CalendarEvent> events, DateTime today) {
    final end = DateTime(_listLast.year, _listLast.month + 1);
    final days = <DateTime>{_anchor, if (_inWindow(today, end)) today};
    for (final event in events) {
      final start = calendarDateOnly(event.startAt);
      final count = isLastingEvent(event) ? 1 : eventDayCount(event);
      for (var i = 0; i < count; i++) {
        final day = calendarDayAfter(start, i);
        if (_inWindow(day, end) &&
            calendarEventsForDay([event], day).isNotEmpty) {
          days.add(day);
        }
      }
    }
    final months = {for (final day in days) (day.year, day.month)};
    final entries = [
      for (final day in days) (day: day, emptyMonth: false, startsMonth: false),
      for (
        var month = _listFirst;
        month.isBefore(end);
        month = DateTime(month.year, month.month + 1)
      )
        if (!months.contains((month.year, month.month)))
          (day: month, emptyMonth: true, startsMonth: false),
    ]..sort((a, b) => a.day.compareTo(b.day));
    return [
      for (final (index, entry) in entries.indexed)
        (
          day: entry.day,
          emptyMonth: entry.emptyMonth,
          // The header names the month of the day the list starts at.
          startsMonth:
              !entry.emptyMonth &&
              index > 0 &&
              entries[index - 1].day.month != entry.day.month &&
              entry.day != _anchor,
        ),
    ];
  }

  bool _inWindow(DateTime day, DateTime end) =>
      !day.isBefore(_listFirst) && day.isBefore(end);

  Widget _entry(
    _Entry entry,
    List<CalendarEvent> events,
    DateTime today,
    CalendarDayPanelBuilder panel,
  ) {
    final day = entry.day;
    final Widget child;
    if (entry.emptyMonth) {
      child = _MonthLine(month: day, empty: true);
    } else {
      final listed = orderedCalendarEventsForDay(
        events,
        day,
        priority: widget.settings.calendarEventSortPriority,
        categoryOrder: [
          for (final category in widget.settings.categories) category.id,
        ],
        manualEventOrders: widget.settings.calendarManualEventOrders,
      ).where((event) => _listed(event, day)).toList();
      final folded =
          isSameCalendarDay(day, today) &&
          !_todayOpen &&
          widget.calendar == AgendaCalendar.above;
      final hidden = folded
          ? listed.skip(widget.todayLimit).toList()
          : const <CalendarEvent>[];
      child = panel(
        day,
        hides: (event) => !_listed(event, day) || hidden.contains(event),
        footer: hidden.isNotEmpty
            ? _More(
                label: context.tr(
                  hidden.every((event) => event.completed)
                      ? '완료한 일정 {count}개 보기'
                      : '{count}개 더 보기',
                  args: {'count': hidden.length},
                ),
                onTap: () => setState(() => _todayOpen = true),
              )
            : listed.isEmpty
            ? Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Text(
                  context.tr('일정 없음'),
                  style: designMetaStyle(context).copyWith(fontSize: 15),
                ),
              )
            : null,
      );
    }
    return _Built(
      key: ValueKey('agenda-day-${day.year}-${day.month}-${day.day}'),
      day: day,
      built: _built,
      child: entry.startsMonth
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _MonthLine(month: day),
                child,
              ],
            )
          : child,
    );
  }

  Widget _list(List<CalendarEvent> events, CalendarDayPanelBuilder panel) {
    final today = CalendarClock.todayOf(context);
    final entries = _entries(events, today);
    final split = entries.indexWhere((entry) => !entry.day.isBefore(_anchor));
    final before = entries.sublist(0, split).reversed.toList();
    final after = entries.sublist(split);
    SliverList sliver(List<_Entry> entries, {Key? key}) => SliverList.builder(
      key: key,
      itemCount: entries.length,
      itemBuilder: (context, index) =>
          _entry(entries[index], events, today, panel),
    );
    final list = NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: CustomScrollView(
        // Another start is another list; its place is the top of that day.
        key: ValueKey('agenda-list-$_start'),
        controller: _scroll,
        center: _centerKey,
        physics: _FoldFirstPhysics(
          consume: _consume,
          parent: const AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          sliver(before),
          sliver(after, key: _centerKey),
          SliverPadding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 16,
            ),
          ),
        ],
      ),
    );
    return Column(
      children: [
        const AdBanner.fixed(),
        Expanded(child: list),
      ],
    );
  }

  // --- Calendar

  CalendarCompactMonth _month(
    DateTime month,
    DateTime shown,
    double rowHeight, {
    bool week = false,
  }) => CalendarCompactMonth(
    month: month,
    selectedDate: shown,
    settings: widget.settings,
    searchQuery: widget.searchQuery,
    rowHeight: rowHeight,
    onlySelectedWeek: week,
    onDateSelected: _pick,
    onEventDropped: (drag, date, index) =>
        handleCalendarEventDrop(context, ref, drag, date, index),
  );

  Widget _months(DateTime shown, double rowHeight) => QuickMonthPageView(
    month: DateTime(shown.year, shown.month),
    turnAxis: pageTurnAxis(widget.settings),
    onMonthChanged: (month) => widget.onMonthChanged(month),
    pageBuilder: (_, month) => Align(
      alignment: Alignment.topCenter,
      child: _month(month, shown, rowHeight),
    ),
  );

  Widget _weekdays() => MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.15,
    child: SizedBox(
      height: 24,
      child: CalendarWeekdayHeader(
        weekStartsOnMonday: widget.settings.weekStartsOnMonday,
      ),
    ),
  );

  Widget _calendarAbove(Widget pills, PageMotion? motion) => GestureDetector(
    onVerticalDragUpdate: (details) {
      final fold = widget.fold.value;
      // Pulling the folded calendar down opens it.
      if (_foldable) {
        _motion.stop();
        widget.fold.value = (fold - details.delta.dy / _foldExtent).clamp(0, 1);
      }
    },
    onVerticalDragEnd: (_) => _settleFold(),
    onVerticalDragCancel: _settleFold,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              _weekdays(),
              ListenableBuilder(
                listenable: Listenable.merge([
                  widget.fold,
                  _shown,
                  motion?.offset,
                ]),
                builder: (context, _) {
                  final shown = _shown.value;
                  var fold = _foldable ? widget.fold.value : 1.0;
                  // Folds to the week of the other page, but keeps its own
                  // place for the way back.
                  if (fold < 1 &&
                      motion != null &&
                      motion.shared.contains(PagePart.strip)) {
                    fold = math.min(lerpDouble(fold, 1, motion.away)!, 0.999);
                  }
                  if (fold == 1) {
                    return SizedBox(
                      height: _rowHeight,
                      child: widget.swipeWeeks(
                        (delta) => _month(
                          widget.month,
                          shiftCalendarDateByDays(shown, delta * 7),
                          _rowHeight,
                          week: true,
                        ),
                      ),
                    );
                  }
                  final monday = widget.settings.weekStartsOnMonday;
                  final month = DateTime(shown.year, shown.month);
                  final weeks = CalendarCompactMonth.weeksOf(month, monday);
                  final row = calendarDayDifferenceInWeeks(
                    calendarMonthRange(month, monday).start,
                    calendarWeekRange(shown, monday).start,
                  );
                  return TweenAnimationBuilder(
                    tween: Tween(end: weeks * _rowHeight),
                    duration: const Duration(milliseconds: 200),
                    builder: (context, height, child) => ClipRect(
                      child: SizedBox(
                        height: lerpDouble(height, _rowHeight, fold),
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          minHeight: 6 * _rowHeight,
                          maxHeight: 6 * _rowHeight,
                          child: Transform.translate(
                            offset: Offset(0, -row * _rowHeight * fold),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                    child: _months(shown, _rowHeight),
                  );
                },
              ),
            ],
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 150),
          alignment: Alignment.topCenter,
          child: SizedBox(width: double.infinity, child: pills),
        ),
        if (_foldable)
          ValueListenableBuilder(
            valueListenable: widget.fold,
            builder: (context, fold, _) => Semantics(
              button: true,
              label: context.tr(fold < 0.5 ? '달력 접기' : '달력 펼치기'),
              child: GestureDetector(
                key: const ValueKey('agenda-fold-handle'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _foldTo(fold < 0.5 ? 1 : 0),
                child: SizedBox(
                  height: 20,
                  width: double.infinity,
                  child: Center(
                    child: Container(
                      width: 36,
                      height: 5,
                      decoration: BoxDecoration(
                        color: DailyDesignTokens.of(
                          context,
                        ).dim.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _calendarBeside(List<CalendarEvent> events) {
    final desktop = switch (Theme.of(context).platform) {
      TargetPlatform.iOS || TargetPlatform.android => false,
      _ => true,
    };
    final rowHeight = desktop ? 40.0 : 52.0;
    return SizedBox(
      width: desktop ? 280 : 336,
      child: ListView(
        primary: false,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          _weekdays(),
          ValueListenableBuilder(
            valueListenable: _shown,
            builder: (context, shown, _) => SizedBox(
              height:
                  rowHeight *
                  CalendarCompactMonth.weeksOf(
                    shown,
                    widget.settings.weekStartsOnMonday,
                  ),
              child: _months(shown, rowHeight),
            ),
          ),
          const SizedBox(height: 16),
          _LastingCard(events: events, day: widget.selectedDate),
          if (!desktop) ...[
            const SizedBox(height: 16),
            _NextCard(events: events, settings: widget.settings),
          ],
        ],
      ),
    );
  }

  /// The view as last built, and what it was built from. The page above builds
  /// again for much that the list does not show (#1871); callbacks are read when
  /// they are called.
  Widget? _view;
  Object? _viewInputs;

  @override
  Widget build(BuildContext context) {
    final range = CalendarRange(_first, DateTime(_last.year, _last.month + 1));
    final read = ref.watch(eventsInRangeProvider(range));
    final inputs = (
      widget.month,
      widget.selectedDate,
      widget.settings,
      widget.searchQuery,
      widget.calendar,
      widget.headerFoldExtent,
      widget.todayLimit,
      widget.externalEventDragActive,
      (range, read, _start, _todayOpen),
    );
    if (inputs != _viewInputs) _view = null;
    _viewInputs = inputs;
    return _view ??= _buildView(range, read);
  }

  Widget _buildView(CalendarRange range, AsyncValue<List<CalendarEvent>> read) {
    final settings = widget.settings;
    _loading = !read.hasValue;
    final stored = read.value ?? _events;
    if (stored == null) {
      return read.hasError
          ? CalendarLoadError(range: range)
          : const Center(child: CircularProgressIndicator());
    }
    _events = stored;
    if (!_loading) {
      _listFirst = _first;
      _listLast = _last;
      // A list with few events may already show its end.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _extendWindow(_scroll.position);
      });
    }
    final week = calendarWeekRange(
      widget.selectedDate,
      settings.weekStartsOnMonday,
    );
    final list = LectureModeChanges(
      days: lectureModeChangesShown(settings, widget.searchQuery)
          ? calendarDaysIn(range)
          : const [],
      events: filterVisibleCalendarEvents(stored, settings, widget.searchQuery),
      builder: (events) => LayoutBuilder(
        builder: (context, box) {
          // A short window has no room for a month above the list.
          _foldable =
              widget.calendar == AgendaCalendar.above && box.maxHeight >= 440;
          return CalendarDayPanels(
            selectedDate: widget.selectedDate,
            weekStartsOnMonday: settings.weekStartsOnMonday,
            showLunarDates: settings.showLunarDates,
            centerEventTitles: false,
            use24HourTime: settings.use24HourTime,
            eventSortPriority: settings.calendarEventSortPriority,
            categoryOrder: [
              for (final category in settings.categories) category.id,
            ],
            manualEventOrders: settings.calendarManualEventOrders,
            events: events,
            externalEventDragActive: widget.externalEventDragActive,
            onEventDropped: (drag, date, index) =>
                handleCalendarEventDrop(context, ref, drag, date, index),
            onEventDragStateChanged: (active) =>
                widget.onEventDragStateChanged(active),
            onEventDragInteractionStateChanged: (active) =>
                widget.onEventDragInteractionStateChanged(active),
            onDateSelected: _openDay,
            layout: (context, panel, pills) => switch (widget.calendar) {
              AgendaCalendar.above => Column(
                children: [
                  PagePiece(
                    part: PagePart.strip,
                    smallMonth: true,
                    // The days of the other page pass below it.
                    child: ColoredBox(
                      color: PageMotion.maybeOf(context)?.folds ?? false
                          ? Theme.of(context).scaffoldBackgroundColor
                          : Colors.transparent,
                      child: _calendarAbove(
                        pills(week),
                        PageMotion.maybeOf(context),
                      ),
                    ),
                  ),
                  Expanded(child: PagePiece(child: _list(events, panel))),
                ],
              ),
              AgendaCalendar.beside => Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _calendarBeside(events),
                    const SizedBox(width: 16),
                    Expanded(child: _list(events, panel)),
                  ],
                ),
              ),
              AgendaCalendar.none => _list(events, panel),
            },
          );
        },
      ),
    );
    // The days read before stay usable below the retry.
    return Column(
      children: [
        if (_loading && read.hasError) CalendarLoadError(range: range),
        Expanded(child: list),
      ],
    );
  }
}

/// Whole weeks from [from] to [to], both the first day of one.
int calendarDayDifferenceInWeeks(DateTime from, DateTime to) =>
    math.max(0, (to.difference(from).inHours / (24 * 7)).round());

/// Lets the calendar above fold before the list moves.
class _FoldFirstPhysics extends ScrollPhysics {
  const _FoldFirstPhysics({required this.consume, super.parent});

  final double Function(double offset) consume;

  @override
  _FoldFirstPhysics applyTo(ScrollPhysics? ancestor) =>
      _FoldFirstPhysics(consume: consume, parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    final rest = consume(offset);
    return rest == 0 ? 0 : super.applyPhysicsToUserOffset(position, rest);
  }
}

/// Tells the list which days it has built, to find the one at its top.
class _Built extends StatefulWidget {
  const _Built({
    super.key,
    required this.day,
    required this.built,
    required this.child,
  });

  final DateTime day;
  final Map<DateTime, BuildContext> built;
  final Widget child;

  @override
  State<_Built> createState() => _BuiltState();
}

class _BuiltState extends State<_Built> {
  @override
  void initState() {
    super.initState();
    widget.built[widget.day] = context;
  }

  @override
  void dispose() {
    // A list that starts elsewhere may have built the day again.
    if (identical(widget.built[widget.day], context)) {
      widget.built.remove(widget.day);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Names the month where the list reaches it.
class _MonthLine extends StatelessWidget {
  const _MonthLine({required this.month, this.empty = false});

  final DateTime month;
  final bool empty;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    return Container(
      constraints: BoxConstraints(minHeight: empty ? 56 : 40),
      margin: const EdgeInsets.only(left: 16, right: 8),
      alignment: AlignmentDirectional.centerStart,
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: DailyDesignTokens.of(context).line),
        ),
      ),
      child: Text(
        [
          DateFormat.yMMMM(locale).format(month),
          if (empty) context.tr('일정 없음'),
        ].join(' · '),
        style: designMetaStyle(
          context,
        ).copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _More extends StatelessWidget {
  const _More({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = DailyDesignTokens.of(context).accent;
    return InkWell(
      key: const ValueKey('agenda-more-today'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Icon(Icons.keyboard_arrow_down_rounded, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: DailyDesignTokens.of(context).group,
    borderRadius: BorderRadius.circular(20),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

class _LastingCard extends StatelessWidget {
  const _LastingCard({required this.events, required this.day});

  final List<CalendarEvent> events;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final lasting = calendarEventsForDay(
      events,
      day,
    ).where(isLastingEvent).toList();
    if (lasting.isEmpty) return const SizedBox.shrink();
    return _Card(
      children: [
        Text(
          context.tr('이어지는 일정'),
          style: designMetaStyle(context).copyWith(fontWeight: FontWeight.w600),
        ),
        for (final event in lasting)
          DesignLastingProgress(
            event: event,
            day: day,
            onTap: () => showQuickEventDetails(context, event),
          ),
      ],
    );
  }
}

/// Today and its next event, beside the list of an upright tablet.
class _NextCard extends StatelessWidget {
  const _NextCard({required this.events, required this.settings});

  final List<CalendarEvent> events;
  final AppSettings settings;

  @override
  Widget build(BuildContext context) => CalendarMinuteTicker(
    builder: (context, now) {
      final locale = Localizations.localeOf(context).toLanguageTag();
      final today = CalendarClock.todayOf(context);
      final next = todayCardSummary(
        calendarEventsForDay(events, today),
        now,
      ).next;
      final weather = WeatherScope.of(context)?.forDate(today);
      final lunar = settings.showLunarDates
          ? const KoreanLunarCalendar().fromSolar(today)
          : null;
      final about = [
        if (lunar != null)
          context.tr('음력 {date}', args: {'date': lunar.shortLabel}),
        if (weather != null) conditionLabel(context, weather.condition),
      ].join(' · ');
      final meta = designMetaStyle(context).copyWith(fontSize: 15);
      return _Card(
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: DesignHighlight(
              child: Text(
                '${designDateLabel(context, today)} '
                '${DateFormat.EEEE(locale).format(today)}',
                style: const TextStyle(
                  fontSize: 24,
                  height: 1.25,
                  letterSpacing: -0.7,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          if (about.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(about, style: meta),
            ),
          const SizedBox(height: 12),
          Text(
            next == null
                ? context.tr('오늘')
                : '${context.tr('다음 일정')} · ${next.allDay ? context.tr('종일') : eventTimeLabel(context, next.startAt)}',
            style: designMetaStyle(context),
          ),
          Text(
            next == null
                ? context.tr('남은 일정이 없어요.')
                : context.l10n.eventTitle(next.title, holiday: next.holiday),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          if (next?.location?.trim() case final place? when place.isNotEmpty)
            Text(place, style: meta),
        ],
      );
    },
  );
}
