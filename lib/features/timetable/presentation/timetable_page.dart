import 'dart:async';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/update/update_required_view.dart';
import '../../../core/widgets/close_own_route.dart';
import '../../../core/widgets/unsaved_changes_scope.dart';
import '../data/timetable_store.dart';
import '../domain/timetable.dart';
import '../domain/timetable_term.dart';
import '../domain/timetable_colors.dart';
import '../data/university_catalog.dart';
import 'weekly_timetable_grid.dart';
import 'timetable_term_picker.dart';
import 'timetable_settings_page.dart';
import 'university_course_page.dart';

String _time(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
String _weekday(BuildContext context, int day) => DateFormat.E(
  Localizations.localeOf(context).toLanguageTag(),
).format(DateTime(2026, 1, 5 + day - 1));
Future<bool> _save(BuildContext context, Future<void> Function() action) async {
  if (blockedByRequiredUpdateIn(context)) return false;
  try {
    await action();
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('시간표를 저장하지 못했어요. 다시 시도해 주세요.'))),
      );
    }
    return false;
  }
}

class TimetablePage extends ConsumerStatefulWidget {
  const TimetablePage({super.key, this.loadCatalog = UniversityCatalog.load});
  final Future<List<UniversityDataset>> Function() loadCatalog;
  @override
  ConsumerState<TimetablePage> createState() => TimetablePageState();
}

class TimetablePageState extends ConsumerState<TimetablePage> {
  DateTime _date = DateTime.now();
  bool _showWeekChanges = false;

