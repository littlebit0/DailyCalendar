import 'dart:async';

import '../../../core/update/update_required_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/analytics/product_analytics.dart';
import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/recurring_event_edit.dart';
import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/calendar/event_time_label.dart';
import '../../../core/calendar/calendar_period_label.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/calendar/calendar_event_span.dart';
import '../../../core/calendar/korean_lunar_calendar.dart';
import '../../../core/maps/map_launcher.dart';
import '../../../core/lms/coursemos_parser.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/event_completion_style.dart';
import '../../../core/theme/calendar_date_color.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/weather/weather_widgets.dart';
import '../../../core/time/calendar_clock.dart';
import '../../../core/widgets/dialog_actions.dart';
import '../../../core/widgets/reorder_slide.dart';
import '../../calendar/widgets/calendar_event_drag_layer.dart';
import '../application/event_command_service.dart';
import '../domain/calendar_event.dart';
import '../domain/event_category.dart';
import '../domain/event_draft.dart';
import 'event_editor_dialog.dart';
import 'event_save_failure.dart';
import 'event_template_actions.dart';
import 'lms_event_status.dart';
import 'design_event_row.dart';
import 'event_completion_action.dart';
import '../../timetable/data/timetable_store.dart';
import '../../timetable/presentation/timetable_schedule.dart';

enum _RecurringChangeScope { onlyThis, future, all }

class EventDetailsPanel extends ConsumerWidget {
  const EventDetailsPanel({
    super.key,
    required this.date,
    required this.events,
    this.scrollController,
    this.scrollPhysics,
    this.initialEvent,
    this.onEventDropped,
    this.onEventDragStateChanged,
    this.onEventDragInteractionStateChanged,
    this.onEventDragGlobalPositionChanged,
    this.compactDragFeedbackListenable,
    this.dragFeedbackSpecListenable,
    this.dragOrigin = CalendarEventDragOrigin.calendar,
    this.colorWeekdayOnly = false,
    this.prefetchAdjacentDays = false,
    this.split = false,
    this.onHandleTap,
  });

  final DateTime date;
  final List<CalendarEvent> events;
  final ScrollController? scrollController;
  final ScrollPhysics? scrollPhysics;
  final CalendarEvent? initialEvent;
  final CalendarEventDropCallback? onEventDropped;
  final ValueChanged<bool>? onEventDragStateChanged;
  final ValueChanged<bool>? onEventDragInteractionStateChanged;
  final ValueChanged<Offset>? onEventDragGlobalPositionChanged;
  final ValueListenable<bool>? compactDragFeedbackListenable;
  final ValueListenable<CalendarEventDragFeedbackSpec>?
  dragFeedbackSpecListenable;
  final CalendarEventDragOrigin dragOrigin;
  final bool colorWeekdayOnly;

  /// Keeps the previous and next day's queries loaded so a day swipe shows
  /// the new day's events at once instead of a loading indicator.
  final bool prefetchAdjacentDays;

  /// Shows the date and the lasting events beside the list, below a calendar.
  final bool split;

