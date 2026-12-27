import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/calendar/event_time_label.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/theme/event_completion_style.dart';
import '../../../core/update/update_required_view.dart';
import '../../../core/widgets/reorder_slide.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/domain/event_category.dart';
import '../../events/presentation/event_completion_action.dart';
import '../../events/presentation/event_details_panel.dart';
import '../application/calendar_day_events.dart';
import 'calendar_load_error.dart';
import 'calendar_page_navigation.dart';
import 'design_quick_view.dart';

int quickTodoColumnCountForPlatform(TargetPlatform platform, double width) {
  if (platform == TargetPlatform.iOS) {
    return 2;
  }
  if (usesDesktopCalendarLayout(platform)) {
    return ((width + 12) / 292).floor().clamp(1, 4).toInt();
  }
  if (platform == TargetPlatform.android) {
    return switch (width) {
      >= 1000 => 3,
      _ => 2,
    };
  }
  return width >= 720 ? 2 : 1;
}

/// Which card goes in which column of the quick view: each card (in category
/// order) is placed under the column that is currently shortest, given each
/// card's estimated height. Returns the card indexes per column.
@visibleForTesting
List<List<int>> assignQuickTodoColumns(List<num> cardHeights, int columns) {
  final heights = List<double>.filled(columns, 0);
  final placement = List.generate(columns, (_) => <int>[]);
  for (var index = 0; index < cardHeights.length; index++) {
    var shortest = 0;
    for (var c = 1; c < columns; c++) {
      if (heights[c] < heights[shortest]) shortest = c;
    }
    placement[shortest].add(index);
    heights[shortest] += cardHeights[index].toDouble();
  }
  return placement;
}

/// Width a quick-view row spends on its checkbox and padding; the rest holds
/// the title text.
const _quickTodoRowChromeWidth = 48.0 + 11.0;

/// Estimated height of a quick-view card whose rows have the given number of
/// title lines (a title wraps to at most two): the header plus each row, which
/// is at least as tall as its checkbox, plus the dividers between rows.
@visibleForTesting
double quickTodoCardHeight(List<int> titleLines) {
  var height = 44.0; // category header
  for (var i = 0; i < titleLines.length; i++) {
    final lines = titleLines[i].clamp(1, 2);
    // padding 22 + title lines (14px * 1.25) + gap 2 + date line (11px * 1.25)
    height += math.max(48.0, 22 + lines * 17.5 + 2 + 13.75);
    if (i != titleLines.length - 1) height += 1;
  }
  return height;
}

int _quickTodoTitleLines(
  BuildContext context,
  CalendarEvent event,
  double maxWidth,
) {
  if (maxWidth <= 0) return 2;
  final painter = TextPainter(
    text: TextSpan(
      text: context.l10n.eventTitle(event.title, holiday: event.holiday),
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        fontWeight: FontWeight.w700,
        fontSize: 14,
        height: 1.25,
        letterSpacing: 0,
      ),
    ),
    textDirection: Directionality.of(context),
    maxLines: 2,
  )..layout(maxWidth: maxWidth);
  final lines = painter.computeLineMetrics().length;
  painter.dispose();
  return lines.clamp(1, 2);
}

/// One month of the quick view: its events as cards per category.
class CalendarQuickView extends ConsumerWidget {
  const CalendarQuickView({
    super.key,
    required this.settings,
    required this.query,
    required this.currentMonth,
  });

  final AppSettings settings;
  final String query;
  final DateTime currentMonth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (DailyDesignTokens.of(context) != null) {
      return DesignQuickView(
        settings: settings,
        query: query,
        month: currentMonth,
      );
    }
    final range = calendarMonthRange(currentMonth, settings.weekStartsOnMonday);
    final eventsAsync = ref.watch(eventsInRangeProvider(range));