  /// The term and period [_date] was last aligned to.
  (int, String, DateTime?, DateTime?)? _alignedTerm;

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(timetableStoreProvider);
    final settings = ref.watch(appSettingsProvider);
    final theme = Theme.of(context);
    final tokens = DailyUi.isDesktop ? null : DailyDesignTokens.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        // Opening the page, changing the term, or a period that arrives later.
        final term = (
          store.activeYear,
          store.activeSemester,
          store.activePeriod?.start,
          store.activePeriod?.end,
        );
        if (_alignedTerm != term) {
          _alignedTerm = term;
          _alignWeek(store);
        }
        final monday = _mondayOf(_date);
        final courses = store.activeClasses;
        final hasDatedMeetings = courses.any(
          (course) => course.meetings.any((meeting) => meeting.date != null),
        );
        // A weekly template cannot represent different dated sessions accurately.
        final showWeekChanges =
            _showWeekChanges ||
            hasDatedMeetings ||
            // The redesigned page always shows a week of the term.
            (tokens != null && store.activePeriod != null);
        final lastDay = [
          for (final course in courses) ...[
            for (final meeting in course.meetings) meeting.weekday,
            // A weekend exam needs its day even without weekend classes.
            if (showWeekChanges)
              for (final exam in course.exams.values) exam.day!.weekday,
          ],
        ].fold<int>(5, (n, day) => day > n ? day : n);
        final days = List.generate(
          lastDay,
          (i) => DateTime(monday.year, monday.month, monday.day + i),
        );
        final occurrences = showWeekChanges
            ? classOccurrences(
                courses,
                days,
                includeUnscheduled: true,
                periodFor: (course) =>
                    store.periodFor(course.academicYear, course.semester),
              )
            : <ClassOccurrence>[
                for (final course in courses)
                  for (final meeting in course.meetings)
                    ClassOccurrence(
                      course,
                      meeting,
                      days[meeting.weekday - 1],
                      course.defaultMode,
                    ),
              ];
        void search() => _add(
          store,
          () => Navigator.of(context, rootNavigator: true).push<void>(
            MaterialPageRoute(
              builder: (_) => UniversityCoursePage(
                store: store,
                loadCatalog: widget.loadCatalog,
                university:
                    settings.academicProfile?.timetableUniversity ?? 'smu',
                universityName:
                    settings.academicProfile?.displayName ?? '상명대학교',
                initialCampus: settings.academicProfile?.timetableCampus,
              ),
            ),
          ),
        );
        final untimedCourses = [
          for (final course in courses)
            if (course.meetings.isEmpty) course,
        ];
        Widget grid() => WeeklyTimetableGrid(
          days: days,
          occurrences: occurrences,
          use24HourTime: settings.use24HourTime,
          showDates: showWeekChanges,
          onOccurrenceTap: (occurrence) {
            if (showWeekChanges) {
              showClassOccurrence(context, store, occurrence);
            } else {
              showTimetableClassDetails(context, store, occurrence.course);
            }
          },
          onEmptySlotTap: (weekday, startMinute) => _add(
            store,
            () => showClassEditor(
              context,
              store,
              initialWeekday: weekday,
              initialStartMinute: startMinute,
            ),
          ),
        );
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1440),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14) / 14;
                final content = Column(
                  key: const ValueKey('timetable-page'),
                  children: [
                    if (tokens != null)
                      ..._designedHeader(
                        context,
                        tokens,
                        store,
                        monday: monday,
                        lastDay: days.last,
                        showWeek: showWeekChanges,
                        onSearch: search,
                      )
                    else ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 2, 8, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  TextButton.icon(
                                    key: const ValueKey(
                                      'timetable-term-picker',
                                    ),
                                    style: TextButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      minimumSize: const Size(0, 32),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: () => _term(context, store),
                                    icon: const Icon(
                                      Icons.expand_more,
                                      size: 16,
                                    ),
                                    iconAlignment: IconAlignment.end,
                                    label: Text(
                                      timetableTermLabel(
                                        context,
                                        store.activeYear,
                                        store.activeSemester,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Text(
                                    store.activeName ?? context.tr('내 시간표'),
                                    key: const ValueKey('timetable-name'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton.filledTonal(
                              key: const ValueKey('timetable-search'),
                              tooltip: context.tr('강의 검색'),
                              onPressed: store.loadError != null
                                  ? null
                                  : search,
                              icon: const Icon(Icons.search),
                            ),
                            IconButton(
                              key: const ValueKey('timetable-add'),
                              tooltip: context.tr('직접 추가'),
                              onPressed: store.loadError != null
                                  ? null
                                  : () => _add(
                                      store,
                                      () => showClassEditor(context, store),
                                    ),
                              icon: const Icon(Icons.add),
                            ),
                            IconButton(
                              key: const ValueKey('timetable-menu'),
                              tooltip: context.tr('시간표 설정'),
                              onPressed: () => _openSettings(context),
                              icon: const Icon(Icons.settings_outlined),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              TextButton.icon(
                                key: const ValueKey('timetable-period'),
                                onPressed: store.loadError != null
                                    ? null
                                    : () => _openSettings(context),
                                icon: const Icon(Icons.date_range, size: 18),
                                label: Text(
                                  store.activePeriod != null
                                      ? context.tr(
                                          '학기 기간: {period}',
                                          args: {
                                            'period': timetablePeriodLabel(
                                              context,
                                              store.activePeriod!,
                                            ),
                                          },
                                        )
                                      : '${context.tr('학기 기간 설정')} · ${context.tr('기간을 설정하면 주·일간 일정에 수업이 보여요.')}',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              if (!hasDatedMeetings)
                                TextButton.icon(
                                  key: const ValueKey('timetable-week-toggle'),
                                  onPressed: () => setState(() {
                                    _showWeekChanges = !_showWeekChanges;
                                    if (_showWeekChanges) _alignWeek(store);
                                  }),
                                  icon: Icon(
                                    _showWeekChanges
                                        ? Icons.calendar_view_week_outlined
                                        : Icons.event_repeat_outlined,
                                    size: 18,
                                  ),
                                  label: Text(
                                    context.tr(
                                      _showWeekChanges ? '기본 시간표' : '주간 변경',
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (showWeekChanges)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: context.tr('이전 주'),
                              onPressed: () => _moveWeek(-7),
                              icon: const Icon(Icons.chevron_left),
                            ),
                            Flexible(
                              child: TextButton(
                                onPressed: _pickWeek,
                                child: Text(
                                  [
                                    '${DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag()).format(monday)} – ${DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag()).format(days.last)}',
                                    ?_weekText(context, store, monday),
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: context.tr('다음 주'),
                              onPressed: () => _moveWeek(7),
                              icon: const Icon(Icons.chevron_right),
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => _date = DateTime.now()),
                              child: Text(context.tr('이번 주')),
                            ),
                          ],
                        ),
                    ],
                    Expanded(
                      child: _MinGridHeight(
                        // Day names above at least 200 of class cells.
                        height: 200 + 48 * textScale,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: store.loadError != null
                              ? Center(
                                  child: Text(
                                    context.tr(
                                      '시간표를 읽지 못했어요. 저장된 시간표는 그대로 있어요.',
                                    ),
                                  ),
                                )
                              : tokens != null && courses.isEmpty
                              ? _DesignedEmptyTimetable(
                                  onSearch: search,
                                  onAdd: () => _add(
                                    store,
                                    () => showClassEditor(context, store),
                                  ),
                                )
                              : grid(),
                        ),
                      ),
                    ),
                    if (untimedCourses.isNotEmpty)
                      _UntimedCourses(
                        wide: tokens != null,
                        courses: untimedCourses,
                        onTap: (course) =>
                            showTimetableClassDetails(context, store, course),
                      ),
                    if (tokens == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Text(
                              context.tr(
                                '수업 {count}개',
                                args: {'count': courses.length},
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                context.tr(
                                  showWeekChanges
                                      ? '수업을 눌러 그날의 강의 방식이나 휴강을 바꿔요.'
                                      : store.hasPendingSync
                                      ? '시간표를 Google Drive에 저장하고 있어요.'
                                      : '시간표는 Google Drive에 저장돼요.',
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
                // A very short window must still allow reaching every control,
                // and the rows around the grid must not squeeze it away.
                final minHeight =
                    320.0 + (textScale > 1 ? textScale - 1 : 0) * 240;
                final short = constraints.maxHeight < minHeight;
                return SingleChildScrollView(
                  primary: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: short
                          ? minHeight.clamp(460.0, double.infinity)
                          : constraints.maxHeight,
                    ),
                    child: IntrinsicHeight(child: content),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  /// The term as the title, its two actions, and the shown week below.
  List<Widget> _designedHeader(
    BuildContext context,
    DailyDesignTokens tokens,
    TimetableStore store, {
    required DateTime monday,
    required DateTime lastDay,
    required bool showWeek,
    required VoidCallback onSearch,
  }) {
    final failed = store.loadError != null;
    String day(DateTime date) => '${date.month}.${date.day}';
    final weekStyle = TextButton.styleFrom(
      foregroundColor: tokens.ink,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      textStyle: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
    );
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Semantics(
                  header: true,
                  child: TextButton.icon(
                    key: const ValueKey('timetable-term-picker'),
                    onPressed: () => _term(context, store),
                    style: TextButton.styleFrom(
                      foregroundColor: tokens.ink,
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Icons.expand_more_rounded, size: 24),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        timetableTermLabel(
                          context,
                          store.activeYear,
                          store.activeSemester,
                        ),
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.8,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('timetable-search'),
              tooltip: context.tr('강의 검색'),
              onPressed: failed ? null : onSearch,
              icon: const Icon(Icons.search_rounded),
            ),
            IconButton(
              key: const ValueKey('timetable-menu'),
              tooltip: context.tr('시간표 설정'),
              onPressed: () => _openSettings(context),
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 16, 4),
        child: Row(
          children: showWeek
              ? [
                  Expanded(
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: context.tr('이전 주'),
                          onPressed: () => _moveWeek(-7),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Flexible(
                          child: TextButton(
                            onPressed: _pickWeek,
                            style: weekStyle,
                            child: Text(
                              [
                                ?_weekText(context, store, monday),
                                '${day(monday)} – ${day(lastDay)}',
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: context.tr('다음 주'),
                          onPressed: () => _moveWeek(7),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    onPressed: () => setState(() => _date = DateTime.now()),
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.soft,
                      foregroundColor: tokens.ink,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(context.tr('이번 주')),
                  ),
                ]
              : [
                  const SizedBox(width: 8),
                  Flexible(
                    child: TextButton.icon(
                      key: const ValueKey('timetable-period'),
                      onPressed: failed ? null : () => _openSettings(context),
                      style: weekStyle,
                      icon: const Icon(Icons.date_range_outlined, size: 20),
                      label: Text(
                        context.tr('학기 기간 설정'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
        ),
      ),
    ];
  }

  /// The term week shown, from its first day inside the saved term.
  String? _weekText(
    BuildContext context,
    TimetableStore store,
    DateTime monday,
  ) {
    final period = store.activePeriod;
    if (period == null) return null;
    for (var i = 0; i < 7; i++) {
      final week = timetableWeekNumber(
        period,
        DateTime(monday.year, monday.month, monday.day + i),
      );
      if (week != null) {
        return context.tr('{week}주차', args: {'week': '$week'});
      }
    }
    return null;
  }

  void _moveWeek(int days) => setState(() {
    _date = DateTime(_date.year, _date.month, _date.day + days);
  });

  Future<void> _pickWeek() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1900),
      lastDate: DateTime(9999, 12, 31),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<TimetablePeriod?> _suggestPeriod(int year, String semester) async {
    final university =
        ref.read(appSettingsProvider).academicProfile?.timetableUniversity ??
        'smu';
    final defaults = await ref.read(timetablePeriodDefaultsProvider.future);
    return defaults.periodFor(year, semester, university: university);
  }

  /// Runs an add flow and shows the added classes, which may not meet this week.
  /// Opens the editor for a new class, for an add button outside the page.
  void addClass() {
    final store = ref.read(timetableStoreProvider);
    if (store.loadError != null) return;
    unawaited(_add(store, () => showClassEditor(context, store)));
  }

  Future<void> _add(TimetableStore store, Future<void> Function() open) async {
    final before = {for (final course in store.activeClasses) course.id};
    await open();
    if (!mounted) return;
    if (store.activeClasses.any((course) => !before.contains(course.id))) {
      setState(() => _alignWeek(store));
    }
  }

  /// Moves a week without classes to the closest term week: the first one
  /// before the term, the last one after it. Without a saved period the
  /// published class dates and their exams decide.
  void _alignWeek(TimetableStore store) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final courses = store.activeClasses;
    final monday = _mondayOf(_date);
    final examDays = [
      for (final course in courses)
        for (final exam in course.exams.values) ?exam.day,
    ];
    // Exams keep their own date, even outside the term.
    if (examDays.any((date) => _mondayOf(date) == monday)) return;
    final period = store.activePeriod;
    if (period != null) {
      if (period.contains(_date)) return;
      _date = today.isBefore(period.start)
          ? period.start
          : today.isAfter(period.end)
          ? period.end
          : today;
      return;
    }
    if (!courses.any(
      (course) => course.meetings.any((meeting) => meeting.date != null),
    )) {
      return;
    }
    final dates = [
      ...examDays,
      for (final course in courses)
        for (final meeting in course.meetings)
          if (meeting.teachingDate case final date?)
            // An exam replaces this class day and is shown on its own date.
            if (course.dayExamKey(meeting, date) == null) date,
    ];
    if (dates.isEmpty || dates.any((date) => _mondayOf(date) == monday)) return;
    int distance(DateTime date) => date.difference(today).abs().inHours;
    _date = dates.reduce((a, b) => distance(b) < distance(a) ? b : a);
  }

  Future<void> _openSettings(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(builder: (_) => const TimetableSettingsPage()),
      );

  Future<void> _term(BuildContext context, TimetableStore store) =>
      showTimetablePicker(context, store, suggestPeriod: _suggestPeriod);
}

DateTime _mondayOf(DateTime date) =>
    DateTime(date.year, date.month, date.day - date.weekday + 1);

String _detailTime(BuildContext context, int minute) {
  final use24HourTime = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(appSettingsProvider).use24HourTime;
  if (minute == 1440 && use24HourTime) return '24:00';
  return MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay(hour: (minute ~/ 60) % 24, minute: minute % 60),
    alwaysUse24HourFormat: use24HourTime,
  );
}

/// Asks for at least [height] when the page is measured. The grid itself lays
/// out from the space it is given, so it has no height of its own to report.
class _MinGridHeight extends SingleChildRenderObjectWidget {
  const _MinGridHeight({required this.height, required Widget super.child});
  final double height;

  @override
  _RenderMinGridHeight createRenderObject(BuildContext context) =>
      _RenderMinGridHeight(height);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMinGridHeight renderObject,
  ) => renderObject.height = height;
}

class _RenderMinGridHeight extends RenderProxyBox {
  _RenderMinGridHeight(this._height);
  double _height;
  set height(double value) {
    if (value == _height) return;
    _height = value;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicHeight(double width) => _height;

  @override
  double computeMaxIntrinsicHeight(double width) => _height;
}

class _DesignedEmptyTimetable extends StatelessWidget {
  const _DesignedEmptyTimetable({required this.onSearch, required this.onAdd});

  final VoidCallback onSearch;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context)!;
    Widget button(
      IconData icon,
      String label,
      VoidCallback onPressed, {
      required bool primary,
    }) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: primary ? tokens.accent : tokens.soft,
          foregroundColor: primary ? tokens.onAccent : tokens.ink,
          minimumSize: const Size(280, 50),
          shape: const StadiumBorder(),
        ),
        icon: Icon(icon, size: 20),
        label: Text(context.tr(label)),
      ),
    );
    return Center(
      child: SingleChildScrollView(
        child: Column(
          children: [
            Icon(Icons.school_outlined, size: 48, color: tokens.sub),
            const SizedBox(height: 14),
            Text(
              context.tr('아직 수업이 없어요.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              context.tr('학교 시간표에서 고르거나 직접 추가하세요.'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: tokens.sub),
            ),
            const SizedBox(height: 14),
            button(Icons.search_rounded, '강의 검색', onSearch, primary: true),
            button(Icons.add_rounded, '직접 추가', onAdd, primary: false),
          ],
        ),
      ),
    );
  }
}

/// Courses the school publishes without weekday or time, shown under the grid.
class _UntimedCourses extends StatelessWidget {
  const _UntimedCourses({
    required this.courses,
    required this.onTap,
    this.wide = false,
  });

  /// Starts at the page edge instead of centering below the grid.
  final bool wide;
  final List<TimetableClass> courses;
  final ValueChanged<TimetableClass> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: wide ? double.infinity : null,
      key: const ValueKey('timetable-untimed'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('원격·시간 미정 강좌'), style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          // The grid is Expanded above, so a long list scrolls inside a bounded
          // band instead of overflowing small screens or large text.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: (MediaQuery.sizeOf(context).height * .15).clamp(
                48.0,
                160.0,
              ),
            ),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final course in courses)
                    ActionChip(
                      key: ValueKey('timetable-untimed-${course.id}'),
                      avatar: CircleAvatar(
                        backgroundColor: Color(course.colorValue),
                        radius: 6,
                      ),
                      label: Text(course.title),
                      onPressed: () => onTap(course),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showTimetableClassDetails(
  BuildContext context,
  TimetableStore store,
  TimetableClass course,
) async {
  final exams = course.exams.entries.toList()
    ..sort((a, b) => a.value.date.compareTo(b.value.date));
  final action = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .75,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          key: const ValueKey('class-details'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    course.title,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                IconButton(
                  tooltip: context.tr('닫기'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (course.professor.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(course.professor),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Chip(
                avatar: const Icon(Icons.school_outlined, size: 18),
                label: Text(context.tr(lectureModeLabel(course.defaultMode))),
              ),
            ),
            for (final meeting in timetableDisplayMeetings(course.meetings))
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.access_time, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_weekday(context, meeting.weekday)} ${_detailTime(context, meeting.startMinute)} – ${_detailTime(context, meeting.endMinute)}',
                          ),
                          if (meeting.roomLabel.isNotEmpty)
                            Text(
                              meeting.roomLabel,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (course.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(course.note),
              ),
            for (final entry in exams)
              ListTile(
                key: ValueKey('class-details-exam-${entry.key}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.edit_note),
                title: Text(
                  '${context.tr('시험')} · ${DateFormat.yMMMEd(Localizations.localeOf(context).toLanguageTag()).format(entry.value.day!)}',
                ),
                subtitle: Text(
                  [
                    '${_detailTime(context, entry.value.startMinute)} – ${_detailTime(context, entry.value.endMinute)}',
                    if (entry.value.classroom.isNotEmpty) entry.value.classroom,
                  ].join(' · '),
                ),
                onTap: () => Navigator.pop(context, 'exam:${entry.key}'),
              ),
            if (course.meetings.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('class-details-add-exam'),
                    onPressed: () => Navigator.pop(context, 'exam'),
                    icon: const Icon(Icons.add),
                    label: Text(context.tr('시험 추가')),
                  ),
                ),
              ),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('class-details-edit'),
                onPressed: () => Navigator.pop(context, 'edit'),
                icon: const Icon(Icons.edit_outlined),
                label: Text(context.tr('수업 수정')),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (action == null ||
      !context.mounted ||
      blockedByRequiredUpdateIn(context)) {
    return;
  }
  final key = action.startsWith('exam:') ? action.substring(5) : null;
  // The sheet may have stayed open while a sync merge changed the class.
  final latest = store.classes.where((c) => c.id == course.id).firstOrNull;
  if (action == 'edit') {
    // The editor itself says that a class deleted meanwhile cannot be saved.
    await showClassEditor(context, store, course: latest ?? course);
    return;
  }
  if (latest == null || (key != null && !latest.exams.containsKey(key))) {
    return;
  }
  if (key == null) {
    await showOccurrenceMode(context, store, latest);
  } else {
    await _showOccurrenceModeFor(context, store, latest.examOccurrence(key));
  }
}

/// '3주차' or '3-1주차' for [o] in its saved term, null without a term.
String? classWeekText(
  BuildContext context,
  TimetableStore store,
  ClassOccurrence o,
) {
  final week = classWeekLabel(
    o,
    store.periodFor(o.course.academicYear, o.course.semester),
  );
  return week == null ? null : context.tr('{week}주차', args: {'week': week});
}

/// Every block of the class day of [meeting] on [date], earliest first.
List<ClassMeeting> _classDayMeetings(
  TimetableClass course,
  ClassMeeting meeting,
  DateTime date,
) => {
  meeting.id: meeting,
  for (final m in course.meetingsOn(date)) m.id: m,
}.values.toList()..sort((a, b) => a.startMinute.compareTo(b.startMinute));

Future<void> showClassOccurrence(
  BuildContext context,
  TimetableStore store,
  ClassOccurrence occurrence,
) async {
  // The grid opens one block, but a mode change applies to the class day.
  final meetings = occurrence.examKey != null
      ? occurrence.meetings
      : _classDayMeetings(
          occurrence.course,
          occurrence.meeting,
          occurrence.date,
        );
  final action = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(occurrence.course.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            DateFormat.yMMMEd(
              Localizations.localeOf(context).toLanguageTag(),
            ).format(occurrence.date),
          ),
          if (classWeekText(context, store, occurrence) case final week?)
            Text(week),
          // A merged class day lists each block (#1277).
          for (final meeting in meetings) ...[
            Text(
              '${_detailTime(context, meeting.startMinute)} – ${_detailTime(context, meeting.endMinute)}',
            ),
            if (meeting.roomLabel.isNotEmpty) Text(meeting.roomLabel),
          ],
          if (occurrence.course.professor.isNotEmpty)
            Text(occurrence.course.professor),
          Text(context.tr(lectureModeLabel(occurrence.mode))),
          if (occurrence.course.note.isNotEmpty) Text(occurrence.course.note),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, 'edit'),
          child: Text(context.tr('수업 수정')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'mode'),
          child: Text(context.tr('이번 수업 방식')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('닫기')),
        ),
      ],
    ),
  );
  if (!context.mounted || action == null) return;
  // The occurrence dialog may have stayed open while a release was found.
  if (blockedByRequiredUpdateIn(context)) return;
  if (action == 'edit') {
    // A sync merge may have changed the class meanwhile; for a deleted one the
    // editor itself says that it cannot be saved.
    final latest = store.classes
        .where((c) => c.id == occurrence.course.id)
        .firstOrNull;
    await showClassEditor(context, store, course: latest ?? occurrence.course);
    return;
  }
  if (action != 'mode') return;
  await _showOccurrenceModeFor(context, store, occurrence);
}

Future<void> _showOccurrenceModeFor(
  BuildContext context,
  TimetableStore store,
  ClassOccurrence occurrence,
) async {
  final course = occurrence.course;
  final examKey = occurrence.examKey;
  if (examKey == null) {
    await showOccurrenceMode(
      context,
      store,
      course,
      meeting: occurrence.meeting,
      date: occurrence.date,
    );
    return;
  }
  // An exam occurrence edits the class occurrence it replaced, if any.
  final slash = course.replacesOccurrence(examKey)
      ? examKey.lastIndexOf('/')
      : -1;
  final replaced = slash < 0
      ? null
      : course.meetings
            .where((m) => m.id == examKey.substring(0, slash))
            .firstOrNull;
  await showOccurrenceMode(
    context,
    store,
    course,
    meeting: slash > 0 ? replaced : null,
    date: slash > 0 ? DateTime.tryParse(examKey.substring(slash + 1)) : null,
    examKey: examKey,
  );
}

/// The mode of one occurrence ([meeting] on [date]), including an exam that
/// replaces it. Without a meeting it edits or adds an exam that replaces
/// nothing ([examKey] null adds one).
Future<void> showOccurrenceMode(
  BuildContext context,
  TimetableStore store,
  TimetableClass course, {
  ClassMeeting? meeting,
  DateTime? date,
  String? examKey,
}) => showDialog<void>(
  context: context,
  builder: (_) => _OccurrenceModeDialog(
    store: store,
    course: course,
    meeting: meeting,
    date: date,
    examKey:
        examKey ??
        (meeting != null && date != null
            ? course.overrideKey(meeting, date)
            : null),
  ),
);

class _OccurrenceModeDialog extends StatefulWidget {
  const _OccurrenceModeDialog({
    required this.store,
    required this.course,
    this.meeting,
    this.date,
    this.examKey,
  });
  final TimetableStore store;
  final TimetableClass course;
  final ClassMeeting? meeting;
  final DateTime? date;
  final String? examKey;

  @override
  State<_OccurrenceModeDialog> createState() => _OccurrenceModeDialogState();
}

class _OccurrenceModeDialogState extends State<_OccurrenceModeDialog> {
  late final ClassExam? _exam = widget.examKey == null
      ? null
      : widget.course.exams[widget.examKey];
  bool get _replaces => widget.meeting != null && widget.date != null;
  late var _selected = _exam != null || !_replaces
      ? LectureMode.exam.name
      // The change applies to the whole class day (#1277).
      : widget.course.dayOverride(widget.meeting!, widget.date!)?.name ??
            'default';
  late var _examDate =
      _exam?.day ?? widget.date ?? DateUtils.dateOnly(DateTime.now());
  // A new exam starts from the whole class day it replaces.
  late final _day = _replaces
      ? _classDayMeetings(widget.course, widget.meeting!, widget.date!)
      : const <ClassMeeting>[];
  late var _start =
      _exam?.startMinute ?? _day.firstOrNull?.startMinute ?? 9 * 60;
  late var _end =
      _exam?.endMinute ??
      (_day.isEmpty
          ? 10 * 60
          : _day.map((m) => m.endMinute).reduce((a, b) => a > b ? a : b));
  late final _room = TextEditingController(
    text: _exam?.classroom ?? widget.meeting?.roomLabel ?? '',
  );
  var _busy = false;

  @override
  void dispose() {
    _room.dispose();
    super.dispose();
  }

  Future<void> _submit({bool delete = false}) async {
    final store = widget.store, course = widget.course;
    final ok = await _save(context, () async {
      if (_selected == LectureMode.exam.name && !delete) {
        await store.setExam(
          course.id,
          widget.examKey ?? '/${const Uuid().v4()}',
          ClassExam(
            date: timetableDateKey(_examDate),
            startMinute: _start,
            endMinute: _end,
            classroom: _room.text.trim(),
          ),
        );
      } else if (_replaces) {
        await store.setOverride(
          course.id,
          widget.meeting!.id,
          widget.date!,
          _selected == 'default' ? null : LectureMode.values.byName(_selected),
        );
      } else {
        await store.setExam(course.id, widget.examKey!, null);
      }
    });
    if (!mounted) return;
    if (ok) {
      closeOwnRoute(context);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final exam = _selected == LectureMode.exam.name;
    final validTime = _start < _end;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dialog = AlertDialog(
      key: const ValueKey('occurrence-mode-dialog'),
      title: Text(context.tr(_replaces ? '이번 수업 방식' : '시험 일정')),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_replaces)
            DropdownButtonFormField<String>(
              key: const ValueKey('occurrence-mode'),
              initialValue: _selected,
              isExpanded: true,
              items: [
                DropdownMenuItem(
                  value: 'default',
                  child: Text(
                    '${context.tr('기본값 사용')} (${context.tr(lectureModeLabel(widget.course.defaultMode))})',
                  ),
                ),
                for (final mode in LectureMode.values)
                  DropdownMenuItem(
                    value: mode.name,
                    child: Text(context.tr(lectureModeLabel(mode))),
                  ),
              ],
              onChanged: _busy ? null : (v) => setState(() => _selected = v!),
            ),
          if (exam) ...[
            if (_replaces) const SizedBox(height: 12),
            ListTile(
              key: const ValueKey('exam-date'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_outlined),
              title: Text(context.tr('시험 날짜')),
              subtitle: Text(DateFormat.yMMMEd(locale).format(_examDate)),
              enabled: !_busy,
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _examDate,
                  firstDate: DateTime(1900),
                  lastDate: DateTime(9999, 12, 31),
                );
                if (picked != null && mounted) {
                  setState(() => _examDate = picked);
                }
              },
            ),
            ListTile(
              key: const ValueKey('exam-start'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule),
              title: Text(context.tr('시작 시간')),
              subtitle: Text(_detailTime(context, _start)),
              enabled: !_busy,
              onTap: () async {
                final picked = await _pickClassTime(
                  context,
                  _start,
                  isEnd: false,
                );
                if (picked != null && mounted) setState(() => _start = picked);
              },
            ),
            ListTile(
              key: const ValueKey('exam-end'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule_outlined),
              title: Text(context.tr('종료 시간')),
              subtitle: Text(_detailTime(context, _end)),
              enabled: !_busy,
              onTap: () async {
                final picked = await _pickClassTime(context, _end, isEnd: true);
                if (picked != null && mounted) setState(() => _end = picked);
              },
            ),
            if (!validTime)
              Text(
                context.tr('종료 시간은 시작 시간보다 늦어야 해요.'),
                key: const ValueKey('exam-time-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('exam-room'),
              controller: _room,
              enabled: !_busy,
              decoration: InputDecoration(labelText: context.tr('시험 장소')),
            ),
          ],
        ],
      ),
      actions: [
        if (!_replaces && _exam != null)
          TextButton(
            key: const ValueKey('exam-delete'),
            onPressed: _busy
                ? null
                : () {
                    setState(() => _busy = true);
                    _submit(delete: true);
                  },
            child: Text(context.tr('삭제')),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(context.tr('취소')),
        ),
        FilledButton(
          key: const ValueKey('occurrence-mode-save'),
          onPressed: _busy || (exam && !validTime)
              ? null
              : () {
                  setState(() => _busy = true);
                  _submit();
                },
          child: Text(context.tr('저장')),
        ),
      ],
    );
    return PopScope(canPop: !_busy, child: dialog);
  }
}

Future<int?> _pickClassTime(
  BuildContext context,
  int minute, {
  required bool isEnd,
}) => showDialog<int>(
  context: context,
  builder: (_) => _ClassTimePicker(minute: minute, isEnd: isEnd),
);

class _ClassTimePicker extends StatefulWidget {
  const _ClassTimePicker({required this.minute, required this.isEnd});
  final int minute;
  final bool isEnd;

  @override
  State<_ClassTimePicker> createState() => _ClassTimePickerState();
}

class _ClassTimePickerState extends State<_ClassTimePicker> {
  late final _controller = ScrollController(
    initialScrollOffset: ((widget.minute ~/ 30 - 3) * 56.0).clamp(0, 2200),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    key: const ValueKey('class-meeting-time-picker'),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360, maxHeight: 480),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr(widget.isEnd ? '종료 시간' : '시작 시간'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: context.tr('닫기'),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView.builder(
              controller: _controller,
              itemCount: 48,
              itemExtent: (MediaQuery.textScalerOf(context).scale(16) + 24)
                  .clamp(56, double.infinity),
              itemBuilder: (context, index) {
                final value = (index + (widget.isEnd ? 1 : 0)) * 30;
                return ListTile(
                  key: ValueKey('class-time-$value'),
                  selected: value == widget.minute,
                  title: Text(
                    value == 1440 ? '24:00' : _detailTime(context, value),
                  ),
                  trailing: value == widget.minute
                      ? const Icon(Icons.check, size: 20)
                      : null,
                  onTap: () => Navigator.pop(context, value),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> showClassEditor(
  BuildContext context,
  TimetableStore store, {
  TimetableClass? course,
  bool isNew = false,
  int initialWeekday = 1,
  int initialStartMinute = 540,
}) => showDialog<void>(
  context: context,
  useSafeArea: false,
  barrierDismissible: false,
  builder: (_) => Dialog.fullscreen(
    key: const ValueKey('class-editor-popup'),
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.fromBorderSide(DailyUi.popupBorder(context)),
      ),
      child: _ClassEditor(
        store: store,
        course: course,
        isNew: isNew,
        initialWeekday: initialWeekday,
        initialStartMinute: initialStartMinute,
      ),
    ),
  ),
);

class _ClassEditor extends StatefulWidget {
  const _ClassEditor({
    required this.store,
    this.course,
    this.isNew = false,
    this.initialWeekday = 1,
    this.initialStartMinute = 540,
  });
  final int initialWeekday;
  final int initialStartMinute;
  final bool isNew;
  final TimetableStore store;
  final TimetableClass? course;
  @override
  State<_ClassEditor> createState() => _ClassEditorState();
}

class _ClassEditorState extends State<_ClassEditor> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.course?.title);
  late final _professor = TextEditingController(text: widget.course?.professor);
  late final _note = TextEditingController(text: widget.course?.note);
  late final _meetings = [...?widget.course?.meetings];
  late var _mode = widget.course?.defaultMode ?? LectureMode.inPerson;
  late var _color = widget.course != null && !widget.isNew
      ? widget.course!.colorValue
      : selectNewCourseColor(widget.store.activeClasses);
  var _busy = false;
  late final String _initialInput;
  @override
  void initState() {
    super.initState();
    // Only a brand-new course starts with a default block. An existing course
    // without published times stays untimed when just its memo or color changes.
    if (_meetings.isEmpty && widget.course == null) {
      _meetings.add(
        ClassMeeting(
          id: const Uuid().v4(),
          weekday: widget.initialWeekday,
          startMinute: widget.initialStartMinute,
          endMinute: (widget.initialStartMinute + 60).clamp(1, 1440),
        ),
      );
    }
    _initialInput = _input();
  }

  /// Everything the user can change here, to tell whether closing loses it.
  String _input() => jsonEncode([
    _title.text,
    _professor.text,
    _note.text,
    [for (final meeting in _meetings) meeting.toJson()],
    _mode.name,
    _color,
  ]);

  bool _hasChanges() => _input() != _initialInput;

  @override
  void dispose() {
    _title.dispose();
    _professor.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UnsavedChangesScope(
    saving: _busy,
    hasChanges: _hasChanges,
    child: _content(context),
  );

  Widget _content(BuildContext context) =>
      _scaffold(context, DailyDesignTokens.of(context));

  Widget _scaffold(BuildContext context, DailyDesignTokens? tokens) => Scaffold(
    backgroundColor: tokens?.group,
    appBar: AppBar(
      backgroundColor: tokens?.group,
      leading: IconButton(
        tooltip: context.tr('닫기'),
        onPressed: _busy
            ? null
            : () => closeEditor(context, hasChanges: _hasChanges()),
        icon: const Icon(Icons.close),
      ),
      title: Text(
        context.tr(widget.course == null || widget.isNew ? '수업 추가' : '수업 수정'),
      ),
      actions: [
        if (widget.course != null && !widget.isNew)
          IconButton(
            tooltip: context.tr('삭제'),
            onPressed: _busy ? null : _delete,
            icon: const Icon(Icons.delete_outline),
          ),
        if (tokens != null)
          TextButton(
            key: const ValueKey('class-save'),
            onPressed: _busy ? null : _submit,
            child: Text(
              context.tr('저장'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Form(
          key: _form,
          child: ListView(
            // Its controller is the route's, which [_submit] scrolls.
            primary: true,
            padding: const EdgeInsets.all(20),
            children: [
              DailyFieldGroup(
                children: [
                  TextFormField(
                    key: const ValueKey('class-title'),
                    controller: _title,
                    decoration: InputDecoration(labelText: context.tr('과목명')),
                    validator: (s) => s == null || s.trim().isEmpty
                        ? context.tr('꼭 입력해 주세요.')
                        : null,
                  ),
                  TextFormField(
                    controller: _professor,
                    decoration: InputDecoration(labelText: context.tr('교수명')),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              DailyFieldGroup(
                children: [
                  DropdownButtonFormField<LectureMode>(
                    initialValue: _mode,
                    decoration: InputDecoration(
                      labelText: context.tr('기본 강의 방식'),
                    ),
                    items: [
                      for (final m in LectureMode.values.where(
                        (m) =>
                            m != LectureMode.cancelled && m != LectureMode.exam,
                      ))
                        DropdownMenuItem(
                          value: m,
                          child: Text(context.tr(lectureModeLabel(m))),
                        ),
                    ],
                    onChanged: (m) => _mode = m!,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              DailyFieldGroup(
                children: [
                  for (var i = 0; i < _meetings.length; i++)
                    Card(
                      elevation: tokens == null ? null : 0,
                      color: tokens?.field,

                      child: ListTile(
                        title: Text(
                          '${_meetings[i].date ?? _weekday(context, _meetings[i].weekday)} ${_time(_meetings[i].startMinute)} – ${_time(_meetings[i].endMinute)}',
                        ),
                        subtitle: Text(
                          _meetings[i].roomLabel.isEmpty
                              ? context.tr('강의실 미지정')
                              : _meetings[i].roomLabel,
                        ),
                        onTap: _busy ? null : () => _meeting(i),
                        trailing: _meetings.length > 1
                            ? IconButton(
                                tooltip: context.tr('삭제'),
                                onPressed: _busy
                                    ? null
                                    : () =>
                                          setState(() => _meetings.removeAt(i)),
                                icon: const Icon(Icons.remove_circle_outline),
                              )
                            : const Icon(Icons.edit_outlined),
                      ),
                    ),
                  TextButton.icon(
                    onPressed: _busy ? null : () => _meeting(null),
                    icon: const Icon(Icons.add),
                    label: Text(context.tr('수업 시간 추가')),
                  ),
                ],
              ),
              if (tokens != null) const SizedBox(height: 16),
              DailyFieldGroup(
                children: [
                  TextFormField(
                    controller: _note,
                    maxLines: 3,
                    decoration: InputDecoration(labelText: context.tr('메모')),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              DailyFieldGroup(
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final c in {...timetableCourseColors, _color})
                        MergeSemantics(
                          child: Semantics(
                            selected: c == _color,
                            child: IconButton(
                              tooltip:
                                  '${context.tr('색상')} #${(c & 0xffffff).toRadixString(16).padLeft(6, '0')}',
                              onPressed: _busy
                                  ? null
                                  : () => setState(() => _color = c),
                              icon: Icon(
                                c == _color ? Icons.check_circle : Icons.circle,
                                color: Color(c),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              if (tokens == null) ...[
                const SizedBox(height: 20),
                FilledButton(
                  key: const ValueKey('class-save'),
                  onPressed: _busy ? null : _submit,
                  child: Text(context.tr('저장')),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
  Future<void> _meeting(int? index) async {
    final previous = index == null ? null : _meetings[index];
    var day = previous?.weekday ?? 1;
    var start = previous?.startMinute ?? 540;
    var end = previous?.endMinute ?? 600;
    var room = previous?.roomLabel ?? '';
    final key = GlobalKey<FormState>();
    final result = await showDialog<ClassMeeting>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(context.tr('수업 시간')),
          scrollable: true,
          content: Form(
            key: key,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  initialValue: day,
                  items: [
                    for (var d = 1; d <= 7; d++)
                      DropdownMenuItem(
                        value: d,
                        child: Text(_weekday(context, d)),
                      ),
                  ],
                  onChanged: previous?.date == null ? (d) => day = d! : null,
                ),
                TextButton(
                  key: const ValueKey('class-meeting-start'),
                  onPressed: () async {
                    final minute = await _pickClassTime(
                      context,
                      start,
                      isEnd: false,
                    );
                    if (minute != null && context.mounted) {
                      setState(() => start = minute);
                    }
                  },
                  child: Text('${context.tr('시작 시간')} ${_time(start)}'),
                ),
                TextButton(
                  key: const ValueKey('class-meeting-end'),
                  onPressed: () async {
                    final minute = await _pickClassTime(
                      context,
                      end,
                      isEnd: true,
                    );
                    if (minute != null && context.mounted) {
                      setState(() => end = minute);
                    }
                  },
                  child: Text('${context.tr('종료 시간')} ${_time(end)}'),
                ),
                FormField<void>(
                  validator: (_) =>
                      start < end ? null : context.tr('종료 시간은 시작 시간보다 늦어야 해요.'),
                  builder: (state) => state.hasError
                      ? Text(
                          state.errorText!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                TextFormField(
                  initialValue: room,
                  onChanged: (value) => room = value,
                  decoration: InputDecoration(labelText: context.tr('강의실')),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr('취소')),
            ),
            FilledButton(
              onPressed: () {
                if (key.currentState!.validate()) {
                  Navigator.pop(
                    context,
                    ClassMeeting(
                      id: previous?.id ?? const Uuid().v4(),
                      weekday: day,
                      startMinute: start == previous?.startMinute
                          ? previous!.originalStartMinute
                          : start,
                      endMinute: end == previous?.endMinute
                          ? previous!.originalEndMinute
                          : end,
                      classroom: room.trim(),
                      date: previous?.date,
                    ),
                  );
                }
              },
              child: Text(context.tr('저장')),
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted) {
      setState(() {
        if (index == null) {
          _meetings.add(result);
        } else {
          _meetings[index] = result;
        }
      });
    }
  }

  /// [latest] with what the user did to each block since [opened]: a block
  /// left alone keeps the change, or the removal, of the other device.
  List<ClassMeeting> _mergedMeetings(
    List<ClassMeeting> opened,
    List<ClassMeeting> latest,
  ) {
    final before = {for (final m in opened) m.id: jsonEncode(m.toJson())};
    final edited = {
      for (final m in _meetings)
        if (before[m.id] != jsonEncode(m.toJson())) m.id: m,
    };
    final removed = before.keys.toSet()..removeAll(_meetings.map((m) => m.id));
    return [
      for (final m in latest)
        if (!removed.contains(m.id)) edited.remove(m.id) ?? m,
      ...edited.values,
    ];
  }

  Future<void> _submit() async {
    if (_title.text.trim().isEmpty) {
      // The list drops the title field when it is scrolled far away, so it is
      // brought back first; its validator then shows the reason in view.
      PrimaryScrollController.of(context).jumpTo(0);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) _form.currentState!.validate();
      return;
    }
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final previous = widget.course;
    final editing = previous != null && !widget.isNew;
    // The editor copied the course when it opened. A sync merge may have
    // changed or deleted it since, so what the user did not touch is read from
    // the store at save time and a deleted course is not written back.
    TimetableClass? stored() => editing
        ? widget.store.classes.where((c) => c.id == previous.id).firstOrNull
        : previous;
    Map<String, LectureMode>? storedOverrides() =>
        editing ? stored()?.overrides : previous?.overrides ?? const {};
    void reportDeleted() {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('다른 기기에서 지운 수업이라 저장하지 않았어요.'))),
      );
      setState(() => _busy = false);
    }

    final earlier = storedOverrides();
    if (earlier == null) return reportDeleted();
    var meetings = editing
        ? _mergedMeetings(previous.meetings, stored()!.meetings)
        : _meetings;
    final ids = meetings.map((m) => m.id).toSet();
    var kept = occurrenceOverridesForMeetings(meetings, earlier);
    // Changes of blocks that still exist but whose weekday moved can no longer
    // apply; ask before dropping them (removed blocks drop theirs as before).
    final lost = earlier.keys.where(
      (key) => ids.contains(key.split('/').first) && !kept.containsKey(key),
    );
    if (lost.isNotEmpty) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.tr('요일 변경')),
          content: Text(
            context.tr(
              '요일을 바꾸면 이 수업의 휴강·수업 방식 변경 {count}건이 지워져요. 새 요일에는 적용할 수 없어요. 계속할까요?',
              args: {'count': '${lost.length}'},
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('취소')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.tr('삭제하고 저장')),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      // The store may have merged again while the question was open.
      final latest = storedOverrides();
      if (latest == null) return reportDeleted();
      if (editing) {
        meetings = _mergedMeetings(previous.meetings, stored()!.meetings);
      }
      kept = occurrenceOverridesForMeetings(meetings, latest);
    }
    final base = stored();
    // The other device's value stays unless the user changed that field here.
    T changed<T>(T opened, T edited, T latest) =>
        editing && edited == opened ? latest : edited;
    final course = TimetableClass(
      id: previous?.id ?? const Uuid().v4(),
      title: changed(previous?.title, _title.text, base?.title)!.trim(),
      meetings: meetings,
      academicYear: base?.academicYear ?? widget.store.activeYear,
      semester: base?.semester ?? widget.store.activeSemester,
      professor: changed(
        previous?.professor,
        _professor.text,
        base?.professor,
      )!.trim(),
      note: changed(previous?.note, _note.text, base?.note)!.trim(),
      colorValue: changed(previous?.colorValue, _color, base?.colorValue)!,
      defaultMode: changed(previous?.defaultMode, _mode, base?.defaultMode)!,
      sourceType: base?.sourceType ?? 'manual',
      sourceId: base?.sourceId,
      period: base?.period,
      overrides: kept,
      // Exams survive a moved or removed block as exams that replace nothing.
      // Exams of a moved or removed block then replace nothing; their keys stay.
      exams: base?.exams ?? const {},
    );
    final ok = await _save(context, () => widget.store.save(course));
    if (!mounted) return;
    if (ok) {
      closeOwnRoute(context);
    } else {
      setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('수업 삭제')),
        content: Text(context.tr('이 수업과 회차별 변경을 삭제할까요?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('취소')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('삭제')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final ok = await _save(
      context,
      () => widget.store.remove(widget.course!.id),
    );
    if (!mounted) return;
    if (ok) {
      closeOwnRoute(context);
    } else {
      setState(() => _busy = false);
    }
  }
}