  /// Opens or closes the list where a mouse cannot drag it.
  final VoidCallback? onHandleTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (prefetchAdjacentDays) {
      for (final delta in const [-1, 1]) {
        ref.listen(
          eventsInRangeProvider(
            _dayRange(shiftCalendarDateByDays(date, delta)),
          ),
          (_, _) {},
        );
      }
    }
    // Timetable edits and sync refresh lecture-mode change rows at once (#771).
    final timetable = ref.watch(timetableStoreProvider);
    return ListenableBuilder(
      listenable: timetable,
      builder: (context, _) => _buildPanel(context, ref, timetable),
    );
  }

  Widget _buildPanel(
    BuildContext context,
    WidgetRef ref,
    TimetableStore timetable,
  ) {
    final settings = ref.watch(appSettingsProvider);
    final selectedEvent = initialEvent;
    if (selectedEvent != null) {
      return _EventDetailSheet(
        event: selectedEvent,
        onEdit: selectedEvent.readOnly
            ? null
            : (event) => unawaited(
                _editEvent(
                  context,
                  ref,
                  event,
                  settings.categories,
                  settings.defaultReminderMinutesList,
                ),
              ),
        onDelete: selectedEvent.readOnly || selectedEvent.lms != null
            ? null
            : (event) => unawaited(_deleteEvent(context, ref, event)),
      );
    }
    final dateLabel = _formatDateLabel(context, date);
    final weekday = DateFormat.EEEE(
      Localizations.localeOf(context).toLanguageTag(),
    ).format(date);
    final weekdayIndex = dateLabel.indexOf(weekday);
    final weekdayColor = colorWeekdayOnly
        ? calendarDateAccent(
            date,
            isHoliday:
                settings.calendarShowHolidays &&
                ref.read(koreanHolidayServiceProvider).isPublicHoliday(date),
            holidayColorValue: settings.holidayCategory.colorValue,
            brightness: Theme.of(context).brightness,
          )
        : null;
    final liveEventsAsync = ref.watch(eventsInRangeProvider(_dayRange(date)));
    final searchQuery = ref.watch(calendarSearchQueryProvider);
    final changeDays = lectureModeChangesShown(settings, searchQuery)
        ? [date]
        : const <DateTime>[];
    final dayEvents = liveEventsAsync.maybeWhen(
      skipLoadingOnReload: true,
      // The live result is unfiltered: apply the calendar's display policy again.
      data: (items) => _eventsForDay(
        withLectureModeChanges(
          context,
          timetable,
          changeDays,
          filterVisibleCalendarEvents(items, settings, searchQuery),
        ),
        date,
        settings,
      ),
      orElse: () => sortedCalendarEvents(
        withLectureModeChanges(context, timetable, changeDays, events),
        priority: settings.calendarEventSortPriority,
        categoryOrder: settings.categories
            .map((category) => category.id)
            .toList(),
        manualOrder:
            settings
                .calendarManualEventOrders[calendarDateKey(date)]
                ?.eventKeys ??
            const <String>[],
      ),
    );
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (scrollController != null)
          Center(
            child: Container(
              key: const ValueKey('day-sheet-drag-handle'),
              width: 36,
              height: 5,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: DailyUi.secondaryText(context),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text.rich(
                  key: const ValueKey('event-details-date-label'),
                  TextSpan(
                    children: weekdayColor != null && weekdayIndex >= 0
                        ? [
                            TextSpan(
                              text: dateLabel.substring(0, weekdayIndex),
                            ),
                            TextSpan(
                              text: weekday,
                              style: TextStyle(color: weekdayColor),
                            ),
                            TextSpan(
                              text: dateLabel.substring(
                                weekdayIndex + weekday.length,
                              ),
                            ),
                          ]
                        : [TextSpan(text: dateLabel)],
                  ),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            IconButton(
              tooltip: context.tr('일정 추가'),
              onPressed: () => _addEvent(
                context,
                ref,
                settings.categories,
                settings.defaultReminderMinutesList,
              ),
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        CalendarWeather(date: date, detailed: true),
        const SizedBox(height: 12),
      ],
    );
    if (DailyDesignTokens.of(context) case final tokens?) {
      return _buildDesigned(
        context,
        ref,
        tokens,
        settings,
        dayEvents,
        loading:
            !liveEventsAsync.hasValue &&
            !liveEventsAsync.hasError &&
            events.isEmpty,
      );
    }
    final list = dayEvents.isEmpty
        ? ListView(
            controller: scrollController,
            physics: scrollPhysics ?? const AlwaysScrollableScrollPhysics(),
            padding: scrollController == null
                ? EdgeInsets.zero
                : const EdgeInsets.all(16),
            children: [
              if (scrollController != null) header,
              // A date opened without preloaded events must not claim it is
              // empty before its own query answers.
              if (!liveEventsAsync.hasValue &&
                  !liveEventsAsync.hasError &&
                  events.isEmpty)
                const Center(
                  key: ValueKey('event-details-loading'),
                  child: CircularProgressIndicator.adaptive(),
                )
              else
                Text(
                  context.tr('일정이 없어요.'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
            ],
          )
        : _DraggableEventList(
            header: scrollController == null ? null : header,
            date: date,
            events: dayEvents,
            scrollController: scrollController,
            scrollPhysics: scrollPhysics,
            onEventDropped: onEventDropped,
            onEventDragStateChanged: onEventDragStateChanged,
            onEventDragInteractionStateChanged:
                onEventDragInteractionStateChanged,
            onEventDragGlobalPositionChanged: onEventDragGlobalPositionChanged,
            compactDragFeedbackListenable: compactDragFeedbackListenable,
            dragFeedbackSpecListenable: dragFeedbackSpecListenable,
            dragOrigin: dragOrigin,
            itemBuilder: (context, event) => _EventTile(
              event: event,
              onOpen: () => openTimetableProjection(context, ref, event)
                  ? null
                  : _openEventDetails(
                      context,
                      ref,
                      event,
                      settings.categories,
                      settings.defaultReminderMinutesList,
                    ),
              onEdit: event.readOnly
                  ? null
                  : () => _editEvent(
                      context,
                      ref,
                      event,
                      settings.categories,
                      settings.defaultReminderMinutesList,
                    ),
              onDelete: event.readOnly || event.lms != null
                  ? null
                  : () => _deleteEvent(context, ref, event),
            ),
          );
    final panel = Material(
      color: scrollController == null
          ? Theme.of(context).colorScheme.surface
          : DailyUi.groupedSurface(context),
      child: scrollController != null
          ? list
          : Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  header,
                  Expanded(child: list),
                ],
              ),
            ),
    );
    if (onEventDropped == null) {
      return panel;
    }
    return CalendarEventDateDropTarget(
      key: const ValueKey('event-details-date-drop-target'),
      date: date,
      onEventDropped: onEventDropped,
      child: panel,
    );
  }

  /// The redesigned day: date, one line about the day, lasting events with
  /// their progress, then the day's own events.
  Widget _buildDesigned(
    BuildContext context,
    WidgetRef ref,
    DailyDesignTokens tokens,
    AppSettings settings,
    List<CalendarEvent> dayEvents, {
    required bool loading,
  }) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final sheet = scrollController != null;
    final lasting = dayEvents.where(isLastingEvent).toList();
    final rail = tokens.design == DailyDesign.rail;
    var own = dayEvents.where((event) => !isLastingEvent(event)).toList();
    // The rail design keeps what the school gave apart from the rest.
    final school = rail ? own.where(isSchoolEvent).toList() : own;
    final personal = rail
        ? own.where((event) => !isSchoolEvent(event)).toList()
        : const <CalendarEvent>[];
    own = [...school, ...personal];
    final dropped = onEventDropped;
    // The rail design lists the groups one after the other: a row only has a
    // place among its own.
    List<CalendarEvent> groupOf(
      CalendarEvent event,
      Iterable<CalendarEvent> events,
    ) => [
      for (final other in events)
        if (!rail || isSchoolEvent(other) == isSchoolEvent(event)) other,
    ];
    // The list leaves lasting events out; the drop counts them.
    CalendarEventDropCallback? indexed(List<CalendarEvent> shown) =>
        dropped == null
        ? null
        : (drag, target, index) {
            final key = calendarEventOrderKey(drag.event);
            final above = shown
                .where((event) => calendarEventOrderKey(event) != key)
                .take(index);
            return dropped(
              drag,
              target,
              dropIndexAmongAll(
                dayEvents,
                groupOf(drag.event, shown),
                drag.event,
                groupOf(drag.event, above).length,
              ),
            );
          };
    void open(CalendarEvent event) {
      if (openTimetableProjection(context, ref, event)) return;
      unawaited(
        _openEventDetails(
          context,
          ref,
          event,
          settings.categories,
          settings.defaultReminderMinutesList,
        ),
      );
    }

    void add() => unawaited(
      _addEvent(
        context,
        ref,
        settings.categories,
        settings.defaultReminderMinutesList,
      ),
    );
    final weather = WeatherScope.of(context)?.forDate(date);
    final temperatures = [
      if (weather?.low != null) '${weather!.low!.round()}°',
      if (weather?.high != null) '${weather!.high!.round()}°',
    ].join(' / ');
    final lunar = settings.showLunarDates
        ? const KoreanLunarCalendar().fromSolar(date)
        : null;
    final summary = [
      // The two-pane title says it itself.
      if (tokens.design != DailyDesign.twoPane &&
          DateUtils.isSameDay(date, CalendarClock.todayOf(context)))
        context.tr('오늘'),
      if (lunar != null)
        context.tr('음력 {date}', args: {'date': lunar.shortLabel}),
      if (weather != null)
        '${conditionLabel(context, weather.condition)} $temperatures'.trim(),
    ].join(' · ');
    // The day view already names the day in its header and has the add button.
    // The scroll design has its title in the list.
    final dayView = !sheet && colorWeekdayOnly;
    final titled = !dayView || tokens.design == DailyDesign.scroll;
    final twoPane = tokens.design == DailyDesign.twoPane;
    final scroll = tokens.design == DailyDesign.scroll;
    Widget lastingEvent(CalendarEvent event) => CalendarEventDraggable(
      key: ValueKey('event-drag-${event.occurrenceId ?? event.id}'),
      event: event,
      grabbedDateAt: (_) => date,
      enabled: dropped != null,
      onDragStateChanged: onEventDragStateChanged,
      onDragInteractionStateChanged: onEventDragInteractionStateChanged,
      onDragGlobalPositionChanged: onEventDragGlobalPositionChanged,
      compactFeedbackListenable: compactDragFeedbackListenable,
      feedbackSpecListenable: dragFeedbackSpecListenable,
      origin: dragOrigin,
      child: DesignLastingProgress(
        event: event,
        day: date,
        onTap: () => open(event),
      ),
    );
    final header = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sheet)
            Semantics(
              button: onHandleTap != null,
              label: onHandleTap == null ? null : context.tr('목록 높이 바꾸기'),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onHandleTap,
                child: Center(
                  child: Container(
                    key: const ValueKey('day-sheet-drag-handle'),
                    width: 36,
                    height: 5,
                    margin: twoPane
                        ? const EdgeInsets.symmetric(vertical: 8)
                        : const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: tokens.dim.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            ),
          if (twoPane)
            _TwoPaneDayTitle(date: date, summary: summary, onAdd: add)
          else
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (titled)
                        DesignHighlight(
                          child: Text(
                            '${designDateLabel(context, date)} '
                            '${DateFormat.EEEE(locale).format(date)}',
                            key: const ValueKey('event-details-date-label'),
                            style: TextStyle(
                              fontSize: scroll && dayView ? 30 : 24,
                              height: 1.25,
                              letterSpacing: -0.7,
                              fontWeight: FontWeight.w700,
                              color: tokens.ink,
                            ),
                          ),
                        ),
                      if (summary.isNotEmpty)
                        Text(
                          summary,
                          style: designMetaStyle(context).copyWith(
                            fontSize: scroll ? 15 : null,
                            height: scroll ? 1.6 : null,
                          ),
                        ),
                    ],
                  ),
                ),
                if (!dayView && !split)
                  IconButton(
                    key: const ValueKey('day-add-event'),
                    tooltip: context.tr('일정 추가'),
                    onPressed: add,
                    style: IconButton.styleFrom(
                      backgroundColor: tokens.soft,
                      foregroundColor: tokens.ink,
                      fixedSize: const Size.square(44),
                      shape: const CircleBorder(),
                    ),
                    icon: const Icon(Icons.add),
                  ),
              ],
            ),
          if (rail) ...[
            if (split) ...[
              for (final event in lasting) lastingEvent(event),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('day-add-event'),
                onPressed: add,
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.accent,
                  foregroundColor: tokens.onAccent,
                  minimumSize: const Size.fromHeight(48),
                ),
                icon: const Icon(Icons.add),
                label: Text(context.tr('일정 추가')),
              ),
            ],
          ] else if (lasting.isNotEmpty && twoPane)
            _LastingCard(
              tokens: tokens,
              events: lasting,
              children: [for (final event in lasting) lastingEvent(event)],
            )
          else if (lasting.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 2),
              child: Semantics(
                header: true,
                child: Text(
                  context.tr('이어지는 일정'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: tokens.sub,
                  ),
                ),
              ),
            ),
            for (final event in lasting) lastingEvent(event),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
    // Holidays stay first and done events last, whatever the order says.
    final orderable = own
        .where((event) => !event.holiday && !event.completed)
        .toList();
    final bottom = MediaQuery.paddingOf(context).bottom;
    // The circles of the rows are 8 wider than what they draw.
    final padding = EdgeInsets.fromLTRB(
      8,
      twoPane
          ? 0
          : sheet
          ? 16
          : 8,
      8,
      16 + bottom,
    );
    Widget listOf(
      List<CalendarEvent> own, {
      required EdgeInsets padding,
      Widget? header,
      Widget? footer,
    }) => own.isEmpty
        ? ListView(
            controller: scrollController,
            physics: scrollPhysics ?? const AlwaysScrollableScrollPhysics(),
            padding: padding,
            children: [
              ?header,
              if (loading)
                const Center(
                  key: ValueKey('event-details-loading'),
                  child: CircularProgressIndicator.adaptive(),
                )
              else if (lasting.isEmpty)
                _DesignedEmptyDay(tokens: tokens, onAdd: add),
              ?footer,
            ],
          )
        : _DraggableEventList(
            header: header,
            footer: footer,
            itemSpacing: rail ? 0 : null,
            padding: padding,
            date: date,
            events: own,
            scrollController: scrollController,
            scrollPhysics: scrollPhysics,
            onEventDropped: indexed(own),
            onEventDragStateChanged: onEventDragStateChanged,
            onEventDragInteractionStateChanged:
                onEventDragInteractionStateChanged,
            onEventDragGlobalPositionChanged: onEventDragGlobalPositionChanged,
            compactDragFeedbackListenable: compactDragFeedbackListenable,
            dragFeedbackSpecListenable: dragFeedbackSpecListenable,
            dragOrigin: dragOrigin,
            itemBuilder: (context, event) => _framed(
              context,
              tokens,
              event,
              own,
              DesignEventRow(
                event: event,
                tapKey: ValueKey('event-open-${event.id}'),
                circleFirst: !scroll,
                large: scroll,
                alwaysCategory: true,
                minHeight: scroll ? 76 : 56,
                onTap: () => open(event),
                trailing: event.readOnly
                    ? null
                    : PopupMenuButton<VoidCallback>(
                        key: ValueKey('event-menu-${event.id}'),
                        tooltip: context.tr('더 보기'),
                        icon: Icon(Icons.more_horiz, color: tokens.sub),
                        onSelected: (action) => action(),
                        itemBuilder: (_) => [
                          _menuItem(
                            context,
                            'event-edit-${event.id}',
                            Icons.edit_outlined,
                            '수정',
                            () => unawaited(
                              _editEvent(
                                context,
                                ref,
                                event,
                                settings.categories,
                                settings.defaultReminderMinutesList,
                              ),
                            ),
                          ),
                          if (dropped != null &&
                              groupOf(event, orderable).length > 1 &&
                              orderable.contains(event))
                            _menuItem(
                              context,
                              'event-reorder-${event.id}',
                              Icons.drag_indicator,
                              '순서 바꾸기',
                              () => unawaited(
                                _showReorderSheet(
                                  context,
                                  dayEvents,
                                  groupOf(event, orderable),
                                  dropped,
                                ),
                              ),
                            ),
                          if (event.lms == null) ...[
                            _menuItem(
                              context,
                              'event-template-${event.id}',
                              Icons.content_copy_outlined,
                              '템플릿으로 저장',
                              () => unawaited(
                                _saveAsTemplate(context, ref, event),
                              ),
                            ),
                            _menuItem(
                              context,
                              'event-delete-${event.id}',
                              Icons.delete_outline,
                              '삭제',
                              () =>
                                  unawaited(_deleteEvent(context, ref, event)),
                              danger: true,
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          );
    final progress = rail && !split && lasting.isNotEmpty
        ? Container(
            margin: const EdgeInsets.fromLTRB(6, 12, 6, 0),
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [for (final event in lasting) lastingEvent(event)],
            ),
          )
        : null;
    final list = listOf(
      own,
      padding: padding,
      header: split ? null : header,
      footer: progress,
    );
    final panel = split
        ? Material(
            color: tokens.group,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 9,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(16, 16, 8, 16 + bottom),
                    child: header,
                  ),
                ),
                if (rail)
                  Expanded(
                    flex: 20,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8, right: 16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final events in [
                            if (school.isNotEmpty) school,
                            if (personal.isNotEmpty || school.isEmpty) personal,
                          ])
                            Expanded(
                              child: listOf(
                                events,
                                padding: EdgeInsets.only(bottom: 16 + bottom),
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                else
                  Expanded(
                    flex: 11,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 16, 24, 16),
                      child: Material(
                        color: tokens.surface,
                        borderRadius: BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: list,
                      ),
                    ),
                  ),
              ],
            ),
          )
        : Material(
            color: twoPane || rail && (sheet || dayView)
                ? tokens.group
                : sheet
                ? tokens.surface
                : tokens.background,
            child: list,
          );
    if (dropped == null) return panel;
    return CalendarEventDateDropTarget(
      key: const ValueKey('event-details-date-drop-target'),
      date: date,
      onEventDropped: dropped,
      child: panel,
    );
  }

  /// [row] as the design frames it: below a rule in line with the title above
  /// the list, or as part of the card of its group among [events].
  Widget _framed(
    BuildContext context,
    DailyDesignTokens tokens,
    CalendarEvent event,
    List<CalendarEvent> events,
    Widget row,
  ) {
    if (tokens.design == DailyDesign.scroll) {
      return Container(
        margin: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tokens.line)),
        ),
        child: row,
      );
    }
    if (tokens.design != DailyDesign.rail) return row;
    final school = isSchoolEvent(event);
    final group = events.where((other) => isSchoolEvent(other) == school);
    bool same(CalendarEvent? other) =>
        other != null &&
        calendarEventOrderKey(other) == calendarEventOrderKey(event);
    final first = same(group.firstOrNull);
    final unsent = group
        .where(
          (event) =>
              !event.completed &&
              CoursemosParser.parseAssignmentCompletion(
                    event.lms?.submissionStatus ?? '',
                  ) ==
                  false,
        )
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A day without the school needs no names for its only card.
        if (first && events.any(isSchoolEvent))
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 5),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      context.tr(school ? '학교' : '개인'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                if (school && unsent > 0)
                  Text(
                    context.tr('LMS {count}개 미제출', args: {'count': unsent}),
                    style: designMetaStyle(
                      context,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 6),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.vertical(
              top: first ? const Radius.circular(16) : Radius.zero,
              bottom: same(group.lastOrNull)
                  ? const Radius.circular(16)
                  : Radius.zero,
            ),
          ),
          child: row,
        ),
      ],
    );
  }

  PopupMenuItem<VoidCallback> _menuItem(
    BuildContext context,
    String key,
    IconData icon,
    String label,
    VoidCallback action, {
    bool danger = false,
  }) {
    final color = danger
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.onSurface;
    return PopupMenuItem(
      key: ValueKey(key),
      value: action,
      child: Row(
        children: [
          Expanded(
            child: Text(context.tr(label), style: TextStyle(color: color)),
          ),
          const SizedBox(width: 24),
          Icon(icon, size: 22, color: color),
        ],
      ),
    );
  }

  Future<void> _showReorderSheet(
    BuildContext context,
    List<CalendarEvent> all,
    List<CalendarEvent> events,
    CalendarEventDropCallback onDropped,
  ) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _ReorderSheet(
      date: date,
      all: all,
      events: events,
      onDropped: onDropped,
    ),
  );

  Future<void> _saveAsTemplate(
    BuildContext context,
    WidgetRef ref,
    CalendarEvent event,
  ) async {
    String? failure;
    try {
      await saveDraftAsTemplate(context, ref, EventDraft.fromEvent(event));
    } on EventTemplateUnavailable catch (error) {
      failure = error.message;
    } on Object {
      failure = '템플릿을 저장하지 못했어요. 다시 시도해 주세요.';
    }
    if (failure != null && context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.tr(failure))));
    }
  }

  Future<void> _openEventDetails(
    BuildContext context,
    WidgetRef ref,
    CalendarEvent event,
    List<EventCategory> categories,
    List<int> defaultReminderMinutesList,
  ) async {
    if (!context.mounted) {
      return;
    }

    unawaited(
      ref
          .read(productAnalyticsProvider)
          .record(AnalyticsRecord.screenView(AnalyticsScreen.eventDetails))
          .catchError((_) {}),
    );
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => _EventDetailSheet(
        event: event,
        onEdit: event.readOnly
            ? null
            : (current) {
                Navigator.of(sheetContext).pop();
                unawaited(
                  _editEvent(
                    context,
                    ref,
                    current,
                    categories,
                    defaultReminderMinutesList,
                  ),
                );
              },
        onDelete: event.readOnly || event.lms != null
            ? null
            : (current) {
                Navigator.of(sheetContext).pop();
                unawaited(_deleteEvent(context, ref, current));
              },
      ),
    );
  }

  Future<void> _addEvent(
    BuildContext context,
    WidgetRef ref,
    List<EventCategory> categories,
    List<int> defaultReminderMinutesList,
  ) async {
    if (blockedByRequiredUpdate(context, ref)) return;
    final analytics = ref.read(productAnalyticsProvider);
    final stopwatch = Stopwatch()..start();
    unawaited(
      analytics
          .record(
            AnalyticsRecord.eventEditorOpened(
              AnalyticsEditorMode.create,
              trigger: AnalyticsTrigger.manual,
            ),
          )
          .catchError((_) {}),
    );
    final templateOptions = eventTemplateEditorOptions(context, ref);
    final notice = EventChangeNotice.of(context);
    // A quick add saves the event itself and closes the editor without a draft.
    var quickAdded = false;
    Future<EventDraft?> openEditor([EventDraft? failed]) => showDialog(
      context: context,
      useSafeArea: DailyDesignTokens.of(context) == null,
      builder: (_) => EventEditorDialog(
        failedDraft: failed,
        frequentPlaces: ref.read(settingsRepositoryProvider).frequentPlaces,
        loadPlaceEvents: ref
            .read(visibleEventRepositoryProvider)
            .allEventsForSync,
        templates: templateOptions.templates,
        onQuickAdd: (template, date) async {
          await templateOptions.onQuickAdd(template, date);
          quickAdded = true;
        },
        onSaveTemplate: templateOptions.onSaveTemplate,
        initialDate: date,
        categories: categories,
        defaultReminderMinutesList: defaultReminderMinutesList,
        alarmService: ref.read(alarmServiceProvider),
        use24HourTime: ref.read(appSettingsProvider).use24HourTime,
      ),
    );
    final draft = await openEditor();
    unawaited(
      analytics
          .record(
            AnalyticsRecord.eventEditorCompleted(
              AnalyticsEditorMode.create,
              outcome: draft == null && !quickAdded
                  ? AnalyticsOutcome.canceled
                  : AnalyticsOutcome.succeeded,
              durationMs: stopwatch.elapsedMilliseconds,
            ),
          )
          .catchError((_) {}),
    );
    if (draft != null) {
      if (updateRequired(ref)) {
        if (context.mounted) showUpdateRequiredNotice(context, ref);
        return;
      }
      final commandService = ref.read(eventCommandServiceProvider);
      // One id for every retry: saving again never adds a second event.
      final id = const Uuid().v4();
      await saveEditorDraft(
        draft,
        notice: notice,
        canReopen: () => context.mounted,
        save: (draft) => commandService.create(draft, id: id),
        reopen: openEditor,
      );
    }
  }

  Future<void> _editEvent(
    BuildContext context,
    WidgetRef ref,
    CalendarEvent event,
    List<EventCategory> categories,
    List<int> defaultReminderMinutesList,
  ) async {
    if (blockedByRequiredUpdate(context, ref)) return;
    final settingsRepository = ref.read(settingsRepositoryProvider);
    final notice = EventChangeNotice.of(context);
    final analytics = ref.read(productAnalyticsProvider);
    final stopwatch = Stopwatch()..start();
    unawaited(
      analytics
          .record(
            AnalyticsRecord.eventEditorOpened(
              AnalyticsEditorMode.edit,
              trigger: AnalyticsTrigger.manual,
            ),
          )
          .catchError((_) {}),
    );
    Future<EventDraft?> openEditor([EventDraft? failed]) => showDialog(
      context: context,
      useSafeArea: DailyDesignTokens.of(context) == null,
      builder: (_) => EventEditorDialog(
        failedDraft: failed,
        frequentPlaces: ref.read(settingsRepositoryProvider).frequentPlaces,
        loadPlaceEvents: ref
            .read(visibleEventRepositoryProvider)
            .allEventsForSync,
        initialDate: event.startAt,
        event: event,
        onSaveTemplate: (draft) => saveDraftAsTemplate(context, ref, draft),
        categories: categories,
        loadCategories: () => settingsRepository.load().categories,
        defaultReminderMinutesList: defaultReminderMinutesList,
        alarmService: ref.read(alarmServiceProvider),
        use24HourTime: ref.read(appSettingsProvider).use24HourTime,
      ),
    );
    final draft = await openEditor();
    unawaited(
      analytics
          .record(
            AnalyticsRecord.eventEditorCompleted(
              AnalyticsEditorMode.edit,
              outcome: draft == null
                  ? AnalyticsOutcome.canceled
                  : AnalyticsOutcome.succeeded,
              durationMs: stopwatch.elapsedMilliseconds,
            ),
          )
          .catchError((_) {}),
    );
    if (draft == null) {
      return;
    }
    if (updateRequired(ref)) {
      if (context.mounted) showUpdateRequiredNotice(context, ref);
      return;
    }

    await saveEditorDraft(
      draft,
      notice: notice,
      canReopen: () => context.mounted,
      save: (draft) => _saveEdited(context, ref, event, draft),
      reopen: openEditor,
    );
  }

  Future<void> _saveEdited(
    BuildContext context,
    WidgetRef ref,
    CalendarEvent event,
    EventDraft draft,
  ) async {
    final commandService = ref.read(eventCommandServiceProvider);
    if (!event.isRecurring) {
      await commandService.save(
        _applyDraft(event, draft),
        preserveCategory: !draft.categoryChanged,
        editDraft: draft,
      );
      return;
    }
    if (!context.mounted) {
      return;
    }

    final scope = await _showRecurringScopeDialog(
      context,
      title: context.tr('반복 일정 수정'),
      message: context.tr('어떤 일정을 수정할까요?'),
    );
    if (scope == null) {
      return;
    }
    if (updateRequired(ref)) {
      if (context.mounted) showUpdateRequiredNotice(context, ref);
      return;
    }

    await commandService.editRecurringOccurrence(
      occurrence: event,
      draft: draft,
      scope: switch (scope) {
        _RecurringChangeScope.onlyThis => RecurringEditScope.onlyThis,
        _RecurringChangeScope.future => RecurringEditScope.future,
        _RecurringChangeScope.all => RecurringEditScope.all,
      },
    );
  }

  static const _deleteFailure = '일정을 삭제하지 못했어요. 다시 시도해 주세요.';

  Future<void> _deleteEvent(
    BuildContext context,
    WidgetRef ref,
    CalendarEvent event,
  ) async {
    if (event.lms != null || blockedByRequiredUpdate(context, ref)) return;
    final commandService = ref.read(eventCommandServiceProvider);
    final notice = EventChangeNotice.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('일정 삭제')),
        content: Text(
          context.tr('"{title}" 일정을 삭제할까요?', args: {'title': event.title}),
        ),
        actions: dialogActions(context, [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.tr('취소')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: Text(context.tr('삭제')),
          ),
        ]),
      ),
    );
    if (confirmed != true) {
      return;
    }
    if (updateRequired(ref)) {
      if (context.mounted) showUpdateRequiredNotice(context, ref);
      return;
    }

    if (event.isRecurring) {
      if (!context.mounted) {
        return;
      }
      final scope = await _showRecurringScopeDialog(
        context,
        title: context.tr('반복 일정 삭제'),
        message: context.tr('어떤 일정을 삭제할까요?'),
        allScopeLabel: context.tr('전체 삭제'),
      );
      if (scope == null) {
        return;
      }
      if (updateRequired(ref)) {
        if (context.mounted) showUpdateRequiredNotice(context, ref);
        return;
      }
      try {
        switch (scope) {
          case _RecurringChangeScope.onlyThis:
            await commandService.deleteRecurringOccurrence(
              event,
              scope: RecurringMoveScope.onlyThis,
            );
          case _RecurringChangeScope.future:
            await commandService.deleteRecurringOccurrence(
              event,
              scope: RecurringMoveScope.future,
            );
          case _RecurringChangeScope.all:
            await commandService.delete(event.id);
        }
      } on EventWritesBlocked {
        if (context.mounted) showUpdateRequiredNotice(context, ref);
      } on EventEditTargetGone {
        notice.show('일정이 바뀌었어요. 다시 확인해 주세요.');
      } on Object {
        notice.show(_deleteFailure);
      }
    } else {
      try {
        await commandService.delete(event.id);
      } on Object {
        notice.show(_deleteFailure);
      }
    }
  }

  CalendarEvent _applyDraft(CalendarEvent event, EventDraft draft) =>
      draft.applyTo(event);

  Future<_RecurringChangeScope?> _showRecurringScopeDialog(
    BuildContext context, {
    required String title,
    required String message,
    String? allScopeLabel,
  }) {
    return showDialog<_RecurringChangeScope>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: dialogActions(context, [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.tr('취소')),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(_RecurringChangeScope.onlyThis),
            child: Text(context.tr('이 일정만')),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(_RecurringChangeScope.future),
            child: Text(context.tr('이 일정과 이후 일정')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(_RecurringChangeScope.all),
            child: Text(allScopeLabel ?? context.tr('전체 반복')),
          ),
        ]),
      ),
    );
  }

  String _formatDateLabel(BuildContext context, DateTime date) {
    return DateFormat.yMMMMEEEEd(
      context.l10n.locale.toLanguageTag(),
    ).format(date);
  }
}