    return ColoredBox(
      color: DailyUi.pageBackground(context),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              DailyUi.isDesktop ? 24 : 16,
              DailyUi.isDesktop ? 22 : 16,
              DailyUi.isDesktop ? 24 : 16,
              18,
            ),
            child: eventsAsync.when(
              skipLoadingOnReload: true,
              data: (events) {
                final visibleEvents = filterVisibleCalendarEvents(
                  events,
                  settings,
                  query,
                );
                final groups = _quickTodoGroups(
                  visibleEvents,
                  settings,
                  currentMonth,
                );
                final monthLabel = DateFormat.yMMMM(
                  Localizations.localeOf(context).toLanguageTag(),
                ).format(currentMonth);
                final title = DailyPageTitle(
                  title: context.tr('빠른 보기'),
                  subtitle: context.tr(
                    '{month} · 일정 {count}개',
                    args: {
                      'month': monthLabel,
                      'count': groups.fold<int>(
                        0,
                        (count, group) => count + group.events.length,
                      ),
                    },
                  ),
                );
                final inset = MediaQuery.paddingOf(context);
                return LayoutBuilder(
                  builder: (context, constraints) => CustomScrollView(
                    key: const ValueKey('quick-view-list'),
                    primary: false,
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.only(top: inset.top, bottom: 18),
                        sliver: SliverToBoxAdapter(child: title),
                      ),
                      if (groups.isEmpty)
                        SliverToBoxAdapter(
                          child: _QuickTodoEmptyState(
                            message: context.tr('일정이 없어요.'),
                          ),
                        )
                      else
                        _cards(context, ref, groups, constraints.maxWidth),
                      SliverPadding(
                        padding: EdgeInsets.only(bottom: inset.bottom),
                      ),
                    ],
                  ),
                );
              },
              error: (error, stackTrace) => CalendarLoadError(range: range),
              loading: () => const SizedBox(
                height: 140,
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The cards side by side in columns. Only the rows on screen are built, so
  /// opening a month with many events does not hold up the slide (#1867).
  Widget _cards(
    BuildContext context,
    WidgetRef ref,
    List<_QuickTodoGroup> groups,
    double width,
  ) {
    const spacing = 12.0;
    final columns = _quickTodoColumnCount(width);
    final cardWidth = (width - spacing * (columns - 1)) / columns;
    // Cards keep their own height: each goes under the shortest column instead
    // of waiting for the tallest card of a row. Heights account for titles that
    // wrap to a second line at this card width.
    final placement = assignQuickTodoColumns([
      for (final group in groups)
        quickTodoCardHeight([
          for (final event in group.events)
            _quickTodoTitleLines(
              context,
              event,
              cardWidth - _quickTodoRowChromeWidth,
            ),
        ]),
    ], columns);
    return SliverCrossAxisGroup(
      slivers: [
        for (var c = 0; c < columns; c++) ...[
          if (c > 0)
            const SliverConstrainedCrossAxis(
              maxExtent: spacing,
              sliver: SliverToBoxAdapter(),
            ),
          SliverCrossAxisExpanded(
            flex: 1,
            sliver: SliverMainAxisGroup(
              slivers: [
                for (final index in placement[c]) ...[
                  if (index != placement[c].first)
                    const SliverPadding(padding: EdgeInsets.only(top: spacing)),
                  // Columns hold cards out of category order; the sort key
                  // restores it for screen readers.
                  SliverSemantics(
                    sortKey: OrdinalSortKey(index.toDouble()),
                    sliver: _QuickTodoCategoryCard(
                      group: groups[index],
                      onCompletedChanged: (event, completed) async {
                        if (blockedByRequiredUpdate(context, ref)) return;
                        await ref
                            .read(eventCommandServiceProvider)
                            .setCompleted(event, completed);
                      },
                      onOpen: (event) => showQuickEventDetails(context, event),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  List<_QuickTodoGroup> _quickTodoGroups(
    List<CalendarEvent> events,
    AppSettings settings,
    DateTime month,
  ) {
    // The query covers the month grid's 42 days; the title names one month.
    final monthStart = DateTime(month.year, month.month);
    final monthEnd = DateTime(month.year, month.month + 1);
    final categoryOrder = settings.categories
        .map((category) => category.id)
        .toList(growable: false);
    final sorted = sortedCalendarEvents(
      events.where(
        (event) =>
            !event.holiday &&
            !event.readOnly &&
            !event.systemEvent &&
            event.overlaps(monthStart, monthEnd),
      ),
      priority: settings.calendarEventSortPriority,
      categoryOrder: categoryOrder,
    );
    final byCategory = <String, List<CalendarEvent>>{};
    final categories = <String, EventCategory>{
      for (final category in settings.categories) category.id: category,
    };
    for (final event in sorted) {
      categories.putIfAbsent(event.category.id, () => event.category);
      byCategory.putIfAbsent(event.category.id, () => []).add(event);
    }
    return [
      for (final category in categories.values)
        if (byCategory[category.id]?.isNotEmpty ?? false)
          _QuickTodoGroup(category, byCategory[category.id]!),
    ];
  }

  int _quickTodoColumnCount(double width) {
    return quickTodoColumnCountForPlatform(defaultTargetPlatform, width);
  }
}

Future<void> showQuickEventDetails(BuildContext context, CalendarEvent event) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => EventDetailsPanel(
      date: event.startAt,
      events: [event],
      initialEvent: event,
    ),
  );
}

class QuickMonthPageView extends StatefulWidget {
  const QuickMonthPageView({
    super.key,
    required this.month,
    required this.onMonthChanged,
    required this.pageBuilder,
  });

  final DateTime month;
  final ValueChanged<DateTime> onMonthChanged;
  final Widget Function(BuildContext, DateTime) pageBuilder;

  @override
  State<QuickMonthPageView> createState() => _QuickMonthPageViewState();
}

class _QuickMonthPageViewState extends State<QuickMonthPageView> {
  static const _initialPage = 12000;
  late final DateTime _anchorMonth;
  late final PageController _controller;
  final _wheelNavigation = MouseWheelPageNavigation();
  int _currentPage = _initialPage;
  bool _applyingExternalMonth = false;
  int _externalRevision = 0;
  DateTime? _lastTrackpadMove;

  @override
  void initState() {
    super.initState();
    _anchorMonth = DateTime(widget.month.year, widget.month.month);
    _controller = PageController(initialPage: _initialPage);
  }

  DateTime _monthForPage(int page) =>
      DateTime(_anchorMonth.year, _anchorMonth.month + page - _initialPage);

  @override
  void didUpdateWidget(covariant QuickMonthPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target =
        _initialPage +
        (widget.month.year - _anchorMonth.year) * 12 +
        widget.month.month -
        _anchorMonth.month;
    if (target == _currentPage || !_controller.hasClients) return;
    _wheelNavigation.reset();
    _currentPage = target;
    _applyingExternalMonth = true;
    final revision = ++_externalRevision;
    unawaited(
      _controller
          .animateToPage(
            target,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (mounted && revision == _externalRevision) {
              _applyingExternalMonth = false;
            }
          }),
    );
  }

  @override
  void dispose() {
    _wheelNavigation.reset();
    _controller.dispose();
    super.dispose();
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    final delta = primaryPointerPageNavigationDelta(context, event);
    if (delta == null || !_controller.hasClients) return;
    final scroll = event as PointerScrollEvent;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted || !_controller.hasClients) return;
      event.respond(allowPlatformDefault: false);
      if (isWindowsMouseWheel(context, scroll)) {
        _wheelNavigation.scheduleWindowsBurst(
          controller: _controller,
          currentPage: _currentPage,
          axis: primaryMouseWheelAxis(scroll),
          direction: delta.sign.toInt(),
        );
      } else {
        if (event.kind != PointerDeviceKind.mouse) {
          final now = DateTime.now();
          if (_lastTrackpadMove != null &&
              now.difference(_lastTrackpadMove!) <
                  const Duration(milliseconds: 280)) {
            return;
          }
          _lastTrackpadMove = now;
        }
        _wheelNavigation.animateUncoalesced(
          controller: _controller,
          currentPage: _currentPage,
          direction: delta.sign.toInt(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    key: const ValueKey('quick-view-pointer-navigation'),
    behavior: HitTestBehavior.opaque,
    onPointerSignal: _handlePointerSignal,
    onPointerPanZoomStart: (_) => _wheelNavigation.reset(),
    child: PageView.builder(
      key: const ValueKey('quick-view-month-pages'),
      controller: _controller,
      scrollDirection: Axis.horizontal,
      physics: calendarPagePhysics(context),
      onPageChanged: (index) {
        if (_applyingExternalMonth || index == _currentPage) return;
        _currentPage = index;
        widget.onMonthChanged(_monthForPage(index));
      },
      itemBuilder: (context, index) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerSignal: _handlePointerSignal,
        child: widget.pageBuilder(context, _monthForPage(index)),
      ),
    ),
  );
}

class _QuickTodoGroup {
  const _QuickTodoGroup(this.category, this.events);

  final EventCategory category;
  final List<CalendarEvent> events;
}

class _QuickTodoEmptyState extends StatelessWidget {
  const _QuickTodoEmptyState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: DailyUi.groupedSurface(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: DailyUi.separator(context).withValues(alpha: 0.78),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 38),
        child: Column(
          children: [
            Icon(
              Icons.check_circle_outline_rounded,
              color: DailyUi.tertiaryText(context),
              size: 34,
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: DailyUi.secondaryText(context),
                fontSize: 14,
                fontWeight: FontWeight.w600,
                letterSpacing: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A sliver: the header and the rows of one category.
class _QuickTodoCategoryCard extends StatelessWidget {
  const _QuickTodoCategoryCard({
    required this.group,
    required this.onCompletedChanged,
    required this.onOpen,
  });

  final _QuickTodoGroup group;
  final Future<void> Function(CalendarEvent event, bool completed)
  onCompletedChanged;
  final ValueChanged<CalendarEvent> onOpen;

  @override
  Widget build(BuildContext context) {
    final categoryColor = Color(group.category.colorValue);
    final completedSignature = Object.hashAll(
      group.events.where((event) => event.completed).map(calendarEventOrderKey),
    );
    final surface = DailyUi.groupedSurface(context);
    const inner = Radius.circular(13);
    final header = Container(
      key: ValueKey('quick-todo-category-${group.category.id}'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      color: categoryColor.withValues(
        alpha: Theme.of(context).brightness == Brightness.dark ? 0.16 : 0.09,
      ),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: categoryColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.categoryName(
                id: group.category.id,
                label: group.category.label,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                letterSpacing: 0,
              ),
            ),
          ),
          Text(
            '${group.events.where((event) => event.completed).length}/${group.events.length}',
            style: TextStyle(
              color: DailyUi.secondaryText(context),
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
    final keys = [
      for (final event in group.events)
        ValueKey('quick-todo-slide-${calendarEventOrderKey(event)}'),
    ];
    return DecoratedSliver(
      decoration: BoxDecoration(
        color: surface,
        border: Border.all(
          color: DailyUi.separator(context).withValues(alpha: 0.78),
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      sliver: SliverPadding(
        // The border's own width.
        padding: const EdgeInsets.all(1),
        sliver: SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(top: inner),
                child: header,
              ),
            ),
            SliverList.builder(
              itemCount: group.events.length,
              // A moved row keeps its state, which its slide starts from.
              findChildIndexCallback: (key) {
                final index = keys.indexOf(key as ValueKey<String>);
                return index < 0 ? null : index;
              },
              // ReorderSlide reads where a row is each time it is painted.
              addRepaintBoundaries: false,
              itemBuilder: (context, index) {
                final last = index == group.events.length - 1;
                return CalendarEventSurface(
                  key: keys[index],
                  color: surface,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // A completed row moves to the end of its card (#1270).
                      ReorderSlide(
                        index: index,
                        trigger: completedSignature,
                        // Moves with the row, and has no color of its own: a
                        // row slides over the others.
                        child: Material(
                          type: MaterialType.transparency,
                          borderRadius: last
                              ? const BorderRadius.vertical(bottom: inner)
                              : null,
                          clipBehavior: last ? Clip.antiAlias : Clip.none,
                          child: _QuickTodoRow(
                            event: group.events[index],
                            onCompletedChanged: onCompletedChanged,
                            onOpen: onOpen,
                          ),
                        ),
                      ),
                      if (!last)
                        Divider(
                          height: 1,
                          indent: 46,
                          color: DailyUi.separator(context),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickTodoRow extends StatelessWidget {
  const _QuickTodoRow({
    required this.event,
    required this.onCompletedChanged,
    required this.onOpen,
  });

  final CalendarEvent event;
  final Future<void> Function(CalendarEvent event, bool completed)
  onCompletedChanged;
  final ValueChanged<CalendarEvent> onOpen;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dateLabel = DateFormat.Md(locale).format(event.startAt);
    final timeLabel = event.allDay
        ? context.tr('종일')
        : eventTimeLabel(context, event.startAt);
    final titleStyle = calendarEventCompletionStyle(
      context,
      Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
      completed: event.completed,
      eventColor: Color(event.colorValue),
    );
    final eventKey = event.occurrenceId ?? event.id;
    return Row(
      children: [
        Checkbox(
          key: ValueKey('quick-todo-checkbox-$eventKey'),
          value: event.completed,
          semanticLabel:
              '${context.tr(event.completed ? '미완료로 되돌리기' : '완료')}, '
              '${context.l10n.eventTitle(event.title, holiday: event.holiday)}',
          shape: const CircleBorder(),
          side: BorderSide(color: DailyUi.tertiaryText(context), width: 1.8),
          activeColor: DailyUi.success,
          onChanged: (value) {
            if (value != null) {
              unawaited(onCompletedChanged(event, value));
            }
          },
        ),
        Expanded(
          child: EventCompletionAction(
            event: event,
            builder: (onDoubleTap) => InkWell(
              key: ValueKey('quick-todo-open-$eventKey'),
              onTap: () => onOpen(event),
              onDoubleTap: onDoubleTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 11, 11, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: Text(
                        context.l10n.eventTitle(
                          event.title,
                          holiday: event.holiday,
                        ),
                        textAlign: TextAlign.start,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle.copyWith(
                          fontSize: 14,
                          height: 1.25,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    SizedBox(
                      width: double.infinity,
                      child: Text(
                        '$dateLabel · $timeLabel',
                        textAlign: TextAlign.start,
                        style: TextStyle(
                          color: DailyUi.secondaryText(context),
                          fontSize: 11,
                          height: 1.25,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
