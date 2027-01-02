import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/time/calendar_clock.dart';
import '../../assistant/presentation/assistant_page.dart';
import '../../friends/application/friends_service.dart';
import '../../friends/application/received_service.dart';
import '../../friends/presentation/friends_page.dart';
import '../../imogi/presentation/imogi_tab_icon.dart';
import '../application/calendar_day_events.dart';
import 'calendar_line_bar.dart';
import 'calendar_week_strip.dart';
import 'moving_selection.dart';
import 'semester_rail.dart';

/// Width of the navigation at the side of a wide window, 0
/// where it has none.
double calendarSideBarWidth(BuildContext context) {
  final size = dailyCalendarUsableSize(context);
  if (size.width < dailyCalendarWideMinWidth) {
    return 0;
  }
  return switch (Theme.of(context).platform) {
    TargetPlatform.macOS ||
    TargetPlatform.windows ||
    TargetPlatform.linux => size.width >= 1180 ? _fullWidth : _iconWidth,
    _ => size.height >= 600 ? _labelWidth : _iconWidth,
  };
}

/// Whether that navigation shows a small month.
bool calendarSideBarHasMonth(BuildContext context) =>
    calendarSideBarWidth(context) == _fullWidth;

const _fullWidth = 236.0;
const _labelWidth = 88.0;
const _iconWidth = 64.0;

/// The buttons of the side bar, and of the header and menu without one.
const _wideOrder = [
  CalendarLineBarItem.month,
  CalendarLineBarItem.week,
  CalendarLineBarItem.day,
  CalendarLineBarItem.quickView,
  CalendarLineBarItem.timetable,
  CalendarLineBarItem.imogi,
  CalendarLineBarItem.friends,
  CalendarLineBarItem.assistant,
];

/// The side the button of [to] is on, seen from the button of [from]: the page
/// comes from there. [wide] tells the layout without a [CalendarLineBar].
AxisDirection calendarPageSide(
  BuildContext context, {
  required CalendarLineBarItem from,
  required CalendarLineBarItem to,
  required bool wide,
}) {
  int place(CalendarLineBarItem item) =>
      wide ? _wideOrder.indexOf(item) : item.index;
  final after = place(to) > place(from);
  // The views are always in a row. The other pages are in a column: with the
  // calendar in the side bar, or in the menu after the views without one.
  final column =
      wide &&
      (calendarSideBarWidth(context) > 0
          ? !from.isView || !to.isView
          : !from.isView && !to.isView);
  return column
      ? (after ? AxisDirection.down : AxisDirection.up)
      : (after ? AxisDirection.right : AxisDirection.left);
}

/// The pages at the side of a wide window: names, a small month
/// and the shown categories on a large desktop, icons elsewhere.
class CalendarSideBar extends ConsumerWidget {
  const CalendarSideBar({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.onAdd,
    required this.addLabel,
    required this.onSettings,
    required this.selectedDate,
    required this.month,
    required this.onMonthDelta,
    required this.onDateSelected,
  });

  /// The page shown; every calendar view is the calendar page.
  final CalendarLineBarItem selected;
  final ValueChanged<CalendarLineBarItem> onSelected;
  final VoidCallback onAdd;
  final String addLabel;
  final VoidCallback onSettings;
  final DateTime selectedDate;
  final DateTime month;
  final ValueChanged<int> onMonthDelta;
  final ValueChanged<DateTime> onDateSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = DailyDesignTokens.of(context);
    final repository = ref.watch(settingsRepositoryProvider);
    final width = calendarSideBarWidth(context);
    final full = width == _fullWidth;
    final labels = width != _iconWidth;
    final item = selected.page;
    Widget page(
      Key Function(CalendarLineBarItem) keyOf,
      CalendarLineBarItem value,
      IconData icon,
      IconData selectedIcon,
      String label, {
      bool unread = false,
    }) {
      final on = value == item;
      return _SideBarItem(
        key: ValueKey('side-bar-${value.name}'),
        markKey: keyOf(value),
        icon: value == CalendarLineBarItem.imogi
            ? ImogiTabIcon(child: Icon(on ? selectedIcon : icon))
            : unread
            ? AssistantUnreadDot(child: Icon(on ? selectedIcon : icon))
            : Icon(on ? selectedIcon : icon),
        label: context.tr(label),
        value: unread ? context.tr('안 읽은 정리 있음') : null,
        selected: on,
        full: full,
        showLabel: labels,
        onTap: () => onSelected(value),
      );
    }