/// Where a drop at [index] of the [shown] rows lands among [all] events of the
/// day. Both indexes leave the dragged event out.
int dropIndexAmongAll(
  List<CalendarEvent> all,
  List<CalendarEvent> shown,
  CalendarEvent dragged,
  int index,
) {
  final key = calendarEventOrderKey(dragged);
  List<String> rest(List<CalendarEvent> events) => [
    for (final event in events)
      if (calendarEventOrderKey(event) != key) calendarEventOrderKey(event),
  ];
  final shownKeys = rest(shown);
  final allKeys = rest(all);
  if (shownKeys.isEmpty) return allKeys.length;
  return index < shownKeys.length
      ? allKeys.indexOf(shownKeys[index])
      : allKeys.indexOf(shownKeys.last) + 1;
}

class _DesignedEmptyDay extends StatelessWidget {
  const _DesignedEmptyDay({required this.tokens, required this.onAdd});

  final DailyDesignTokens tokens;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
    child: Column(
      children: [
        Icon(Icons.event_outlined, size: 48, color: tokens.dim),
        const SizedBox(height: 12),
        Text(
          context.tr('일정이 없어요.'),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: tokens.ink,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.tr('이 날짜에 할 일을 적어 두세요.'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, color: tokens.sub),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: onAdd,
          style: FilledButton.styleFrom(
            backgroundColor: tokens.soft,
            foregroundColor: tokens.ink,
            minimumSize: const Size(160, 48),
            shape: const StadiumBorder(),
          ),
          child: Text(context.tr('일정 추가')),
        ),
      ],
    ),
  );
}

