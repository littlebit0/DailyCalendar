import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/time/calendar_clock.dart';
import '../../calendar/application/calendar_day_events.dart';
import '../../calendar/presentation/calendar_quick_view.dart';
import '../../calendar/widgets/calendar_month_grid.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/design_event_row.dart';
import '../application/received_service.dart';
import '../data/friends_api.dart';
import 'sharing_pages.dart';

/// What one friend shares with the user: a month, and the events of a day.
class FriendSchedulePage extends ConsumerStatefulWidget {
  const FriendSchedulePage({required this.friend, super.key});

  final Person friend;

  @override
  ConsumerState<FriendSchedulePage> createState() => _FriendSchedulePageState();
}

class _FriendSchedulePageState extends ConsumerState<FriendSchedulePage> {
  DateTime? _selected;

  void _turn(DateTime from, int months) =>
      setState(() => _selected = DateTime(from.year, from.month + months));

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final today = CalendarClock.todayOf(context);
    final selected = _selected ?? today;
    final month = DateTime(selected.year, selected.month);
    final range = calendarMonthRange(month, settings.weekStartsOnMonday);
    final shared = [
      for (final calendar in ref.watch(friendCalendarsProvider))
        if (calendar.uid == widget.friend.uid) ...calendar.events,
    ];
    final events = [
      for (final event in shared)
        ...event.inRange(
          range.start,
          range.end,
          busy: context.tr('바쁨'),
          untitled: context.tr('제목 없음'),
        ),
    ];
    final locale = Localizations.localeOf(context).toLanguageTag();
    final grid = GestureDetector(
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity != 0) _turn(month, velocity < 0 ? 1 : -1);
      },
      child: LayoutBuilder(
        builder: (context, box) => CalendarMonthGrid(
          availableWidth: box.maxWidth,
          month: month,
          selectedDate: selected,
          events: events,
          weekStartsOnMonday: settings.weekStartsOnMonday,
          showLunarDates: settings.showLunarDates,
          centerEventTitles:
              settings.calendarEventTitleAlignment ==
              CalendarEventTitleAlignment.center,
          use24HourTime: settings.use24HourTime,
          enableRangeGestures: false,
          onDateSelected: (date) => setState(() => _selected = date),
        ),
      ),
    );
    final day = _day(context, selected, events, none: shared.isEmpty);
    return Scaffold(
      backgroundColor: DailyUi.pageBackground(context),
      appBar: DailyNavigationBar(
        title: context.tr(
          '{name}님의 일정',
          args: {'name': widget.friend.nickname},
        ),
        actions: [
          IconButton(
            tooltip: context.tr('공유 설정'),
            onPressed: () => unawaited(
              Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => FriendSharingPage(friend: widget.friend),
                ),
              ),
            ),
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: context.tr('이전'),
                    onPressed: () => _turn(month, -1),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Text(
                      DateFormat.yMMMM(locale).format(month),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _selected = null),
                    child: Text(context.tr('오늘')),
                  ),
                  IconButton(
                    tooltip: context.tr('다음'),
                    onPressed: () => _turn(month, 1),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => box.maxWidth >= 720
                    ? Row(
                        children: [
                          Expanded(child: grid),
                          SizedBox(width: 320, child: day),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(flex: 3, child: grid),
                          Expanded(flex: 2, child: day),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _day(
    BuildContext context,
    DateTime date,
    List<CalendarEvent> events, {
    required bool none,
  }) {
    final listed = sortedCalendarEvents(
      calendarEventsForDay(events, date),
      priority: CalendarEventSortPriority.time,
      categoryOrder: const [],
    );
    final secondary = TextStyle(color: DailyUi.secondaryText(context));
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      children: [
        Text(
          DateFormat.MMMMEEEEd(
            Localizations.localeOf(context).toLanguageTag(),
          ).format(date),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (listed.isEmpty)
          Text(
            context.tr(none ? '아직 공유받은 일정이 없어요.' : '일정이 없어요.'),
            style: secondary,
          ),
        for (final event in listed)
          DesignEventRow(
            event: event,
            circleFirst: true,
            onTap: () => unawaited(showQuickEventDetails(context, event)),
          ),
      ],
    );
  }
}