    final add = full
        ? FilledButton.icon(
            key: const ValueKey('calendar-add-event'),
            onPressed: onAdd,
            style: FilledButton.styleFrom(
              backgroundColor: tokens.accent,
              foregroundColor: tokens.onAccent,
              minimumSize: const Size.fromHeight(40),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.add_rounded, size: 20),
            label: Text(context.tr(addLabel), overflow: TextOverflow.ellipsis),
          )
        : Center(
            child: IconButton.filled(
              key: const ValueKey('calendar-add-event'),
              tooltip: context.tr(addLabel),
              onPressed: onAdd,
              style: IconButton.styleFrom(
                backgroundColor: tokens.accent,
                foregroundColor: tokens.onAccent,
                fixedSize: Size.square(labels ? 56 : 44),
                shape: labels
                    ? const CircleBorder()
                    : RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
              ),
              icon: Icon(Icons.add_rounded, size: labels ? 28 : 24),
            ),
          );
    return Container(
      key: const ValueKey('calendar-side-bar'),
      width: width,
      decoration: BoxDecoration(
        color: full ? tokens.group : tokens.background,
        border: BorderDirectional(end: BorderSide(color: tokens.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.symmetric(
                horizontal: full ? 12 : 6,
                vertical: 12,
              ),
              children: [
                add,
                const SizedBox(height: 12),
                MovingSelection<CalendarLineBarItem>(
                  selected: item,
                  look: (_) => (color: tokens.soft, radius: full ? 10 : 16),
                  builder: (context, keyOf) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      page(
                        keyOf,
                        CalendarLineBarItem.month,
                        Icons.calendar_month_outlined,
                        Icons.calendar_month_rounded,
                        '캘린더',
                      ),
                      page(
                        keyOf,
                        CalendarLineBarItem.quickView,
                        Icons.view_agenda_outlined,
                        Icons.view_agenda_rounded,
                        '빠른 보기',
                      ),
                      page(
                        keyOf,
                        CalendarLineBarItem.timetable,
                        Icons.school_outlined,
                        Icons.school_rounded,
                        '시간표',
                      ),
                      page(
                        keyOf,
                        CalendarLineBarItem.imogi,
                        imogiIcon,
                        imogiSelectedIcon,
                        '잊모기',
                      ),
                      if (ref.watch(friendsServiceProvider) != null)
                        page(
                          keyOf,
                          CalendarLineBarItem.friends,
                          friendsIcon,
                          Icons.group_rounded,
                          '친구',
                        ),
                      if (repository.digestAvailable)
                        ListenableBuilder(
                          listenable: repository.briefingInbox,
                          builder: (context, _) => page(
                            keyOf,
                            CalendarLineBarItem.assistant,
                            assistantIcon,
                            Icons.chat_bubble_rounded,
                            'AI',
                            unread: repository.briefingInbox.hasUnread,
                          ),
                        ),
                    ],
                  ),
                ),
                if (full) ...[
                  const SizedBox(height: 12),
                  _SmallMonth(
                    month: month,
                    selectedDate: selectedDate,
                    onMonthDelta: onMonthDelta,
                    onDateSelected: onDateSelected,
                  ),
                  const _ShownCategories(),
                ],
              ],
            ),
          ),
          if (full && tokens.design == DailyDesign.rail)
            const SemesterProgress(
              style: SemesterProgressStyle.box,
              margin: EdgeInsets.fromLTRB(12, 0, 12, 8),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(full ? 12 : 6, 0, full ? 12 : 6, 8),
            child: _SideBarItem(
              icon: const Icon(Icons.settings_outlined),
              label: context.tr('설정'),
              selected: false,
              full: full,
              showLabel: labels,
              onTap: onSettings,
            ),
          ),
        ],
      ),
    );
  }
}

class _SideBarItem extends StatelessWidget {
  const _SideBarItem({
    super.key,
    this.markKey,
    required this.icon,
    required this.label,
    this.value,
    required this.selected,
    required this.full,
    required this.showLabel,
    required this.onTap,
  });

  /// For the box [MovingSelection] marks.
  final Key? markKey;
  final Widget icon;
  final String label;