/// Orders one day's open events with a handle; a long press on the day list
/// does the same.
class _ReorderSheet extends StatefulWidget {
  const _ReorderSheet({
    required this.date,
    required this.all,
    required this.events,
    required this.onDropped,
  });

  final DateTime date;

  /// The whole day in its present order; [events] are the ones to order.
  final List<CalendarEvent> all;
  final List<CalendarEvent> events;
  final CalendarEventDropCallback onDropped;

  @override
  State<_ReorderSheet> createState() => _ReorderSheetState();
}

class _ReorderSheetState extends State<_ReorderSheet> {
  late final _all = [...widget.all];
  late final _events = [...widget.events];
  bool _saving = false;
  bool _failed = false;

  Future<void> _move(int from, int to) async {
    if (_saving || from == to) return;
    final all = [..._all];
    final events = [..._events];
    final event = _events[from];
    final index = dropIndexAmongAll(_all, _events, event, to);
    setState(() {
      _saving = true;
      _failed = false;
      _events.insert(to, _events.removeAt(from));
      _all
        ..remove(event)
        ..insert(index, event);
    });
    try {
      await performCalendarEventDrop(
        event,
        () => widget.onDropped(
          CalendarEventDragPayload(event, grabbedDate: widget.date),
          widget.date,
          index,
        ),
      );
    } catch (error, stack) {
      debugPrint('Reordering the day failed: $error\n$stack');
      // The calendar went back to the saved order, so the sheet does too.
      if (mounted) {
        setState(() {
          _failed = true;
          _all.setAll(0, all);
          _events.setAll(0, events);
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('순서 바꾸기'),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.tr(
                      _failed
                          ? '순서를 저장하지 못했어요. 다시 시도해 주세요.'
                          : '오른쪽 손잡이를 끌어 순서를 바꿔요.',
                    ),
                    style: _failed
                        ? designMetaStyle(
                            context,
                          ).copyWith(color: Theme.of(context).colorScheme.error)
                        : designMetaStyle(context),
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: ReorderableListView.builder(
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _events.length,
              onReorderItem: (from, to) => unawaited(_move(from, to)),
              itemBuilder: (context, index) => DesignEventRow(
                key: ValueKey(
                  'reorder-row-${calendarEventOrderKey(_events[index])}',
                ),
                event: _events[index],
                circleFirst: true,
                completable: false,
                minHeight: 60,
                onTap: null,
                trailing: ReorderableDragStartListener(
                  index: index,
                  child: SizedBox.square(
                    dimension: 44,
                    child: Icon(
                      Icons.drag_indicator,
                      semanticLabel: context.tr('순서 바꾸기'),
                      color: DailyUi.secondaryText(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _DraggableEventList extends StatefulWidget {
  const _DraggableEventList({
    required this.date,
    required this.events,
    required this.scrollController,
    this.scrollPhysics,
    required this.onEventDropped,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
    required this.onEventDragGlobalPositionChanged,
    required this.compactDragFeedbackListenable,
    required this.dragFeedbackSpecListenable,
    required this.dragOrigin,
    required this.itemBuilder,
    this.header,
    this.footer,
    this.padding,
    double? itemSpacing,
  }) : itemSpacing = itemSpacing ?? 8;

  final DateTime date;
  final List<CalendarEvent> events;
  final ScrollController? scrollController;
  final ScrollPhysics? scrollPhysics;
  final CalendarEventDropCallback? onEventDropped;
  final ValueChanged<bool>? onEventDragStateChanged;
  final ValueChanged<bool>? onEventDragInteractionStateChanged;
  final ValueChanged<Offset>? onEventDragGlobalPositionChanged;
  final ValueListenable<bool>? compactDragFeedbackListenable;
  final ValueListenable<CalendarEventDragFeedbackSpec>?
  dragFeedbackSpecListenable;
  final CalendarEventDragOrigin dragOrigin;
  final Widget Function(BuildContext context, CalendarEvent event) itemBuilder;
  final Widget? header;
  final Widget? footer;
  final EdgeInsets? padding;
  final double itemSpacing;

  @override
  State<_DraggableEventList> createState() => _DraggableEventListState();
}

class _DraggableEventListState extends State<_DraggableEventList> {
  static const _reorderAnimationDuration = Duration(milliseconds: 180);

  final Map<String, GlobalKey> _itemMeasureKeys = {};
  String? _draggedEventKey;
  CalendarEvent? _draggedEvent;
  int? _hoverInsertionIndex;
  double _draggedExtent = 0;
  bool _eventDropAccepted = false;
  bool _settlingAcceptedDrop = false;

  @override
  void didUpdateWidget(covariant _DraggableEventList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final currentKeys = widget.events.map(calendarEventOrderKey).toSet();
    _itemMeasureKeys.removeWhere((key, value) => !currentKeys.contains(key));
  }

  @override
  Widget build(BuildContext context) {
    final draggedKey = _draggedEventKey;
    final sourceIndex = draggedKey == null
        ? -1
        : widget.events.indexWhere(
            (event) => calendarEventOrderKey(event) == draggedKey,
          );
    final remainingCount = widget.events.length - (sourceIndex >= 0 ? 1 : 0);
    final activeInsertionIndex = draggedKey == null
        ? null
        : (_hoverInsertionIndex ?? sourceIndex.clamp(0, remainingCount))
              .clamp(0, remainingCount)
              .toInt();
    final children = <Widget>[];
    var remainingIndex = 0;

    for (var index = 0; index < widget.events.length; index += 1) {
      final event = widget.events[index];
      final eventKey = calendarEventOrderKey(event);
      final isDraggedEvent = eventKey == draggedKey;
      if (!isDraggedEvent) {
        children.add(
          _EventInsertionGap(
            key: ValueKey('event-reorder-gap-$remainingIndex'),
            date: widget.date,
            insertionIndex: remainingIndex,
            extent: _draggedExtent,
            active: activeInsertionIndex == remainingIndex,
            duration: _reorderAnimationDuration,
            animate: !_settlingAcceptedDrop,
            onEventDropped: widget.onEventDropped,
            onEventDropAccepted: _setEventDropAccepted,
            child:
                _eventDropAccepted &&
                    activeInsertionIndex == remainingIndex &&
                    _draggedEvent != null
                ? IgnorePointer(
                    child: KeyedSubtree(
                      key: ValueKey(
                        'event-accepted-preview-${calendarEventOrderKey(_draggedEvent!)}',
                      ),
                      child: widget.itemBuilder(context, _draggedEvent!),
                    ),
                  )
                : null,
          ),
        );
      }
      children.add(_buildEventEntry(event, index, isDraggedEvent));
      if (!isDraggedEvent) {
        remainingIndex += 1;
      }
    }
    children.add(
      _EventInsertionGap(
        key: ValueKey('event-reorder-gap-$remainingIndex'),
        date: widget.date,
        insertionIndex: remainingIndex,
        extent: _draggedExtent,
        active: activeInsertionIndex == remainingIndex,
        duration: _reorderAnimationDuration,
        animate: !_settlingAcceptedDrop,
        onEventDropped: widget.onEventDropped,
        onEventDropAccepted: _setEventDropAccepted,
        child:
            _eventDropAccepted &&
                activeInsertionIndex == remainingIndex &&
                _draggedEvent != null
            ? IgnorePointer(
                child: KeyedSubtree(
                  key: ValueKey(
                    'event-accepted-preview-${calendarEventOrderKey(_draggedEvent!)}',
                  ),
                  child: widget.itemBuilder(context, _draggedEvent!),
                ),
              )
            : null,
      ),
    );

    return ListView(
      controller: widget.scrollController,
      physics: widget.scrollPhysics ?? const AlwaysScrollableScrollPhysics(),
      padding:
          widget.padding ??
          (widget.header == null ? EdgeInsets.zero : const EdgeInsets.all(16)),
      children: [?widget.header, ...children, ?widget.footer],
    );
  }

  Widget _buildEventEntry(
    CalendarEvent event,
    int itemIndex,
    bool isDraggedEvent,
  ) {
    final eventKey = calendarEventOrderKey(event);
    final measureKey = _itemMeasureKeys.putIfAbsent(eventKey, GlobalKey.new);
    final entry = Padding(
      padding: EdgeInsets.only(bottom: widget.itemSpacing),
      child: _EventOrderDropTarget(
        key: ValueKey('event-order-drop-${event.occurrenceId ?? event.id}'),
        date: widget.date,
        events: widget.events,
        itemIndex: itemIndex,
        onInsertionIndexChanged: _setHoverInsertionIndex,
        onEventDropped: widget.onEventDropped,
        onEventDropAccepted: _setEventDropAccepted,
        child: SizedBox(
          key: measureKey,
          child: CalendarEventDraggable(
            key: ValueKey('event-drag-${event.occurrenceId ?? event.id}'),
            event: event,
            grabbedDateAt: (_) => widget.date,
            enabled: widget.onEventDropped != null,
            onDragStateChanged: (dragging) =>
                _setEventDragging(event, dragging),
            onDragInteractionStateChanged:
                widget.onEventDragInteractionStateChanged,
            onDragGlobalPositionChanged:
                widget.onEventDragGlobalPositionChanged,
            compactFeedbackListenable: widget.compactDragFeedbackListenable,
            feedbackSpecListenable: widget.dragFeedbackSpecListenable,
            origin: widget.dragOrigin,
            child: widget.itemBuilder(context, event),
          ),
        ),
      ),
    );
    // Completing an event moves it to the end of the list (#1270); slide it
    // there. Only a change of the completed set animates, not drag-and-drop.
    return ReorderSlide(
      key: ValueKey('event-reorder-slide-$eventKey'),
      index: itemIndex,
      trigger: _completedSignature,
      child: _settlingAcceptedDrop
          ? entry
          : TweenAnimationBuilder<double>(
              key: ValueKey('event-reorder-entry-$eventKey'),
              duration: _reorderAnimationDuration,
              curve: Curves.easeOutCubic,
              tween: Tween<double>(end: isDraggedEvent ? 0 : 1),
              child: entry,
              builder: (context, factor, child) => ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: factor,
                  child: child,
                ),
              ),
            ),
    );
  }

  int get _completedSignature => Object.hashAll(
    widget.events.where((event) => event.completed).map(calendarEventOrderKey),
  );

  void _setEventDragging(CalendarEvent event, bool dragging) {
    final eventKey = calendarEventOrderKey(event);
    if (dragging) {
      final sourceIndex = widget.events.indexWhere(
        (candidate) => calendarEventOrderKey(candidate) == eventKey,
      );
      final renderObject = _itemMeasureKeys[eventKey]?.currentContext
          ?.findRenderObject();
      final measuredHeight = renderObject is RenderBox
          ? renderObject.size.height
          : 0.0;
      if (mounted) {
        setState(() {
          _draggedEventKey = eventKey;
          _draggedEvent = event;
          _draggedExtent = measuredHeight + widget.itemSpacing;
          _hoverInsertionIndex = sourceIndex.clamp(0, widget.events.length - 1);
          _eventDropAccepted = false;
        });
      }
      widget.onEventDragStateChanged?.call(true);
      return;
    }
    if (_draggedEventKey != eventKey) {
      return;
    }
    if (mounted) {
      final settleAcceptedDrop = _eventDropAccepted;
      setState(() {
        _draggedEventKey = null;
        _draggedEvent = null;
        _hoverInsertionIndex = null;
        _draggedExtent = 0;
        _eventDropAccepted = false;
        _settlingAcceptedDrop = settleAcceptedDrop;
      });
      if (settleAcceptedDrop) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _settlingAcceptedDrop) {
            setState(() => _settlingAcceptedDrop = false);
          }
        });
      }
    }
    widget.onEventDragStateChanged?.call(false);
  }

  void _setHoverInsertionIndex(int index) {
    if (_draggedEventKey == null || _hoverInsertionIndex == index) {
      return;
    }
    setState(() => _hoverInsertionIndex = index);
  }

  void _setEventDropAccepted(CalendarEvent event) {
    if (_draggedEventKey != calendarEventOrderKey(event) ||
        _eventDropAccepted) {
      return;
    }
    setState(() => _eventDropAccepted = true);
  }
}

class _EventOrderDropTarget extends StatefulWidget {
  const _EventOrderDropTarget({
    super.key,
    required this.date,
    required this.events,
    required this.itemIndex,
    required this.onInsertionIndexChanged,
    required this.onEventDropped,
    required this.onEventDropAccepted,
    required this.child,
  });

  final DateTime date;
  final List<CalendarEvent> events;
  final int itemIndex;
  final ValueChanged<int> onInsertionIndexChanged;
  final CalendarEventDropCallback? onEventDropped;
  final ValueChanged<CalendarEvent> onEventDropAccepted;
  final Widget child;

  @override
  State<_EventOrderDropTarget> createState() => _EventOrderDropTargetState();
}

class _EventOrderDropTargetState extends State<_EventOrderDropTarget> {
  var _insertAfter = false;

  @override
  Widget build(BuildContext context) {
    final onEventDropped = widget.onEventDropped;
    if (onEventDropped == null) {
      return widget.child;
    }
    return DragTarget<CalendarEventDragPayload>(
      onWillAcceptWithDetails: (details) {
        if (!calendarEventCanDropOnDate(details.data.event, widget.date)) {
          return false;
        }
        _updateHover(details.data.event, details.offset);
        return true;
      },
      onMove: (details) => _updateHover(details.data.event, details.offset),
      onAcceptWithDetails: (details) {
        final targetIndex = _resolvedTargetIndex(details.data.event);
        widget.onInsertionIndexChanged(targetIndex);
        widget.onEventDropAccepted(details.data.event);
        unawaited(
          performCalendarEventDrop(
            details.data.event,
            () => onEventDropped(details.data, widget.date, targetIndex),
          ),
        );
      },
      builder: (context, candidateData, rejectedData) => widget.child,
    );
  }

  void _updateHover(CalendarEvent draggedEvent, Offset globalOffset) {
    final renderObject = context.findRenderObject();
    final nextInsertAfter = renderObject is RenderBox
        ? renderObject.globalToLocal(globalOffset).dy >=
              renderObject.size.height / 2
        : false;
    if (_insertAfter != nextInsertAfter) {
      _insertAfter = nextInsertAfter;
    }
    widget.onInsertionIndexChanged(_resolvedTargetIndex(draggedEvent));
  }

  int _resolvedTargetIndex(CalendarEvent draggedEvent) {
    final draggedKey = calendarEventOrderKey(draggedEvent);
    final targetEvent = widget.events[widget.itemIndex];
    if (calendarEventOrderKey(targetEvent) == draggedKey ||
        targetEvent.id == draggedEvent.id) {
      return widget.itemIndex;
    }
    var targetIndex = widget.itemIndex + (_insertAfter ? 1 : 0);
    final sourceIndex = widget.events.indexWhere(
      (event) =>
          calendarEventOrderKey(event) == draggedKey ||
          event.id == draggedEvent.id,
    );
    if (sourceIndex >= 0 && sourceIndex < targetIndex) {
      targetIndex -= 1;
    }
    final others = [
      for (var index = 0; index < widget.events.length; index++)
        if (index != sourceIndex) widget.events[index],
    ];
    return calendarEventInsertionIndex(others, draggedEvent, targetIndex);
  }
}

class _EventInsertionGap extends StatelessWidget {
  const _EventInsertionGap({
    super.key,
    required this.date,
    required this.insertionIndex,
    required this.extent,
    required this.active,
    required this.duration,
    required this.animate,
    required this.onEventDropped,
    required this.onEventDropAccepted,
    this.child,
  });

  final DateTime date;
  final int insertionIndex;
  final double extent;
  final bool active;
  final Duration duration;
  final bool animate;
  final CalendarEventDropCallback? onEventDropped;
  final ValueChanged<CalendarEvent> onEventDropAccepted;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final onDropped = onEventDropped;
    final visible = active && extent > 0 && onDropped != null;
    final content = visible
        ? SizedBox(
            height: extent,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DragTarget<CalendarEventDragPayload>(
                onWillAcceptWithDetails: (details) =>
                    calendarEventCanDropOnDate(details.data.event, date),
                onAcceptWithDetails: (details) {
                  onEventDropAccepted(details.data.event);
                  unawaited(
                    performCalendarEventDrop(
                      details.data.event,
                      () => onDropped(details.data, date, insertionIndex),
                    ),
                  );
                },
                builder: (context, candidateData, rejectedData) {
                  return child ?? const SizedBox.expand();
                },
              ),
            ),
          )
        : const SizedBox.shrink();
    if (!animate) {
      return content;
    }
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: content,
    );
  }
}

Widget calendarSidebarDragCard(CalendarEvent event) =>
    _EventTile(event: event, onOpen: () {}, onEdit: null, onDelete: null);

class _EventTile extends StatelessWidget {
  const _EventTile({
    required this.event,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final CalendarEvent event;
  final VoidCallback onOpen;
  final VoidCallback? onEdit;
  final Future<void> Function()? onDelete;

  @override
  Widget build(BuildContext context) {
    final timeLabel = _formatTimeLabel(context, event);
    final categoryColor = Color(event.colorValue);
    final color = calendarEventAccentColor(
      context,
      categoryColor,
      completed: event.completed,
    );
    final backgroundColor = calendarEventBackgroundColor(
      context,
      categoryColor,
      completed: event.completed,
      categoryAlpha: event.holiday ? 0.07 : 0.08,
    );
    final title = context.l10n.eventTitle(event.title, holiday: event.holiday);
    return Material(
      color: backgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: color.withValues(alpha: 0.28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: EventCompletionAction(
              event: event,
              builder: (onDoubleTap) => InkWell(
                key: ValueKey('event-open-${event.id}'),
                onTap: onOpen,
                onDoubleTap: onDoubleTap,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 4,
                        height: 52,
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          title,
                                          textAlign: TextAlign.start,
                                          style: calendarEventCompletionStyle(
                                            context,
                                            const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 14,
                                            ),
                                            completed: event.completed,
                                            eventColor: categoryColor,
                                            backgroundColor: backgroundColor,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (event.readOnly)
                                  const Icon(Icons.lock_outline, size: 16),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              timeLabel,
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            if (event.lms != null)
                              LmsEventStatus(
                                metadata: event.lms!,
                                compact: true,
                              ),
                            if (event.showDday)
                              Text(
                                calendarDdayLabel(
                                  event.startAt,
                                  CalendarClock.todayOf(context),
                                ),
                                style: calendarEventCompletionStyle(
                                  context,
                                  Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                  completed: false,
                                  eventColor: categoryColor,
                                  backgroundColor: backgroundColor,
                                ),
                              ),
                            if (event.location != null &&
                                event.location!.isNotEmpty)
                              Text(
                                event.location!,
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            if (event.location != null &&
                                event.location!.isNotEmpty)
                              TextButton.icon(
                                onPressed: () =>
                                    _openMap(context, event.location!),
                                icon: const Icon(Icons.map_outlined, size: 16),
                                label: Text(context.tr('지도 바로가기')),
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 28),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                            if (event.weather != null &&
                                event.weather!.isNotEmpty)
                              Text(
                                '${context.tr('날씨')}: ${event.weather!}',
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            if (event.url != null && event.url!.isNotEmpty)
                              TextButton.icon(
                                onPressed: () =>
                                    _openEventLink(context, event.url!),
                                icon: Icon(
                                  event.lms != null
                                      ? Icons.open_in_new
                                      : Icons.link,
                                  size: 16,
                                ),
                                label: event.lms != null
                                    ? Text(
                                        context.tr('LMS에서 열기'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      )
                                    : Consumer(
                                        builder: (context, ref, _) =>
                                            _isAcademicEvent(ref, event)
                                            ? _AcademicLinkLabel(
                                                url: event.url!,
                                              )
                                            : Text(
                                                event.url!,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                      ),
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 28),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (!event.readOnly)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 12, 8, 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 48,
                    child: IconButton(
                      key: ValueKey('event-edit-${event.id}'),
                      tooltip: context.tr('수정'),
                      onPressed: onEdit,
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  ),
                  if (event.lms == null)
                    SizedBox.square(
                      dimension: 48,
                      child: IconButton(
                        key: ValueKey('event-delete-${event.id}'),
                        tooltip: context.tr('삭제'),
                        onPressed: onDelete == null
                            ? null
                            : () => unawaited(onDelete!()),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _formatTimeLabel(BuildContext context, CalendarEvent event) =>
      _eventPeriodLabel(
        context,
        event,
        DateFormat.yMMMd(context.l10n.locale.toLanguageTag()),
        showsSingleDate: false,
      );
}

class _EventDetailSheet extends ConsumerStatefulWidget {
  const _EventDetailSheet({
    required this.event,
    required this.onEdit,
    required this.onDelete,
  });

  final CalendarEvent event;

  /// Called with the event the sheet shows now, not always [event].
  final ValueChanged<CalendarEvent>? onEdit;
  final ValueChanged<CalendarEvent>? onDelete;

  @override
  ConsumerState<_EventDetailSheet> createState() => _EventDetailSheetState();
}

class _EventDetailSheetState extends ConsumerState<_EventDetailSheet> {
  /// Completing one occurrence of a series stores it as its own event; every
  /// later action in this sheet belongs to that event (#1439).
  late CalendarEvent _event;
  late bool _completed;
  var _updatingCompletion = false;

  @override
  void initState() {
    super.initState();
    _event = widget.event;
    _completed = widget.event.completed;
  }

  @override
  void didUpdateWidget(covariant _EventDetailSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.id != widget.event.id ||
        (!_updatingCompletion &&
            oldWidget.event.completed != widget.event.completed)) {
      _event = widget.event;
      _completed = widget.event.completed;
    } else if (_event.id == widget.event.id) {
      _event = widget.event;
    }
  }

  @override
  Widget build(BuildContext context) {
    final event = _event.copyWith(completed: _completed);
    final category = ref
        .watch(appSettingsProvider)
        .currentCategory(event.category);
    if (event.lms != null &&
        !ref.watch(lmsControllerProvider).isEventVisible(event)) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.tr('학교 연결을 확인하고 있어요.')),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.tr('닫기')),
              ),
            ],
          ),
        ),
      );
    }
    final onEdit = widget.onEdit;
    final onDelete = widget.onDelete;
    final color = Color(event.colorValue);
    final tokens = DailyDesignTokens.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final canChangeCompletion =
        !event.readOnly && !event.systemEvent && !event.holiday;
    Widget content(ScrollController? controller) => SingleChildScrollView(
      key: const ValueKey('event-detail-content-scroll'),
      controller: controller,
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tokens != null)
            _DesignedDetailHead(
              event: event,
              category: category,
              busy: _updatingCompletion,
              onEdit: onEdit,
              onDelete: onDelete,
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 5,
                  height: 44,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.l10n.eventTitle(
                          event.title,
                          holiday: event.holiday,
                        ),
                        style: calendarEventCompletionStyle(
                          context,
                          Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                          completed: event.completed,
                          eventColor: color,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        context.l10n.categoryName(
                          id: category.id,
                          label: category.label,
                        ),
                        style: calendarEventCompletionStyle(
                          context,
                          Theme.of(context).textTheme.labelMedium,
                          completed: false,
                          eventColor: color,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          if (event.lms != null) LmsEventStatus(metadata: event.lms!),
          const SizedBox(height: 18),
          ...[
            if (tokens == null) ...[
              CheckboxListTile(
                key: ValueKey(
                  'event-detail-todo-${widget.event.occurrenceId ?? widget.event.id}',
                ),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  context.tr(event.lms == null ? '완료' : 'Daily 완료 표시'),
                ),
                value: _completed,
                onChanged: !canChangeCompletion || _updatingCompletion
                    ? null
                    : (value) {
                        if (value != null) {
                          unawaited(_setCompleted(value));
                        }
                      },
              ),
              const Divider(height: 8),
            ],
            _DetailRow(
              icon: Icons.schedule_outlined,
              label: context.tr('시간'),
              value: _formatTimeLabel(context, event),
            ),
            if (tokens != null && event.reminderMinutesBeforeList.isNotEmpty)
              _DetailRow(
                icon: Icons.notifications_outlined,
                label: context.tr('알림'),
                value: [
                  for (final minutes in event.reminderMinutesBeforeList)
                    eventReminderLabel(context, minutes),
                ].join(', '),
              ),
            if (tokens != null && event.recurrence.isRepeating)
              _DetailRow(
                icon: Icons.repeat_rounded,
                label: context.tr('반복'),
                value: [
                  eventFrequencyLabel(
                    context,
                    event.recurrence.frequency,
                    event.recurrence.interval,
                  ),
                  if (event.recurrence.until case final until?)
                    context.tr(
                      '{date}까지',
                      args: {'date': DateFormat.yMMMd(locale).format(until)},
                    ),
                ].join(' · '),
              ),
            if (event.alarmEnabled)
              _DetailRow(
                icon: Icons.alarm_outlined,
                label: context.tr('일정 알람'),
                value: _formatAlarmLabel(context, event),
              ),
            if (event.location != null && event.location!.isNotEmpty)
              _DetailActionRow(
                icon: Icons.location_on_outlined,
                label: context.tr('장소'),
                value: event.location!,
                actionIcon: Icons.map_outlined,
                actionLabel: context.tr('지도 바로가기'),
                onPressed: () => _openMap(context, event.location!),
              ),
            if (event.weather != null && event.weather!.isNotEmpty)
              _DetailRow(
                icon: Icons.cloud_outlined,
                label: context.tr('날씨'),
                value: event.weather!,
              ),
            if (event.lms != null && event.url != null && event.url!.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('event-detail-open-lms'),
                  onPressed: () => _openEventLink(context, event.url!),
                  icon: const Icon(Icons.open_in_new),
                  label: Text(context.tr('LMS에서 열기')),
                ),
              )
            else if (event.url != null &&
                event.url!.isNotEmpty &&
                _isAcademicEvent(ref, event))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.link,
                      size: 20,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      onPressed: () => _openEventLink(context, event.url!),
                      child: _AcademicLinkLabel(url: event.url!),
                    ),
                  ],
                ),
              )
            else if (event.url != null && event.url!.isNotEmpty)
              _DetailActionRow(
                icon: Icons.link,
                label: 'URI',
                value: event.url!,
                actionIcon: Icons.open_in_new,
                actionLabel: context.tr('열기'),
                onPressed: () => _openEventLink(context, event.url!),
              ),
            if (event.memo != null && event.memo!.trim().isNotEmpty)
              _DetailRow(
                icon: Icons.notes_outlined,
                label: context.tr('메모'),
                value: event.memo!,
              ),
            if (event.showDday)
              _DetailRow(
                icon: Icons.flag_outlined,
                label: 'D-day',
                value: calendarDdayLabel(
                  event.startAt,
                  CalendarClock.todayOf(context),
                ),
              ),
            if (tokens == null &&
                (event.location?.trim().isEmpty ?? true) &&
                (event.weather?.trim().isEmpty ?? true) &&
                (event.url?.trim().isEmpty ?? true) &&
                (event.memo?.trim().isEmpty ?? true) &&
                !event.alarmEnabled &&
                !event.showDday)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  context.tr('더 볼 내용이 없어요.'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
          ],
          if (tokens != null && canChangeCompletion)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: FilledButton.icon(
                key: ValueKey(
                  'event-detail-todo-${widget.event.occurrenceId ?? widget.event.id}',
                ),
                onPressed: _updatingCompletion
                    ? null
                    : () => unawaited(_setCompleted(!_completed)),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: const StadiumBorder(),
                  backgroundColor: _completed ? tokens.soft : tokens.accent,
                  foregroundColor: _completed ? tokens.ink : tokens.onAccent,
                ),
                icon: Icon(_completed ? Icons.undo : Icons.check),
                label: Text(
                  context.tr(
                    _completed
                        ? '미완료로 되돌리기'
                        : event.lms == null
                        ? '완료'
                        : 'Daily 완료 표시',
                  ),
                ),
              ),
            ),
          if (tokens == null && (onEdit != null || onDelete != null)) ...[
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (onDelete != null)
                  TextButton.icon(
                    // A running completion decides which event this is.
                    onPressed: _updatingCompletion
                        ? null
                        : () => onDelete(event),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(context.tr('삭제')),
                    style: TextButton.styleFrom(foregroundColor: Colors.red),
                  ),
                if (onEdit != null) ...[
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _updatingCompletion ? null : () => onEdit(event),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(context.tr('수정')),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
    final mobile = switch (Theme.of(context).platform) {
      TargetPlatform.iOS || TargetPlatform.android => true,
      _ => false,
    };
    return SafeArea(
      top: false,
      child: mobile
          ? DraggableScrollableSheet(
              key: const ValueKey('event-detail-draggable-sheet'),
              expand: false,
              initialChildSize: 0.82,
              maxChildSize: 0.82,
              minChildSize: 0.25,
              snap: true,
              // This controller hands a downward drag at scroll offset zero
              // back to the parent sheet instead of bouncing empty content.
              builder: (context, controller) => content(controller),
            )
          : FractionallySizedBox(heightFactor: 0.82, child: content(null)),
    );
  }

  Future<void> _setCompleted(bool completed) async {
    if (_updatingCompletion ||
        completed == _completed ||
        blockedByRequiredUpdate(context, ref)) {
      return;
    }
    final previous = _completed;
    setState(() {
      _completed = completed;
      _updatingCompletion = true;
    });
    try {
      _event = await ref
          .read(eventCommandServiceProvider)
          .setCompleted(_event, completed);
    } on Object {
      if (mounted) {
        setState(() => _completed = previous);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.tr('처리하지 못했어요. 잠시 후 다시 시도해 주세요.'))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _updatingCompletion = false);
      }
    }
  }

  String _formatTimeLabel(BuildContext context, CalendarEvent event) =>
      _eventPeriodLabel(
        context,
        event,
        DateFormat.yMMMMd(Localizations.localeOf(context).toLanguageTag()),
        // The redesigned sheet names the day under the title.
        showsSingleDate: DailyDesignTokens.of(context) == null,
      );

  String _formatAlarmLabel(BuildContext context, CalendarEvent event) {
    final fireTimes = event.alarmFireTimes;
    if (!event.allDay &&
        fireTimes.length == 1 &&
        fireTimes.single == event.startAt) {
      return context.tr('시작 시각 · 중지 또는 10분 후 다시 알림');
    }
    String label(DateTime fireAt) {
      final time = eventTimeLabel(context, fireAt);
      return DateUtils.isSameDay(fireAt, event.startAt)
          ? time
          : '${designDateLabel(context, fireAt)} $time';
    }

    return context.tr(
      '{time} · 중지 또는 10분 후 다시 알림',
      args: {'time': fireTimes.map(label).join(', ')},
    );
  }
}

/// When [event] takes place. Without [showsSingleDate] an event within one day
/// leaves its date out.
String _eventPeriodLabel(
  BuildContext context,
  CalendarEvent event,
  DateFormat dateFormatter, {
  required bool showsSingleDate,
}) {
  final startDate = dateFormatter.format(event.startAt);
  final startTime = eventTimeLabel(context, event.startAt);
  if (event.lms?.dueAt != null) {
    return '${context.tr('마감')} $startDate $startTime';
  }
  if (event.allDay) {
    // Calendar-day step, not 24 hours, so DST days keep their date.
    final inclusiveEnd = DateTime(
      event.endAt.year,
      event.endAt.month,
      event.endAt.day - 1,
    );
    if (DateUtils.isSameDay(event.startAt, inclusiveEnd)) {
      return showsSingleDate
          ? '$startDate ${context.tr('종일')}'
          : context.tr('종일');
    }
    return '$startDate - '
        '${dateFormatter.format(inclusiveEnd)} ${context.tr('종일')}';
  }
  final endTime = eventTimeLabel(context, event.endAt);
  if (!showsSingleDate && DateUtils.isSameDay(event.startAt, event.endAt)) {
    return '$startTime - $endTime';
  }
  return '$startDate $startTime - '
      '${dateFormatter.format(event.endAt)} $endTime';
}

/// Schemes an event link may hand to the system. Other links are refused, so an
/// imported event cannot open a local file or run a script.
const _eventLinkSchemes = {'http', 'https', 'mailto', 'tel', 'zoommtg'};

/// The address to open for an event link, or null when its scheme is not
/// supported. Text without a scheme, including `host:port`, is a web address.
Uri? _eventLinkUri(String value) {
  final raw = value.trim();
  final scheme = RegExp(
    '^([a-z][a-z0-9+.-]*):',
    caseSensitive: false,
  ).firstMatch(raw);
  // Checked before a port: `tel:12345` is a phone number, not a host.
  if (_eventLinkSchemes.contains(scheme?.group(1)!.toLowerCase())) {
    return Uri.tryParse(raw);
  }
  return scheme == null ||
          RegExp(r'^\d+(?:[/?#]|$)').hasMatch(raw.substring(scheme.end))
      ? Uri.tryParse('https://$raw')
      : null;
}

Future<void> _openEventLink(BuildContext context, String value) async {
  final uri = _eventLinkUri(value);
  if (uri == null) {
    return _showOpenFailure(
      context,
      '이 링크는 열 수 없어요. 웹, 메일, 전화, Zoom 주소만 열 수 있어요.',
    );
  }
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } on Object {
    // Fall through to the same notice as a refused launch.
  }
  if (!context.mounted) return;
  await _showOpenFailure(context, '링크를 열지 못했어요.');
}

Future<void> _openMap(BuildContext context, String location) async {
  final opened = await MapLauncher().openLocation(
    location,
    labels: {
      'title': context.tr('지도에서 열기'),
      'description': context.tr('선택한 지도 서비스의 웹사이트가 기본 브라우저에서 열려요.'),
      'cancel': context.tr('취소'),
      'kakao': context.tr('카카오맵'),
      'naver': context.tr('네이버지도'),
      'apple': context.tr('Apple 지도'),
    },
  );
  if (opened || !context.mounted) return;
  await _showOpenFailure(context, '지도를 열지 못했어요.');
}

// A dialog, not a SnackBar: the detail sheet is a modal bottom sheet without
// its own Scaffold, so a SnackBar would appear underneath it.
Future<void> _showOpenFailure(BuildContext context, String message) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(context.tr(message)),
        actions: dialogActions(context, [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.tr('확인')),
          ),
        ]),
      ),
    );

