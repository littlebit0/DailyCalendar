import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/event_completion_style.dart';
import '../domain/timetable.dart';

/// A semester timetable whose weekdays always fit the available width.
/// Dates and date-specific modes can also be shown for a selected week.
class WeeklyTimetableGrid extends StatelessWidget {
  const WeeklyTimetableGrid({
    super.key,
    required this.days,
    required this.occurrences,
    required this.use24HourTime,
    required this.onOccurrenceTap,
    required this.onEmptySlotTap,
    this.showDates = false,
    this.previewCourseIds = const {},
    this.compact = false,
  });

  final List<DateTime> days;
  final List<ClassOccurrence> occurrences;
  final bool use24HourTime;
  final ValueChanged<ClassOccurrence> onOccurrenceTap;
  final void Function(int weekday, int startMinute) onEmptySlotTap;
  final bool showDates;

  /// IDs of unsaved candidates displayed alongside the saved timetable.
  final Set<String> previewCourseIds;

  /// A denser overview for a timetable displayed above the course picker.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const SizedBox.shrink();
    final visible = occurrences.where(
      (occurrence) =>
          days.any((day) => DateUtils.isSameDay(day, occurrence.date)),
    );
    final startMinute =
        visible.fold<int>(
          9 * 60,
          (start, occurrence) =>
              math.min(start, occurrence.meeting.startMinute),
        ) ~/
        60 *
        60;
    final endMinute =
        (visible.fold<int>(
                  18 * 60,
                  (end, occurrence) =>
                      math.max(end, occurrence.meeting.endMinute),
                ) /
                60)
            .ceil() *
        60;
    final hourCount = (endMinute - startMinute) ~/ 60;
    final scheme = Theme.of(context).colorScheme;
    final textScaler = MediaQuery.textScalerOf(context);
    final railWidth = math.max(
      use24HourTime ? (compact ? 30.0 : 38.0) : (compact ? 38.0 : 46.0),
      textScaler.scale(compact ? 18 : 24) + 14,
    );
    final headerHeight = math.max(
      showDates ? (compact ? 44.0 : 52.0) : (compact ? 28.0 : 36.0),
      textScaler.scale(showDates ? 26 : (compact ? 11 : 14)) + 14,
    );
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dayLabels = [
      for (final day in days) DateFormat.E(locale).format(day),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedHeight;
        final bodyHeight = bounded
            ? math.max(0.0, constraints.maxHeight - headerHeight - 2)
            : 9 * 60.0;
        final minimumHourHeight = compact
            ? math.max(22.0, textScaler.scale(11) * 1.25 + 8)
            : 48.0;
        final hourHeight = (bodyHeight / hourCount)
            .clamp(
              minimumHourHeight,
              compact ? math.max(36.0, minimumHourHeight) : 76.0,
            )
            .toDouble();
        final gridHeight = hourCount * hourHeight;
        final dayWidth =
            math.max(0.0, constraints.maxWidth - railWidth - 2) / days.length;
        final body = SingleChildScrollView(
          key: const ValueKey('timetable-grid-scroll'),
          child: SizedBox(
            height: gridHeight,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _TimetableLines(
                      color: scheme.outlineVariant,
                      railWidth: railWidth,
                      dayWidth: dayWidth,
                      dayCount: days.length,
                      hourHeight: hourHeight,
                      hourCount: hourCount,
                    ),
                  ),
                ),
                for (var hour = 0; hour < hourCount; hour++)
                  Positioned(
                    left: 0,
                    top: hour * hourHeight,
                    width: railWidth,
                    height: hourHeight,
                    child: ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.topCenter,
                          child: Column(
                            children: [
                              Text(
                                DateFormat(
                                  use24HourTime ? 'HH' : 'h',
                                  locale,
                                ).format(
                                  DateTime(
                                    2000,
                                    1,
                                    1,
                                    startMinute ~/ 60 + hour,
                                  ),
                                ),
                                maxLines: 1,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                      fontSize: 11,
                                    ),
                              ),
                              if (!use24HourTime)
                                Text(
                                  DateFormat('a', locale).format(
                                    DateTime(
                                      2000,
                                      1,
                                      1,
                                      startMinute ~/ 60 + hour,
                                    ),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.clip,
                                  style: TextStyle(
                                    fontSize: 9,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                for (var dayIndex = 0; dayIndex < days.length; dayIndex++)
                  for (var hour = 0; hour < hourCount; hour++)
                    Positioned(
                      left: railWidth + dayIndex * dayWidth,
                      top: hour * hourHeight,
                      width: dayWidth,
                      height: hourHeight,
                      child: Semantics(
                        button: true,
                        label:
                            '${dayLabels[dayIndex]} ${_timeLabel(context, startMinute + hour * 60)} ${context.tr('수업 추가')}',
                        onTap: () => onEmptySlotTap(
                          days[dayIndex].weekday,
                          startMinute + hour * 60,
                        ),
                        child: InkWell(
                          key: ValueKey(
                            'timetable-slot-${days[dayIndex].weekday}-${startMinute + hour * 60}',
                          ),
                          onTap: () => onEmptySlotTap(
                            days[dayIndex].weekday,
                            startMinute + hour * 60,
                          ),
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
                for (var dayIndex = 0; dayIndex < days.length; dayIndex++)
                  for (final placement in _placeBlocks(
                    _mergeContinuousOccurrences(
                      visible
                          .where(
                            (item) =>
                                DateUtils.isSameDay(item.date, days[dayIndex]),
                          )
                          .toList(),
                    ),
                  ))
                    Positioned(
                      left:
                          railWidth +
                          dayIndex * dayWidth +
                          placement.lane * dayWidth / placement.laneCount +
                          1.5,
                      top:
                          (placement.block.startMinute - startMinute) /
                              60 *
                              hourHeight +
                          1,
                      width: math.max(0, dayWidth / placement.laneCount - 3),
                      height: math.max(
                        2,
                        (placement.block.endMinute -
                                    placement.block.startMinute) /
                                60 *
                                hourHeight -
                            2,
                      ),
                      child: _ClassBlock(
                        key: ValueKey(
                          'timetable-occurrence-${placement.block.occurrence.id}',
                        ),
                        occurrence: placement.block.occurrence,
                        timeLabel:
                            '${_timeLabel(context, placement.block.startMinute)}–${_timeLabel(context, placement.block.endMinute)}',
                        weekday: dayLabels[dayIndex],
                        isPreview: previewCourseIds.contains(
                          placement.block.occurrence.course.id,
                        ),
                        compact: compact,
                        onTap: () => _tapBlock(context, placement.block),
                      ),
                    ),
              ],
            ),
          ),
        );
        return Material(
          key: const ValueKey('weekly-timetable-grid'),
          color: scheme.surface,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(1),
            child: Column(
              mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
              children: [
                Container(
                  height: headerHeight,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    border: Border(
                      bottom: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Row(
                    children: [
                      SizedBox(width: railWidth),
                      for (var index = 0; index < days.length; index++)
                        SizedBox(
                          width: dayWidth,
                          child: Semantics(
                            header: true,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                                vertical: 4,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      dayLabels[index],
                                      key: ValueKey(
                                        'timetable-day-${days[index].weekday}',
                                      ),
                                      maxLines: 1,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(
                                            color: scheme.onSurface,
                                            fontWeight: FontWeight.w600,
                                            fontSize: compact ? 11 : null,
                                          ),
                                    ),
                                    if (showDates)
                                      Text(
                                        '${days[index].month}.${days[index].day}',
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (bounded)
                  Expanded(child: body)
                else
                  SizedBox(height: gridHeight, child: body),
              ],
            ),
          ),
        );
      },
    );
  }

  /// A merged block stands for several stored meetings, each with its own
  /// mode override, so a tap on it first asks which segment is meant.
  Future<void> _tapBlock(BuildContext context, _TimetableBlock block) async {
    if (block.members.length == 1) {
      onOccurrenceTap(block.occurrence);
      return;
    }
    final chosen = await showModalBottomSheet<ClassOccurrence>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                block.occurrence.course.title,
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final member in block.members)
                    ListTile(
                      key: ValueKey('timetable-segment-${member.id}'),
                      leading: const Icon(Icons.schedule),
                      title: Text(
                        '${_timeLabel(sheetContext, member.meeting.startMinute)}–${_timeLabel(sheetContext, member.meeting.endMinute)}',
                      ),
                      onTap: () => Navigator.pop(sheetContext, member),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen != null) onOccurrenceTap(chosen);
  }

  String _timeLabel(BuildContext context, int minute) {
    // 24:00 denotes the end of the same timetable day, not its midnight start.
    if (minute == 1440 && use24HourTime) return '24:00';
    return MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: (minute ~/ 60) % 24, minute: minute % 60),
      alwaysUse24HourFormat: use24HourTime,
    );
  }
}

class _ClassBlock extends StatelessWidget {
  const _ClassBlock({
    super.key,
    required this.occurrence,
    required this.weekday,
    required this.timeLabel,
    required this.onTap,
    required this.isPreview,
    required this.compact,
  });
  final ClassOccurrence occurrence;
  final String weekday;
  final String timeLabel;
  final VoidCallback onTap;
  final bool isPreview;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final course = occurrence.course;
    final room = occurrence.meeting.classroom;
    final color = Color(course.colorValue);
    final palette = calendarEventPalette(
      color,
      Color.alphaBlend(
        color.withValues(alpha: .16),
        Theme.of(context).colorScheme.surface,
      ),
    );
    final cancelled = occurrence.mode == LectureMode.cancelled;
    final label = [
      if (isPreview) context.tr('추가 미리보기'),
      course.title,
      '$weekday $timeLabel',
      if (room.isNotEmpty) room,
      context.tr(lectureModeLabel(occurrence.mode)),
      if (course.professor.isNotEmpty) course.professor,
    ].join(', ');
    return Semantics(
      button: !isPreview,
      label: label,
      onTap: isPreview ? null : onTap,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Material(
          key: isPreview
              ? ValueKey('timetable-preview-border-${course.id}')
              : null,
          color: palette.background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: isPreview
                ? BorderSide(color: palette.foreground, width: 2)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: isPreview ? null : onTap,
            excludeFromSemantics: true,
            child: ExcludeSemantics(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final inset = compact
                      ? 3.0
                      : constraints.maxWidth >= 50
                      ? 5.0
                      : 3.0;
                  final fontSize = compact
                      ? (constraints.maxWidth >= 50 ? 11.0 : 10.0)
                      : constraints.maxWidth >= 100
                      ? 13.0
                      : constraints.maxWidth >= 50
                      ? 12.0
                      : 11.0;
                  final lineHeight =
                      MediaQuery.textScalerOf(context).scale(fontSize) * 1.25;
                  final availableHeight = math.max(
                    0.0,
                    constraints.maxHeight - 8,
                  );
                  final lines = (availableHeight / lineHeight).floor();
                  final modeIcon = switch (occurrence.mode) {
                    LectureMode.inPerson => null,
                    LectureMode.liveOnline => Icons.videocam_outlined,
                    LectureMode.video => Icons.play_circle_outline,
                    LectureMode.cancelled => Icons.block,
                    LectureMode.exam => Icons.edit_note,
                  };
                  final showRoom = room.isNotEmpty && lines >= 3;
                  final showMode =
                      modeIcon != null &&
                      constraints.maxWidth >= 32 &&
                      lines >= 2;
                  final showDetails = showRoom || showMode;
                  final titleLines = math.max(
                    1,
                    math.min(4, lines - (showDetails ? 1 : 0)),
                  );
                  final showPreviewBadge =
                      isPreview &&
                      constraints.maxWidth >= 44 &&
                      constraints.maxHeight >= 32;
                  final style = TextStyle(
                    fontSize: fontSize,
                    height: 1.25,
                    color: palette.foreground,
                    fontWeight: FontWeight.w600,
                    decoration: cancelled
                        ? TextDecoration.lineThrough
                        : TextDecoration.none,
                    decorationColor: calendarEventStrikeColor(context),
                  );
                  return ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            inset,
                            compact ? 3 : 4,
                            inset + (showPreviewBadge ? 14 : 0),
                            compact ? 3 : 4,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Flexible(
                                child: Text(
                                  course.title,
                                  maxLines: titleLines,
                                  overflow: TextOverflow.ellipsis,
                                  style: style,
                                ),
                              ),
                              if (showDetails)
                                Row(
                                  children: [
                                    Expanded(
                                      child: showRoom
                                          ? Text(
                                              room,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: style.copyWith(
                                                fontWeight: FontWeight.normal,
                                                decoration: TextDecoration.none,
                                              ),
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                    if (showMode)
                                      Icon(
                                        modeIcon,
                                        size: 12,
                                        color: palette.foreground,
                                      ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                        if (showPreviewBadge)
                          Positioned(
                            top: 4,
                            right: 4,
                            child: DecoratedBox(
                              key: ValueKey(
                                'timetable-preview-badge-${course.id}',
                              ),
                              decoration: BoxDecoration(
                                color: palette.foreground,
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Icon(
                                Icons.add,
                                size: 12,
                                color: palette.background,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Consecutive meetings of one course drawn as a single grid block. The
/// occurrence is the first meeting, so keys still address stored data; every
/// merged meeting stays in [members] so each can still be opened and
/// overridden on its own.
class _TimetableBlock {
  const _TimetableBlock(
    this.occurrence,
    this.startMinute,
    this.endMinute,
    this.sourceEndMinute,
    this.members,
  );
  final ClassOccurrence occurrence;
  final List<ClassOccurrence> members;
  final int startMinute;
  final int endMinute;

  /// Latest end as published, before the half-hour grid snapping, so the gap
  /// test sees the real recess rather than the snapped boundaries.
  final int sourceEndMinute;
}

/// A longer gap is a real break between sessions, not a bell-schedule recess.
const _maxMergeGapMinutes = 60;

/// Joins meetings of one day that the school data split at recesses: same
/// course, classroom and lecture mode with less than an hour between them.
/// Overlapping meetings merge too, keeping the later end.
List<_TimetableBlock> _mergeContinuousOccurrences(
  List<ClassOccurrence> occurrences,
) {
  final sorted = [...occurrences]
    ..sort((a, b) {
      final time = a.meeting.startMinute.compareTo(b.meeting.startMinute);
      if (time != 0) return time;
      final end = a.meeting.endMinute.compareTo(b.meeting.endMinute);
      return end != 0 ? end : a.id.compareTo(b.id);
    });
  final result = <_TimetableBlock>[];
  final open = <String, int>{};
  for (final item in sorted) {
    final key =
        '${item.course.id}\u0000${item.meeting.classroom}\u0000${item.mode.name}';
    final index = open[key];
    final previous = index == null ? null : result[index];
    if (previous != null &&
        item.meeting.originalStartMinute - previous.sourceEndMinute <
            _maxMergeGapMinutes) {
      result[index!] = _TimetableBlock(
        previous.occurrence,
        previous.startMinute,
        math.max(previous.endMinute, item.meeting.endMinute),
        math.max(previous.sourceEndMinute, item.meeting.originalEndMinute),
        [...previous.members, item],
      );
    } else {
      open[key] = result.length;
      result.add(
        _TimetableBlock(
          item,
          item.meeting.startMinute,
          item.meeting.endMinute,
          item.meeting.originalEndMinute,
          [item],
        ),
      );
    }
  }
  return result;
}

class _Placement {
  _Placement(this.block, this.lane);
  final _TimetableBlock block;
  final int lane;
  int laneCount = 1;
}

/// Allocate lanes within connected overlap groups, so adjacent classes retain
/// the full column width while every simultaneous class remains tappable.
List<_Placement> _placeBlocks(List<_TimetableBlock> blocks) {
  blocks.sort((a, b) {
    final time = a.startMinute.compareTo(b.startMinute);
    if (time != 0) return time;
    final end = a.endMinute.compareTo(b.endMinute);
    return end != 0 ? end : a.occurrence.id.compareTo(b.occurrence.id);
  });
  final result = <_Placement>[];
  final group = <_Placement>[];
  final laneEnds = <int>[];
  var groupEnd = -1;
  void finishGroup() {
    for (final placement in group) {
      placement.laneCount = laneEnds.length;
    }
    group.clear();
    laneEnds.clear();
  }

  for (final block in blocks) {
    if (block.startMinute >= groupEnd) finishGroup();
    var lane = laneEnds.indexWhere((end) => end <= block.startMinute);
    if (lane == -1) {
      lane = laneEnds.length;
      laneEnds.add(block.endMinute);
    } else {
      laneEnds[lane] = block.endMinute;
    }
    final placement = _Placement(block, lane);
    result.add(placement);
    group.add(placement);
    groupEnd = math.max(groupEnd, block.endMinute);
  }
  finishGroup();
  return result;
}

class _TimetableLines extends CustomPainter {
  const _TimetableLines({
    required this.color,
    required this.railWidth,
    required this.dayWidth,
    required this.dayCount,
    required this.hourHeight,
    required this.hourCount,
  });
  final Color color;
  final double railWidth;
  final double dayWidth;
  final int dayCount;
  final double hourHeight;
  final int hourCount;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = .6;
    for (var day = 0; day <= dayCount; day++) {
      final x = railWidth + day * dayWidth;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var hour = 1; hour < hourCount; hour++) {
      final y = hour * hourHeight;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_TimetableLines oldDelegate) =>
      color != oldDelegate.color ||
      railWidth != oldDelegate.railWidth ||
      dayWidth != oldDelegate.dayWidth ||
      dayCount != oldDelegate.dayCount ||
      hourHeight != oldDelegate.hourHeight ||
      hourCount != oldDelegate.hourCount;
}