  /// What a screen reader adds to [label].
  final String? value;
  final bool selected;
  final bool full;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    final text = Text(
      label,
      maxLines: full ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      textAlign: full ? TextAlign.start : TextAlign.center,
      style: TextStyle(
        fontSize: full ? 15 : 12,
        fontWeight: selected
            ? FontWeight.w700
            : full
            ? FontWeight.w400
            : FontWeight.w600,
        color: tokens.ink,
      ),
    );
    final item = Semantics(
      button: true,
      selected: selected,
      label: label,
      value: value,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        key: markKey,
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(full ? 10 : 16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: IconTheme.merge(
            data: IconThemeData(color: tokens.ink, size: full ? 20 : 24),
            child: full
                ? Container(
                    constraints: const BoxConstraints(minHeight: 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      children: [
                        icon,
                        const SizedBox(width: 10),
                        Expanded(child: text),
                      ],
                    ),
                  )
                : Container(
                    constraints: BoxConstraints(minHeight: showLabel ? 60 : 44),
                    padding: const EdgeInsets.all(4),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        icon,
                        if (showLabel) ...[const SizedBox(height: 2), text],
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: full ? 0 : 6),
      child: showLabel ? item : Tooltip(message: label, child: item),
    );
  }
}

class _SmallMonth extends ConsumerWidget {
  const _SmallMonth({
    required this.month,
    required this.selectedDate,
    required this.onMonthDelta,
    required this.onDateSelected,
  });

  final DateTime month;
  final DateTime selectedDate;
  final ValueChanged<int> onMonthDelta;
  final ValueChanged<DateTime> onDateSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = DailyDesignTokens.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final settings = ref.watch(appSettingsProvider);
    final range = calendarMonthRange(month, settings.weekStartsOnMonday);
    final days = calendarDaysIn(range);
    final today = CalendarClock.todayOf(context);
    Widget arrow(IconData icon, String label, int delta) => IconButton(
      tooltip: context.tr(label),
      onPressed: () => onMonthDelta(delta),
      style: IconButton.styleFrom(
        fixedSize: const Size.square(28),
        minimumSize: const Size.square(28),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: 20),
    );
    Widget cell(DateTime day) {
      final selected = DateUtils.isSameDay(day, selectedDate);
      final current = DateUtils.isSameDay(day, today);
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: DateFormat.yMMMMd(locale).format(day),
          excludeSemantics: true,
          onTap: () => onDateSelected(day),
          child: InkWell(
            key: ValueKey('side-bar-day-${day.year}-${day.month}-${day.day}'),
            borderRadius: BorderRadius.circular(13),
            onTap: () => onDateSelected(day),
            child: Container(
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: current ? tokens.mark : null,
                border: selected && !current
                    ? Border.all(color: tokens.accent)
                    : null,
                borderRadius: BorderRadius.circular(
                  math.min(13, tokens.markRadius),
                ),
              ),
              child: Text(
                '${day.day}',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: current || selected
                      ? FontWeight.w700
                      : FontWeight.w400,
                  color: current
                      ? tokens.onMark
                      : day.month != month.month
                      ? tokens.dim
                      : designDayColor(context, ref, settings, day),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                DateFormat.yMMMM(locale).format(month),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            arrow(Icons.chevron_left_rounded, '이전 달', -1),
            arrow(Icons.chevron_right_rounded, '다음 달', 1),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final day in days.take(7))
              Expanded(
                child: Text(
                  DateFormat.E(locale).format(day),
                  textAlign: TextAlign.center,
                  textScaler: TextScaler.noScaling,
                  maxLines: 1,
                  style: TextStyle(fontSize: 11, color: tokens.sub),
                ),
              ),
          ],
        ),
        for (var week = 0; week + 7 <= days.length; week += 7)
          Row(children: [for (final day in days.skip(week).take(7)) cell(day)]),
      ],
    );
  }
}

/// The categories of the calendar with a box that shows or hides each.
class _ShownCategories extends ConsumerWidget {
  const _ShownCategories();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = DailyDesignTokens.of(context);
    final settings = ref.watch(appSettingsProvider);
    Future<void> show(String id, bool shown) async {
      final container = ProviderScope.containerOf(context, listen: false);
      final repository = container.read(settingsRepositoryProvider);
      // Changes only this id in the latest list, keeping concurrent edits.
      await repository.setCategoryHidden(id, !shown);
      container.read(appSettingsProvider.notifier).state = repository.load();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 4),
          child: Text(
            context.tr('분류 표시'),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: tokens.sub,
            ),
          ),
        ),
        for (final category in [
          ...settings.categories,
          ...ref.watch(friendCategoriesProvider),
        ])
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => show(
              category.id,
              settings.hiddenCategoryIds.contains(category.id),
            ),
            child: Row(
              children: [
                const SizedBox(width: 2),
                SizedBox.square(
                  dimension: 32,
                  child: Checkbox(
                    key: ValueKey('side-bar-category-${category.id}'),
                    visualDensity: VisualDensity.compact,
                    value: !settings.hiddenCategoryIds.contains(category.id),
                    activeColor: Color(category.colorValue),
                    side: BorderSide(
                      color: Color(category.colorValue),
                      width: 1.5,
                    ),
                    onChanged: (value) => show(category.id, value ?? true),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    context.l10n.categoryName(
                      id: category.id,
                      label: category.label,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