/// Category, edit and more, then the title and the date in one line.
class _DesignedDetailHead extends StatelessWidget {
  const _DesignedDetailHead({
    required this.event,
    required this.category,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
  });

  final CalendarEvent event;
  final EventCategory category;

  /// A running completion decides which event this is.
  final bool busy;
  final ValueChanged<CalendarEvent>? onEdit;
  final ValueChanged<CalendarEvent>? onDelete;

  @override
  Widget build(BuildContext context) {
    final color = Color(event.colorValue);
    final background = calendarEventBackgroundColor(
      context,
      color,
      completed: false,
      categoryAlpha: 0.16,
    );
    final locale = Localizations.localeOf(context).toLanguageTag();
    final edit = onEdit;
    final delete = onDelete;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: ShapeDecoration(
                      color: background,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      context.l10n.categoryName(
                        id: category.id,
                        label: category.label,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: calendarEventCompletionStyle(
                        context,
                        const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                        completed: false,
                        eventColor: color,
                        backgroundColor: background,
                      ),
                    ),
                  ),
                ),
              ),
              if (edit != null)
                IconButton(
                  tooltip: context.tr('수정'),
                  onPressed: busy ? null : () => edit(event),
                  icon: const Icon(Icons.edit_outlined),
                ),
              if (delete != null)
                IconButton(
                  tooltip: context.tr('삭제'),
                  onPressed: busy ? null : () => delete(event),
                  icon: const Icon(Icons.delete_outline),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          context.l10n.eventTitle(event.title, holiday: event.holiday),
          style: designTitleStyle(context, completed: event.completed).copyWith(
            fontSize: 28,
            height: 1.2,
            letterSpacing: -0.8,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          [
            (event.startAt.year == CalendarClock.todayOf(context).year
                    ? DateFormat.MMMMEEEEd(locale)
                    : DateFormat.yMMMMEEEEd(locale))
                .format(event.startAt),
            if (DateUtils.isSameDay(
              event.startAt,
              CalendarClock.todayOf(context),
            ))
              context.tr('오늘'),
          ].join(' · '),
          style: designMetaStyle(context).copyWith(fontSize: 15),
        ),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 20,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 3),
                SelectableText(value),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Imported academic rows link to a long school page address, so they show a
