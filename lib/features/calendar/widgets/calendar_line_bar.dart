import 'dart:ui' as ui show ImageFilter;

import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/notifications/briefing_inbox.dart';
import '../../../core/theme/daily_design.dart';
import '../../assistant/presentation/assistant_page.dart';
import '../../friends/presentation/friends_page.dart';
import '../../imogi/presentation/imogi_tab_icon.dart';
import 'moving_selection.dart';

/// The pages, in the order of their buttons: first the views and the quick view
/// in one row above the calendar, then the others.
enum CalendarLineBarItem {
  month,
  week,
  day,
  quickView,
  timetable,
  imogi,
  friends,
  assistant;

  bool get isView => index <= day.index;

  /// The button of the page in the bottom bar and the side bar: every calendar
  /// view is the calendar.
  CalendarLineBarItem get page => isView ? month : this;
}

/// Bottom navigation of a phone: the calendar and the other pages in one floating
/// bar, and a separate button that adds an event.
class CalendarLineBar extends StatefulWidget {
  const CalendarLineBar({
    super.key,
    required this.selected,
    required this.onSelected,
    this.friends = false,
    this.assistantInbox,
    this.onAdd,
    this.addLabel = '일정 추가',
  });

  /// The page shown; the quick view belongs to the calendar here.
  final CalendarLineBarItem selected;
  final ValueChanged<CalendarLineBarItem> onSelected;

  /// Whether this build has friends.
  final bool friends;

  /// Null in a build without the assistant.
  final BriefingInbox? assistantInbox;

  /// Null on pages that have their own add button.
  final VoidCallback? onAdd;
  final String addLabel;

  @override
  State<CalendarLineBar> createState() => _CalendarLineBarState();
}

class _CalendarLineBarState extends State<CalendarLineBar> {
  static const _height = 62.0;

  List<(CalendarLineBarItem, IconData, String)> get _pages => [
    (CalendarLineBarItem.month, Icons.calendar_month_outlined, '캘린더'),
    (CalendarLineBarItem.timetable, Icons.school_outlined, '시간표'),
    (CalendarLineBarItem.imogi, imogiIcon, '잊모기'),
    if (widget.friends) (CalendarLineBarItem.friends, friendsIcon, '친구'),
    if (widget.assistantInbox != null)
      (CalendarLineBarItem.assistant, assistantIcon, 'AI'),
  ];

  /// Item under a finger that slides along the bar.
  CalendarLineBarItem? _dragItem;

  void _drag(double dx, double width) {
    final pages = _pages;
    final page = (width - 12) / pages.length;
    final item = pages[((dx - 6) / page).floor().clamp(0, pages.length - 1)].$1;
    if (item != _dragItem) setState(() => _dragItem = item);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shown =
        _dragItem ??
        (widget.selected == CalendarLineBarItem.quickView
            ? CalendarLineBarItem.month
            : widget.selected.page);
    final shadow = [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? 0.5 : 0.16),
        blurRadius: 20,
        offset: const Offset(0, 6),
      ),
    ];
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 10),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(_height / 2),
                      boxShadow: shadow,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(_height / 2),
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: Container(
                          key: const ValueKey('calendar-bottom-bar'),
                          height: _height,
                          decoration: BoxDecoration(
                            color: tokens.surface.withValues(alpha: 0.86),
                            borderRadius: BorderRadius.circular(_height / 2),
                            border: Border.all(
                              color: dark
                                  ? const Color(0x33ffffff)
                                  : const Color(0xf2ffffff),
                            ),
                          ),
                          child: LayoutBuilder(
                            builder: (context, constraints) => GestureDetector(
                              key: const ValueKey('bottom-mode-switcher'),
                              behavior: HitTestBehavior.opaque,
                              onHorizontalDragStart: (details) => _drag(
                                details.localPosition.dx,
                                constraints.maxWidth,
                              ),
                              onHorizontalDragUpdate: (details) => _drag(
                                details.localPosition.dx,
                                constraints.maxWidth,
                              ),
                              onHorizontalDragCancel: () =>
                                  setState(() => _dragItem = null),
                              onHorizontalDragEnd: (_) {
                                final item = _dragItem;
                                setState(() => _dragItem = null);
                                if (item != null) widget.onSelected(item);
                              },
                              child: _items(context, tokens, shown),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.onAdd != null) ...[
                  const SizedBox(width: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: shadow,
                    ),
                    child: IconButton.filled(
                      key: const ValueKey('calendar-add-event'),
                      tooltip: context.tr(widget.addLabel),
                      onPressed: widget.onAdd,
                      style: IconButton.styleFrom(
                        backgroundColor: tokens.accent,
                        foregroundColor: tokens.onAccent,
                        fixedSize: const Size.square(_height),
                        shape: const CircleBorder(),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 28),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _items(
    BuildContext context,
    DailyDesignTokens tokens,
    CalendarLineBarItem shown,
  ) => MovingSelection<CalendarLineBarItem>(
    selected: shown,
    look: (_) => (color: tokens.soft, radius: 27),
    builder: (context, keyOf) => Row(
      children: [
        const SizedBox(width: 5),
        for (final page in _pages)
          if (page.$1 == CalendarLineBarItem.assistant)
            Expanded(
              child: ListenableBuilder(
                listenable: widget.assistantInbox!,
                builder: (context, _) => _page(
                  context,
                  tokens,
                  shown,
                  page,
                  keyOf(page.$1),
                  unread: widget.assistantInbox!.hasUnread,
                ),
              ),
            )
          else
            Expanded(
              child: _page(context, tokens, shown, page, keyOf(page.$1)),
            ),
        const SizedBox(width: 5),
      ],
    ),
  );

  Widget _page(
    BuildContext context,
    DailyDesignTokens tokens,
    CalendarLineBarItem shown,
    (CalendarLineBarItem, IconData, String) page,
    Key markKey, {
    bool unread = false,
  }) {
    final (item, icon, name) = page;
    final label = context.tr(name);
    final picture = Icon(icon, size: 24, color: tokens.ink);
    return Semantics(
      container: true,
      button: true,
      selected: item == shown,
      label: label,
      value: unread ? context.tr('안 읽은 정리 있음') : null,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onSelected(item),
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: Container(
                key: markKey,
                height: 54,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (unread)
                      AssistantUnreadDot(child: picture)
                    else
                      ImogiTabIcon(
                        enabled: item == CalendarLineBarItem.imogi,
                        child: picture,
                      ),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
                          maxLines: 1,
                          style: TextStyle(
                            color: tokens.ink,
                            fontSize: 11,
                            height: 1.3,
                            letterSpacing: -0.3,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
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