/// short label instead (#1273); typed URIs keep showing the address. Stored
/// rows lose the academic category ID, so the subscription's row IDs decide.
bool _isAcademicEvent(WidgetRef ref, CalendarEvent event) => ref
    .watch(settingsRepositoryProvider)
    .academicStore
    .managedEventIds()
    .contains(event.id);

class _AcademicLinkLabel extends StatelessWidget {
  const _AcademicLinkLabel({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final label = context.tr('자세히 보기');
    final host = Uri.tryParse(url.trim())?.host ?? '';
    return Semantics(
      link: true,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        semanticsLabel: host.isEmpty ? label : '$label, $host',
      ),
    );
  }
}

class _DetailActionRow extends StatelessWidget {
  const _DetailActionRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.actionIcon,
    required this.actionLabel,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final String value;
  final IconData actionIcon;
  final String actionLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 20,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 3),
                SelectableText(value),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: onPressed,
            icon: Icon(actionIcon),
            label: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

CalendarRange _dayRange(DateTime date) {
  final start = DateTime(date.year, date.month, date.day);
  return CalendarRange(start, calendarDayAfter(start, 1));
}

List<CalendarEvent> _eventsForDay(
  List<CalendarEvent> events,
  DateTime date,
  AppSettings settings,
) {
  final start = DateTime(date.year, date.month, date.day);
  final end = calendarDayAfter(start, 1);
  return sortedCalendarEvents(
    events.where((event) => calendarEventListedOnDay(event, start, end)),
    priority: settings.calendarEventSortPriority,
    categoryOrder: settings.categories.map((category) => category.id).toList(),
    manualOrder:
        settings.calendarManualEventOrders[calendarDateKey(date)]?.eventKeys ??
        const <String>[],
  );
}

/// "오늘 24일 (목) · 음력 11.16" and the add button in one line.
class _TwoPaneDayTitle extends StatelessWidget {
  const _TwoPaneDayTitle({
    required this.date,
    required this.summary,
    required this.onAdd,
  });

  final DateTime date;
  final String summary;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final today = DateUtils.isSameDay(date, CalendarClock.todayOf(context));
    final day =
        '${designDateLabel(context, date)} ${DateFormat.EEEE(locale).format(date)}';
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                text: today ? context.tr('오늘') : day,
                children: [
                  TextSpan(
                    text: [
                      '  ',
                      if (today) day,
                      if (today && summary.isNotEmpty) ' · ',
                      summary,
                    ].join(),
                    style: designMetaStyle(context).copyWith(
                      fontSize: 15,
                      letterSpacing: -0.3,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
              key: const ValueKey('event-details-date-label'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 22,
                height: 1.2,
                letterSpacing: -0.7,
                fontWeight: FontWeight.w700,
                color: tokens.ink,
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            key: const ValueKey('day-add-event'),
            tooltip: context.tr('일정 추가'),
            onPressed: onAdd,
            style: IconButton.styleFrom(
              backgroundColor: tokens.accent,
              foregroundColor: tokens.onAccent,
              fixedSize: const Size.square(44),
              shape: const CircleBorder(),
            ),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }
}

/// Lasting events of a two-pane day: one line that opens into their progress.
class _LastingCard extends StatefulWidget {
  const _LastingCard({
    required this.tokens,
    required this.events,
    required this.children,
  });

  final DailyDesignTokens tokens;
  final List<CalendarEvent> events;
  final List<Widget> children;

  @override
  State<_LastingCard> createState() => _LastingCardState();
}

class _LastingCardState extends State<_LastingCard> {
  var _open = false;

  @override
  Widget build(BuildContext context) {
    // Large text leaves no room for the names.
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: widget.tokens.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: _open,
              child: InkWell(
                key: const ValueKey('day-lasting-events'),
                onTap: () => setState(() => _open = !_open),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Container(
                          width: 3,
                          height: 20,
                          decoration: BoxDecoration(
                            color: Color(widget.events.first.colorValue),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 9),
                        Flexible(
                          flex: large || _open ? 1 : 0,
                          fit: large || _open ? FlexFit.tight : FlexFit.loose,
                          child: Text(
                            '${context.tr('이어지는 일정')} ${widget.events.length}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                        if (!large && !_open) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              widget.events
                                  .map(
                                    (event) => context.l10n.eventTitle(
                                      event.title,
                                      holiday: event.holiday,
                                    ),
                                  )
                                  .join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: designMetaStyle(context),
                            ),
                          ),
                        ],
                        Icon(
                          _open
                              ? Icons.keyboard_arrow_up
                              : Icons.keyboard_arrow_down,
                          color: widget.tokens.sub,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_open)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: widget.children,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
