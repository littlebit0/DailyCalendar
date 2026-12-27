import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:flutter/semantics.dart';

import '../../../core/alarms/alarm_service.dart';
import '../../../core/calendar/calendar_event_span.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/localization/twelve_hour_material_localizations.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/widgets/close_own_route.dart';
import '../../../core/widgets/unsaved_changes_scope.dart';
import '../domain/alarm_triggers.dart';
import '../domain/calendar_event.dart';
import '../domain/event_category.dart';
import '../domain/event_draft.dart';
import '../domain/event_template.dart';
import '../domain/recurrence_rule.dart';
import '../domain/frequent_places.dart';
import 'event_save_failure.dart';
import 'frequent_places_field.dart';

enum _RecurrenceEndMode { never, until, count }

enum _ValidationTarget { title, date, time, recurrence, category }

class EventEditorDialog extends StatefulWidget {
  const EventEditorDialog({
    super.key,
    required this.initialDate,
    this.initialEndDate,
    this.initialAllDay,
    this.event,
    this.initialTitle,
    this.initialMemo,
    this.categories = EventCategory.values,
    this.loadCategories,
    this.defaultReminderMinutes = 60,
    this.defaultReminderMinutesList,
    this.alarmService = const UnsupportedAlarmService(),
    this.frequentPlaces,
    this.loadPlaceEvents,
    this.use24HourTime = true,
    this.templates = const [],
    this.onQuickAdd,
    this.onSaveTemplate,
    this.templateMode = false,
    this.failedDraft,
  });

  final DateTime initialDate;
  final DateTime? initialEndDate;
  final bool? initialAllDay;
  final CalendarEvent? event;

  /// Prefills a new event, e.g. when an imogi item is converted.
  final String? initialTitle;
  final String? initialMemo;
  final List<EventCategory> categories;
  final List<EventCategory> Function()? loadCategories;
  final int defaultReminderMinutes;
  final List<int>? defaultReminderMinutesList;
  final AlarmService alarmService;
  final FrequentPlaces? frequentPlaces;
  final Future<List<CalendarEvent>> Function()? loadPlaceEvents;

  /// The app's time display setting; labels and pickers follow it instead of
  /// the device default.
  final bool use24HourTime;

  /// Saved templates offered as one-tap quick add while creating an event.
  final List<EventTemplate> templates;

  /// Creates and saves an event from a template; throws when it cannot.
  /// Receives the start date currently shown in the editor.
  final Future<void> Function(EventTemplate template, DateTime date)?
  onQuickAdd;

  /// Stores the current editor contents as a new template.
  final Future<void> Function(EventDraft draft)? onSaveTemplate;

  /// Edits a template's contents: no recurrence or weather, no quick add.
  final bool templateMode;

  /// What was entered before a save that failed. The editor opens with it and
  /// says so instead of starting over from [event].
  final EventDraft? failedDraft;

  @override
  State<EventEditorDialog> createState() => _EventEditorDialogState();
}

class _EventEditorDialogState extends State<EventEditorDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _memoController;
  late final TextEditingController _locationController;
  late final TextEditingController _urlController;
  late final TextEditingController _weatherController;
  late final FocusNode _titleFocusNode;
  late final ScrollController _scrollController;
  late DateTime _startDate;
  late DateTime _endDate;
  late TimeOfDay _startTime;
  late TimeOfDay _endTime;
  late bool _allDay;

  /// Set while the all-day switch hides an end time of midnight, whose stored
  /// end date is the day after the last day the event covers.
  var _hidesMidnightEnd = false;

  /// An imported end can lie seconds after the minute the time field shows, so
  /// 00:00 is then not midnight. Picking a time clears it.
  var _endHasSeconds = false;
  EventCategory? _category;
  bool _categoryChanged = false;
  late List<int> _reminders;
  late RecurrenceFrequency _frequency;
  late int _recurrenceInterval;
  late _RecurrenceEndMode _recurrenceEndMode;
  late DateTime? _recurrenceUntil;
  late int? _recurrenceCount;
  bool _recurrenceCountChanged = false;
  late bool _showDday;
  late bool _showOvernightOnFollowingDays;
  late bool _alarmEnabled;
  late TimeOfDay _allDayAlarmTime;
  late List<int> _alarmMinutes;
  late List<DateTime> _alarmCustomTimes;

  /// The source's legacy minutes, kept while a custom time is the earliest.
  late int _legacyAlarmMinutes;
  AlarmAuthorizationState _alarmState = AlarmAuthorizationState.unsupported;
  var _alarmStateLoading = true;
  String? _validationMessage;
  _ValidationTarget? _validationTarget;
  var _quickAdding = false;
  late final List<Object?> _initialInput;

  bool get _isLms => widget.event?.lms != null;

  @override
  void initState() {
    super.initState();
    final failed = widget.failedDraft;
    final source = widget.event;
    final event = failed == null
        ? source
        : source == null
        ? failed.toEvent(id: '', now: failed.startAt, deviceId: '')
        : failed.applyTo(source);
    if (failed != null) {
      _categoryChanged = failed.categoryChanged;
      _recurrenceCountChanged = failed.recurrenceCountChanged;
    }
    _titleController = TextEditingController(
      text: event?.title ?? widget.initialTitle ?? '',
    );
    _memoController = TextEditingController(
      text: event?.memo ?? widget.initialMemo ?? '',
    );
    _locationController = TextEditingController(text: event?.location ?? '');
    _urlController = TextEditingController(text: event?.url ?? '');
    _weatherController = TextEditingController(text: event?.weather ?? '');
    _titleFocusNode = FocusNode();
    _scrollController = ScrollController();
    final sourceDate = event?.startAt ?? widget.initialDate;
    _startDate = DateTime(sourceDate.year, sourceDate.month, sourceDate.day);
    final initialEndDate = widget.initialEndDate ?? widget.initialDate;
    final sourceEnd = event == null
        ? initialEndDate
        : event.allDay
        // Calendar-day steps, not 24 hours, so DST days keep their date.
        ? DateTime(event.endAt.year, event.endAt.month, event.endAt.day - 1)
        : event.endAt;
    _endDate = DateTime(sourceEnd.year, sourceEnd.month, sourceEnd.day);
    if (_endDate.isBefore(_startDate)) {
      _endDate = _startDate;
    }
    // An all-day event stores no time of day, so turning all-day off starts
    // from the same hours as a new event.
    final hasTimes = event != null && !event.allDay;
    _startTime = hasTimes
        ? TimeOfDay.fromDateTime(event.startAt)
        : const TimeOfDay(hour: 9, minute: 0);
    _endTime = hasTimes
        ? TimeOfDay.fromDateTime(event.endAt)
        : const TimeOfDay(hour: 10, minute: 0);
    _endHasSeconds =
        hasTimes &&
        event.endAt.isAfter(
          DateTime(
            event.endAt.year,
            event.endAt.month,
            event.endAt.day,
            event.endAt.hour,
            event.endAt.minute,
          ),
        );
    _allDay = event?.allDay ?? widget.initialAllDay ?? false;
    final usableCategories = _usableCategories;
    _category = event == null
        ? usableCategories.first
        : _resolveCategory(event.category) ?? event.category;
    _reminders =
        event?.reminderMinutesBeforeList ??
        normalizeReminderMinutes(
          widget.defaultReminderMinutesList ?? [widget.defaultReminderMinutes],
        );
    _frequency = event?.recurrence.frequency ?? RecurrenceFrequency.none;
    _recurrenceInterval = event?.recurrence.interval ?? 1;
    _recurrenceUntil = event?.recurrence.until;
    _recurrenceCount = event?.recurrence.count;
    _recurrenceEndMode = _recurrenceUntil != null
        ? _RecurrenceEndMode.until
        : _recurrenceCount != null
        ? _RecurrenceEndMode.count
        : _RecurrenceEndMode.never;
    _showDday = event?.showDday ?? false;
    _showOvernightOnFollowingDays = event?.showOvernightOnFollowingDays ?? true;
    _alarmEnabled = event?.alarmEnabled ?? false;
    final allDayAlarmMinutes = event?.allDayAlarmMinutes ?? 9 * 60;
    _allDayAlarmTime = TimeOfDay(
      hour: allDayAlarmMinutes ~/ 60,
      minute: allDayAlarmMinutes % 60,
    );
    _alarmMinutes = event?.alarmMinutesBeforeList ?? const [0];
    _alarmCustomTimes = event?.alarmCustomAtList ?? const [];
    _legacyAlarmMinutes = event?.alarmMinutesBefore ?? 0;
    _initialInput = _input();
    unawaited(_loadAlarmState());
  }

  /// Everything the user can change here, to tell whether closing loses it. A
  /// field that is hidden and not saved counts as untouched.
  List<Object?> _input() => [
    _titleController.text,
    _memoController.text,
    _locationController.text,
    _urlController.text,
    _weatherController.text,
    _startDate,
    _endDate,
    _allDay ? null : _startTime,
    _allDay ? null : _endTime,
    _allDay,
    _category?.id,
    _reminders.join(','),
    _frequency,
    _savedInterval,
    _savedUntil,
    _savedCount,
    _showDday,
    _showOvernightOnFollowingDays,
    _alarmEnabled,
    _allDayAlarmTime,
    _alarmMinutes.join(','),
    _alarmCustomTimes.join(','),
  ];

  int get _savedInterval =>
      _frequency == RecurrenceFrequency.none ? 1 : _recurrenceInterval;

  DateTime? get _savedUntil =>
      _frequency == RecurrenceFrequency.none ||
          _recurrenceEndMode != _RecurrenceEndMode.until
      ? null
      : _recurrenceUntil;

  int? get _savedCount =>
      _frequency == RecurrenceFrequency.none ||
          _recurrenceEndMode != _RecurrenceEndMode.count
      ? null
      : _recurrenceCount;

  // What a failed save brought back is not stored yet.
  bool _hasChanges() =>
      widget.failedDraft != null || !listEquals(_input(), _initialInput);

  @override
  void dispose() {
    _titleFocusNode.dispose();
    _scrollController.dispose();
    _titleController.dispose();
    _memoController.dispose();
    _locationController.dispose();
    _urlController.dispose();
    _weatherController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final windowSize = MediaQuery.sizeOf(context);
    final windowClass = dailyWindowClassFor(windowSize);
    final androidTablet =
        Theme.of(context).platform == TargetPlatform.android &&
        windowClass != DailyWindowClass.compact;
    final editorWidth = switch (windowClass) {
      DailyWindowClass.expanded when androidTablet => 520.0,
      DailyWindowClass.medium when androidTablet => 460.0,
      _ => 430.0,
    };
    final startDateLabel = _formatDate(_startDate);
    final endDateLabel = _formatDate(_endDate);
    final startTimeLabel = _formatTime(_startTime);
    final endTimeLabel = _formatTime(_endTime);
    final contentMaxHeight = MediaQuery.sizeOf(context).height * 0.72;
    final message =
        _validationMessage ??
        (widget.failedDraft == null
            ? null
            : context.tr(eventSaveFailureMessage));

    final tokens = DailyDesignTokens.of(context);
    final fullScreen =
        tokens != null &&
        !DailyUi.isDesktop &&
        windowClass == DailyWindowClass.compact;
    final editorTheme = Theme.of(context).copyWith(
      inputDecorationTheme: tokens != null
          ? null
          : Theme.of(context).inputDecorationTheme.copyWith(
              filled: true,
              fillColor: DailyUi.groupedSurface(context),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: DailyUi.separator(context)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: DailyUi.separator(context)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: DailyUi.accent(context),
                  width: 1.5,
                ),
              ),
            ),
    );

    final title = context.tr(
      widget.templateMode
          ? '템플릿 수정'
          : widget.event == null
          ? '일정 추가'
          : '일정 수정',
    );
    final form = Theme(
      data: editorTheme,
      child: SizedBox(
        width: fullScreen ? double.infinity : editorWidth,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: fullScreen ? double.infinity : contentMaxHeight,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message != null) ...[
                _DialogValidationMessage(message: message),
                const SizedBox(height: 12),
              ],
              Flexible(
                child: SingleChildScrollView(
                  controller: _scrollController,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Inside the scroll view so many templates never push
                      // the form out of the bounded dialog height.
                      if (_showsQuickAdd) ...[
                        _QuickAddTemplates(
                          templates: widget.templates,
                          busy: _quickAdding,
                          onSelected: _quickAdd,
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_isLms) ...[
                        Text(
                          widget.event!.title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          context.tr(
                            '제목·마감·제출 상태는 학교에서 새로 가져와요. Daily의 메모·분류·알림·완료 표시는 따로 보관돼요.',
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (!_isLms) ...[
                        DailyFieldGroup(
                          children: [
                            TextField(
                              controller: _titleController,
                              focusNode: _titleFocusNode,
                              style: tokens == null
                                  ? null
                                  : const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.5,
                                    ),
                              decoration: InputDecoration(
                                labelText: context.tr('제목'),
                                prefixIcon: const Icon(Icons.title_rounded),
                                errorText:
                                    _validationTarget == _ValidationTarget.title
                                    ? context.tr('제목을 입력해 주세요.')
                                    : null,
                              ),
                              autofocus: false,
                              onTapOutside: (_) => _dismissInput(),
                              textInputAction: TextInputAction.next,
                              onChanged: (_) {
                                if (_validationTarget == null ||
                                    _validationTarget ==
                                            _ValidationTarget.title &&
                                        _titleController.text
                                            .trim()
                                            .isNotEmpty) {
                                  _clearValidation();
                                }
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        DailyFieldGroup(
                          children: [
                            if (widget.templateMode)
                              _buildTemplateSpan(context)
                            else
                              Row(
                                children: [
                                  Expanded(
                                    child: _LabeledPickerButton(
                                      label: context.tr('시작일'),
                                      icon: Icons.calendar_today_outlined,
                                      value: startDateLabel,
                                      onPressed: _pickStartDate,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _LabeledPickerButton(
                                      label: context.tr('종료일'),
                                      icon: Icons.event_available_outlined,
                                      value: endDateLabel,
                                      onPressed: _pickEndDate,
                                    ),
                                  ),
                                ],
                              ),
                            if (!_allDay) ...[
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: _LabeledPickerButton(
                                      label: context.tr('시작 시간'),
                                      icon: Icons.schedule,
                                      value: startTimeLabel,
                                      onPressed: _pickStartTime,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _LabeledPickerButton(
                                      label: context.tr('종료 시간'),
                                      icon: Icons.schedule,
                                      value: endTimeLabel,
                                      onPressed: _pickEndTime,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 8),
                            SwitchListTile(
                              value: _allDay,
                              onChanged: (value) {
                                _clearValidation();
                                setState(() => _setAllDay(value));
                              },
                              title: Text(context.tr('종일')),
                              contentPadding: EdgeInsets.zero,
                            ),
                          ],
                        ),
                        if (tokens != null) const SizedBox(height: 12),
                      ],
                      DailyFieldGroup(
                        children: [
                          DropdownButtonFormField<EventCategory>(
                            onTap: _dismissInput,
                            key: ValueKey(_selectedCategory?.id),
                            initialValue: _selectedCategory,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: context.tr('분류'),
                              errorText: _selectedCategory == null
                                  ? context.tr('기존 분류가 없어요. 분류를 다시 선택해 주세요.')
                                  : null,
                              prefixIcon: const Icon(Icons.category_outlined),
                            ),
                            items: _usableCategories
                                .map(
                                  (category) => DropdownMenuItem(
                                    value: category,
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 10,
                                          height: 10,
                                          decoration: BoxDecoration(
                                            color: Color(category.colorValue),
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            context.l10n.categoryName(
                                              id: category.id,
                                              label: category.label,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) {
                              if (value != null) {
                                _clearValidation();
                                setState(() {
                                  _category = value;
                                  _categoryChanged = true;
                                });
                              }
                            },
                          ),
                          const SizedBox(height: 12),
                          InputDecorator(
                            decoration: InputDecoration(
                              labelText: context.tr('알림'),
                              prefixIcon: const Icon(
                                Icons.notifications_outlined,
                              ),
                            ),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                FilterChip(
                                  label: Text(context.tr('없음')),
                                  selected: _reminders.isEmpty,
                                  onSelected: (_) {
                                    _clearValidation();
                                    setState(() => _reminders = const <int>[]);
                                  },
                                ),
                                for (final minutes in _reminderOptions())
                                  FilterChip(
                                    label: Text(
                                      eventReminderLabel(context, minutes),
                                    ),
                                    selected: _reminders.contains(minutes),
                                    onSelected: (selected) =>
                                        _toggleReminder(minutes, selected),
                                  ),
                                IconButton.outlined(
                                  tooltip: context.tr('알림 직접 입력'),
                                  onPressed: _pickCustomReminder,
                                  icon: const Icon(Icons.edit_outlined),
                                ),
                              ],
                            ),
                          ),
                          if (_allDay)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  context.tr('종일 일정은 설정의 종일 알림 시간에 맞춰 알려 드려요.'),
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                              ),
                            ),
                          const SizedBox(height: 8),
                          SwitchListTile(
                            value:
                                _frequency == RecurrenceFrequency.none &&
                                _alarmEnabled,
                            onChanged:
                                _frequency != RecurrenceFrequency.none ||
                                    (!_alarmEnabled && !_alarmCanBeEnabled)
                                ? null
                                : _toggleAlarm,
                            title: Text(context.tr('일정 알람')),
                            subtitle: Text(_alarmSubtitle),
                            contentPadding: EdgeInsets.zero,
                          ),
                          if (_alarmEnabled &&
                              _allDay &&
                              _frequency == RecurrenceFrequency.none) ...[
                            const SizedBox(height: 4),
                            _LabeledPickerButton(
                              label: context.tr('종일 일정 알람 시각'),
                              icon: Icons.alarm,
                              value: _formatTime(_allDayAlarmTime),
                              onPressed: _pickAllDayAlarmTime,
                            ),
                          ],
                          if (_alarmEnabled &&
                              _frequency == RecurrenceFrequency.none) ...[
                            const SizedBox(height: 8),
                            _buildAlarmTimeSelector(context),
                          ],
                          const SizedBox(height: 12),
                          if (!_isLms && !widget.templateMode) ...[
                            DropdownButtonFormField<RecurrenceFrequency>(
                              onTap: _dismissInput,
                              initialValue: _frequency,
                              decoration: InputDecoration(
                                labelText: context.tr('반복'),
                                prefixIcon: const Icon(Icons.repeat_rounded),
                              ),
                              items: RecurrenceFrequency.values
                                  .map(
                                    (frequency) => DropdownMenuItem(
                                      value: frequency,
                                      child: Text(
                                        eventFrequencyLabel(context, frequency),
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (value) {
                                if (value != null) {
                                  _clearValidation();
                                  setState(() {
                                    // The switch and the save already ignore
                                    // the alarm while repeating; keep the choice
                                    // so switching back restores it.
                                    _frequency = value;
                                  });
                                }
                              },
                            ),
                            if (_frequency != RecurrenceFrequency.none) ...[
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: _LabeledPickerButton(
                                      label: context.tr('반복 간격'),
                                      icon: Icons.repeat,
                                      value: eventIntervalLabel(
                                        context,
                                        _frequency,
                                        _recurrenceInterval,
                                      ),
                                      onPressed: _pickRecurrenceInterval,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child:
                                        DropdownButtonFormField<
                                          _RecurrenceEndMode
                                        >(
                                          onTap: _dismissInput,
                                          initialValue: _recurrenceEndMode,
                                          decoration: InputDecoration(
                                            labelText: context.tr('반복 종료'),
                                          ),
                                          items: [
                                            DropdownMenuItem(
                                              value: _RecurrenceEndMode.never,
                                              child: Text(context.tr('종료 없음')),
                                            ),
                                            DropdownMenuItem(
                                              value: _RecurrenceEndMode.until,
                                              child: Text(context.tr('날짜 정하기')),
                                            ),
                                            DropdownMenuItem(
                                              value: _RecurrenceEndMode.count,
                                              child: Text(context.tr('횟수 정하기')),
                                            ),
                                          ],
                                          onChanged: (value) {
                                            if (value == null) {
                                              return;
                                            }
                                            _clearValidation();
                                            setState(() {
                                              _recurrenceEndMode = value;
                                              if (value ==
                                                      _RecurrenceEndMode
                                                          .until &&
                                                  _recurrenceUntil == null) {
                                                _recurrenceUntil =
                                                    _endDate.isBefore(
                                                      _startDate,
                                                    )
                                                    ? _startDate
                                                    : _endDate;
                                              }
                                              if (value ==
                                                      _RecurrenceEndMode
                                                          .count &&
                                                  _recurrenceCount == null) {
                                                _recurrenceCount = 10;
                                              }
                                            });
                                          },
                                        ),
                                  ),
                                ],
                              ),
                              if (_recurrenceEndMode ==
                                  _RecurrenceEndMode.until) ...[
                                const SizedBox(height: 8),
                                _LabeledPickerButton(
                                  label: context.tr('반복 종료일'),
                                  icon: Icons.event_busy_outlined,
                                  value: _formatDate(
                                    _recurrenceUntil ?? _endDate,
                                  ),
                                  onPressed: _pickRecurrenceUntil,
                                ),
                              ],
                              if (_recurrenceEndMode ==
                                  _RecurrenceEndMode.count) ...[
                                const SizedBox(height: 8),
                                _LabeledPickerButton(
                                  label: context.tr('반복 횟수'),
                                  icon: Icons.format_list_numbered,
                                  value: context.tr(
                                    '{count}회',
                                    args: {'count': _recurrenceCount ?? 10},
                                  ),
                                  onPressed: _pickRecurrenceCount,
                                ),
                              ],
                            ],
                            const SizedBox(height: 12),
                          ],
                          SwitchListTile(
                            value: _showDday,
                            onChanged: (value) {
                              _clearValidation();
                              setState(() => _showDday = value);
                            },
                            title: Text(context.tr('D-day 표시')),
                            subtitle: Text(
                              context.tr('달력과 일정 목록에 D-day를 함께 보여 줘요.'),
                            ),
                            contentPadding: EdgeInsets.zero,
                          ),
                          if (!_isLms &&
                              calendarEventEndsAfterStartDay(
                                allDay: _allDay,
                                startAt: DateTime(
                                  _startDate.year,
                                  _startDate.month,
                                  _startDate.day,
                                  _startTime.hour,
                                  _startTime.minute,
                                ),
                                endAt: DateTime(
                                  _endDate.year,
                                  _endDate.month,
                                  _endDate.day,
                                  _endTime.hour,
                                  _endTime.minute,
                                ),
                              ))
                            SwitchListTile(
                              key: const ValueKey('overnight-following-days'),
                              value: _showOvernightOnFollowingDays,
                              onChanged: (value) {
                                _clearValidation();
                                setState(
                                  () => _showOvernightOnFollowingDays = value,
                                );
                              },
                              title: Text(context.tr('다음 날에도 표시')),
                              subtitle: Text(
                                context.tr(
                                  '월간 캘린더와 목록에서 이 일정이 걸친 날짜마다 보여 줘요. 끄면 시작 날짜에만 보여 주고, 스케줄 보기는 바뀌지 않아요.',
                                ),
                              ),
                              contentPadding: EdgeInsets.zero,
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      DailyFieldGroup(
                        children: [
                          if (!_isLms) ...[
                            if (widget.frequentPlaces != null &&
                                widget.loadPlaceEvents != null)
                              FrequentPlacesField(
                                store: widget.frequentPlaces!,
                                loadEvents: widget.loadPlaceEvents!,
                                controller: _locationController,
                              )
                            else
                              TextField(
                                controller: _locationController,
                                onTapOutside: (_) => _dismissInput(),
                                decoration: InputDecoration(
                                  labelText: context.tr('장소'),
                                  prefixIcon: const Icon(
                                    Icons.location_on_outlined,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _urlController,
                              onTapOutside: (_) => _dismissInput(),
                              decoration: InputDecoration(
                                labelText: context.tr('URL / 링크'),
                                prefixIcon: const Icon(Icons.link_rounded),
                              ),
                              keyboardType: TextInputType.url,
                            ),
                            const SizedBox(height: 12),
                            if (!widget.templateMode) ...[
                              TextField(
                                controller: _weatherController,
                                onTapOutside: (_) => _dismissInput(),
                                decoration: InputDecoration(
                                  labelText: context.tr('날씨'),
                                  hintText: context.tr('예: 흐림'),
                                  prefixIcon: const Icon(Icons.cloud_outlined),
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],
                          ],
                          TextField(
                            controller: _memoController,
                            onTapOutside: (_) => _dismissInput(),
                            maxLines: 3,
                            decoration: InputDecoration(
                              labelText: context.tr('메모'),
                              prefixIcon: const Icon(Icons.notes_rounded),
                            ),
                          ),
                        ],
                      ),
                      if (fullScreen && _canSaveTemplate) ...[
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _quickAdding ? null : _saveAsTemplate,
                          style: FilledButton.styleFrom(
                            backgroundColor: tokens.soft,
                            foregroundColor: tokens.ink,
                            minimumSize: const Size.fromHeight(48),
                            shape: const StadiumBorder(),
                          ),
                          child: Text(context.tr('템플릿으로 저장')),
                        ),
                      ],
                      if (fullScreen) const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final dialog = fullScreen
        ? Dialog.fullscreen(
            backgroundColor: tokens.group,
            // The season picture below asks for a light status bar.
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: Theme.of(context).brightness == Brightness.dark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark,
              child: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    _DesignedEditorBar(
                      title: title,
                      onCancel: _quickAdding
                          ? null
                          : () =>
                                closeEditor(context, hasChanges: _hasChanges()),
                      onSave: _quickAdding ? null : _submit,
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: form,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        : AlertDialog(
            backgroundColor: tokens?.group ?? DailyUi.pageBackground(context),
            surfaceTintColor: Colors.transparent,
            shape: DailyUi.popupShape(context),
            insetPadding: EdgeInsets.symmetric(
              horizontal: DailyUi.isDesktop
                  ? 40
                  : androidTablet
                  ? 28
                  : 14,
              vertical: DailyUi.isDesktop ? 32 : 18,
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
            title: Row(
              children: [
                const DailySettingsIcon(icon: Icons.event_note_outlined),
                const SizedBox(width: 10),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0,
                  ),
                ),
              ],
            ),
            content: form,
            actions: [
              // One row: AlertDialog stacks actions vertically once they overflow,
              // which wasted the bottom of the editor on phones.
              Row(
                children: [
                  // The template button takes the leftover width and shortens its
                  // label first; cancel and save keep their full size.
                  Expanded(
                    child: _canSaveTemplate
                        ? Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton.icon(
                              onPressed: _quickAdding ? null : _saveAsTemplate,
                              icon: const Icon(
                                Icons.bookmark_add_outlined,
                                size: 19,
                              ),
                              label: Text(
                                context.tr('템플릿으로 저장'),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                              ),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _quickAdding
                        ? null
                        : () => closeEditor(context, hasChanges: _hasChanges()),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(context.tr('취소')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _quickAdding ? null : _submit,
                    icon: const Icon(Icons.check_rounded, size: 19),
                    label: Text(context.tr('저장')),
                    style: FilledButton.styleFrom(
                      backgroundColor: DailyUi.accent(context),
                      foregroundColor: DailyUi.onAccent(context),
                      minimumSize: const Size(72, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
    // Closing while a template saves would look like a cancelled add.
    return UnsavedChangesScope(
      saving: _quickAdding,
      hasChanges: _hasChanges,
      child: dialog,
    );
  }

  List<int> _reminderOptions() {
    return normalizeReminderMinutes([0, 10, 30, 60, 1440, ..._reminders]);
  }

  void _toggleReminder(int minutes, bool selected) {
    _clearValidation();
    final values = _reminders.toSet();
    if (selected) {
      values.add(minutes);
    } else {
      values.remove(minutes);
    }
    setState(() => _reminders = normalizeReminderMinutes(values));
  }

  Future<void> _pickCustomReminder() async {
    _dismissInput();
    final picked = await _showNumberDialog(
      context: context,
      title: context.tr('알림 직접 입력'),
      label: context.tr('몇 분 전에 알릴까요?'),
      initialValue: _reminders.isEmpty ? 0 : _reminders.first,
      minValue: 0,
    );
    if (picked != null) {
      _clearValidation();
      setState(
        () => _reminders = normalizeReminderMinutes([..._reminders, picked]),
      );
    }
  }

  Future<void> _pickRecurrenceInterval() async {
    _dismissInput();
    final picked = await _showNumberDialog(
      context: context,
      title: context.tr('반복 간격'),
      label: context.tr(
        '몇 {unit}마다 반복할까요?',
        args: {'unit': _frequencyUnitLabel()},
      ),
      initialValue: _recurrenceInterval,
      minValue: 1,
      maxValue: 999,
    );
    if (picked != null) {
      _clearValidation();
      setState(() => _recurrenceInterval = picked);
    }
  }

  Future<void> _pickRecurrenceUntil() async {
    _dismissInput();
    final initial = _recurrenceUntil ?? _endDate;
    final picked = await showDatePicker(
      context: context,
      firstDate: _startDate,
      lastDate: _lastPickerDate(initial),
      initialDate: initial,
    );
    if (picked != null) {
      _clearValidation();
      setState(() {
        _recurrenceUntil = DateTime(picked.year, picked.month, picked.day);
        _recurrenceEndMode = _RecurrenceEndMode.until;
      });
    }
  }

  Future<void> _pickRecurrenceCount() async {
    _dismissInput();
    final picked = await _showNumberDialog(
      context: context,
      title: context.tr('반복 횟수'),
      label: context.tr('몇 회 반복할까요?'),
      initialValue: _recurrenceCount ?? 10,
      minValue: 1,
      maxValue: 9999,
    );
    if (picked != null) {
      _clearValidation();
      setState(() {
        _recurrenceCount = picked;
        _recurrenceCountChanged = true;
        _recurrenceEndMode = _RecurrenceEndMode.count;
      });
    }
  }

  /// Templates carry no calendar date, only how many days an event spans.
  int get _spanDays => DateTime.utc(_endDate.year, _endDate.month, _endDate.day)
      .difference(
        DateTime.utc(_startDate.year, _startDate.month, _startDate.day),
      )
      .inDays;

  void _changeSpan(int delta) {
    final next = (_spanDays + delta).clamp(0, EventTemplate.maxDaySpan);
    _clearValidation();
    setState(
      () => _endDate = DateTime(
        _startDate.year,
        _startDate.month,
        _startDate.day + next,
      ),
    );
  }

  Widget _buildTemplateSpan(BuildContext context) {
    final days = _spanDays;
    return InputDecorator(
      decoration: InputDecoration(
        labelText: context.tr('기간'),
        prefixIcon: const Icon(Icons.date_range_outlined),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              days == 0
                  ? context.tr('당일')
                  : context.tr('{count}일간', args: {'count': days + 1}),
            ),
          ),
          IconButton(
            key: const ValueKey('template-span-decrease'),
            tooltip: context.tr('하루 줄이기'),
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: days > 0 ? () => _changeSpan(-1) : null,
          ),
          IconButton(
            key: const ValueKey('template-span-increase'),
            tooltip: context.tr('하루 늘리기'),
            icon: const Icon(Icons.add_circle_outline),
            onPressed: days < EventTemplate.maxDaySpan
                ? () => _changeSpan(1)
                : null,
          ),
        ],
      ),
    );
  }

  void _setAllDay(bool value) {
    _allDay = value;
    if (value) {
      _hidesMidnightEnd =
          _endTime == const TimeOfDay(hour: 0, minute: 0) &&
          !_endHasSeconds &&
          _endDate.isAfter(_startDate);
    }
    if (_hidesMidnightEnd) {
      _endDate = DateTime(
        _endDate.year,
        _endDate.month,
        _endDate.day + (value ? -1 : 1),
      );
    }
    if (!value) _hidesMidnightEnd = false;
  }

  Future<void> _pickStartDate() async {
    _dismissInput();
    final picked = await showDatePicker(
      context: context,
      firstDate: _firstPickerDate(_startDate),
      lastDate: _lastPickerDate(_startDate),
      initialDate: _startDate,
    );
    if (picked != null) {
      _clearValidation();
      setState(() {
        _startDate = DateTime(picked.year, picked.month, picked.day);
        if (_endDate.isBefore(_startDate)) {
          _endDate = _startDate;
        }
        if (_recurrenceUntil != null &&
            _recurrenceUntil!.isBefore(_startDate)) {
          _recurrenceUntil = _startDate;
        }
      });
    }
  }

  Future<void> _pickEndDate() async {
    _dismissInput();
    final initial = _endDate.isBefore(_startDate) ? _startDate : _endDate;
    final picked = await showDatePicker(
      context: context,
      firstDate: _firstPickerDate(initial),
      lastDate: _lastPickerDate(initial),
      initialDate: initial,
    );
    if (picked != null) {
      _clearValidation();
      setState(
        () => _endDate = DateTime(picked.year, picked.month, picked.day),
      );
    }
  }

  Future<void> _pickStartTime() async {
    final picked = await _showTimePicker(_startTime);
    if (picked != null) {
      _clearValidation();
      setState(() => _startTime = picked);
    }
  }

  Future<void> _pickEndTime() async {
    final picked = await _showTimePicker(_endTime);
    if (picked != null) {
      _clearValidation();
      setState(() {
        _endTime = picked;
        _endHasSeconds = false;
      });
    }
  }

  void _dismissInput() {
    final focus = FocusManager.instance.primaryFocus;
    // Unfocusing the dialog's own scope would send Esc to the page below.
    if (focus is! FocusScopeNode) focus?.unfocus();
  }

  bool get _showsQuickAdd =>
      widget.event == null &&
      !widget.templateMode &&
      widget.onQuickAdd != null &&
      widget.templates.isNotEmpty;

  bool get _canSaveTemplate =>
      widget.onSaveTemplate != null && !widget.templateMode && !_isLms;

  /// One tap creates and saves the event; the dialog closes only after the
  /// save completed, and further taps are ignored while it runs.
  Future<void> _quickAdd(EventTemplate template) async {
    if (_quickAdding) return;
    _dismissInput();
    _clearValidation();
    setState(() => _quickAdding = true);
    try {
      await widget.onQuickAdd!(template, _startDate);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _quickAdding = false);
      _showValidation(
        error is EventTemplateUnavailable
            ? context.tr(error.message)
            : context.tr('템플릿으로 일정을 추가하지 못했어요. 다시 시도해 주세요.'),
      );
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final message = context.tr(
      '\'{name}\' 일정을 추가했어요.',
      args: {'name': template.title},
    );
    closeOwnRoute(context);
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveAsTemplate() async {
    final draft = _validatedDraft();
    if (draft == null) return;
    setState(() => _quickAdding = true);
    try {
      await widget.onSaveTemplate!(draft);
    } on Object catch (error) {
      if (mounted) {
        _showValidation(
          error is EventTemplateUnavailable
              ? context.tr(error.message)
              : context.tr('템플릿을 저장하지 못했어요. 다시 시도해 주세요.'),
        );
      }
    } finally {
      if (mounted) setState(() => _quickAdding = false);
    }
  }

  void _submit() {
    final draft = _validatedDraft();
    if (draft != null) Navigator.of(context).pop(draft);
  }

  EventDraft? _validatedDraft() {
    _dismissInput();
    final category = _selectedCategory;
    if (category == null) {
      _showValidation(
        context.tr('기존 분류가 없어요. 분류를 다시 선택해 주세요.'),
        target: _ValidationTarget.category,
      );
      return null;
    }
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _showValidation(
        context.tr('제목을 입력해야 일정을 저장할 수 있어요.'),
        target: _ValidationTarget.title,
      );
      return null;
    }
    if (_endDate.isBefore(_startDate)) {
      _showValidation(
        context.tr('종료일은 시작일과 같거나 이후여야 해요.'),
        target: _ValidationTarget.date,
      );
      return null;
    }
    final startAt = _isLms
        ? widget.event!.startAt
        : _allDay
        ? _startDate
        : DateTime(
            _startDate.year,
            _startDate.month,
            _startDate.day,
            _startTime.hour,
            _startTime.minute,
          );
    final endAt = _isLms
        ? widget.event!.endAt
        : _allDay
        ? DateTime(_endDate.year, _endDate.month, _endDate.day + 1)
        : DateTime(
            _endDate.year,
            _endDate.month,
            _endDate.day,
            _endTime.hour,
            _endTime.minute,
          );
    if (!_isLms && !endAt.isAfter(startAt)) {
      _showValidation(
        context.tr('종료 시간은 시작 시간보다 늦어야 해요.'),
        target: _ValidationTarget.time,
      );
      return null;
    }
    if (_frequency != RecurrenceFrequency.none && _recurrenceInterval < 1) {
      _showValidation(
        context.tr('반복 간격은 1 이상이어야 해요.'),
        target: _ValidationTarget.recurrence,
      );
      return null;
    }
    final draft = EventDraft(
      title: title,
      memo: _memoController.text.trim().isEmpty
          ? null
          : _memoController.text.trim(),
      location: _locationController.text.trim().isEmpty
          ? null
          : _locationController.text.trim(),
      url: _urlController.text.trim().isEmpty
          ? null
          : _urlController.text.trim(),
      weather: _weatherController.text.trim().isEmpty
          ? null
          : _weatherController.text.trim(),
      startAt: startAt,
      endAt: endAt,
      allDay: _allDay,
      category: category,
      categoryChanged: widget.event == null || _categoryChanged,
      colorValue: category.colorValue,
      reminderMinutesBeforeList: _reminders,
      recurrenceCountChanged: _recurrenceCountChanged,
      recurrence: RecurrenceRule(
        anchorDay: widget.event?.recurrence.anchorDay,
        excludedDates: widget.event?.recurrence.excludedDates ?? const [],
        // Imported weekday/position conditions stay while the repeat kind is
        // unchanged; switching to another kind starts from a plain rule.
        byDay: _keepsDetails ? widget.event!.recurrence.byDay : const [],
        byMonthDay: _keepsDetails
            ? widget.event!.recurrence.byMonthDay
            : const [],
        byMonth: _keepsDetails ? widget.event!.recurrence.byMonth : const [],
        bySetPos: _keepsDetails ? widget.event!.recurrence.bySetPos : const [],
        weekStart: _keepsDetails ? widget.event!.recurrence.weekStart : null,
        rawRule: _frequency == RecurrenceFrequency.none
            ? widget.event?.recurrence.rawRule
            : null,
        frequency: _frequency,
        interval: _savedInterval,
        until: _savedUntil,
        count: _savedCount,
      ),
      showDday: _showDday,
      showOvernightOnFollowingDays: _showOvernightOnFollowingDays,
      alarmEnabled: _frequency == RecurrenceFrequency.none && _alarmEnabled,
      allDayAlarmMinutes: _allDayAlarmTime.hour * 60 + _allDayAlarmTime.minute,
      alarmMinutesBefore: _legacyAlarmMinutes,
      alarmMinutesBeforeList: _alarmMinutes,
      alarmCustomAtList: _alarmCustomTimes,
    );
    return draft;
  }

  bool get _keepsDetails =>
      widget.event != null &&
      _frequency != RecurrenceFrequency.none &&
      _frequency == widget.event!.recurrence.frequency;

  /// [target] is the field to fix; a failure no field caused has none.
  void _showValidation(String message, {_ValidationTarget? target}) {
    setState(() {
      _validationMessage = message;
      _validationTarget = target;
    });
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        message,
        Directionality.of(context),
      ),
    );
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  void _clearValidation() {
    if (_validationMessage == null && _validationTarget == null) {
      return;
    }
    setState(() {
      _validationMessage = null;
      _validationTarget = null;
    });
  }

  bool get _alarmCanBeEnabled =>
      !_alarmStateLoading &&
      (_alarmState == AlarmAuthorizationState.authorized ||
          _alarmState == AlarmAuthorizationState.notDetermined);

  String get _alarmSubtitle {
    if (_frequency != RecurrenceFrequency.none) {
      return context.tr('반복 일정에는 아직 알람을 쓸 수 없어요.');
    }
    if (_alarmStateLoading) {
      return context.tr('알람 지원 상태를 확인하고 있어요.');
    }
    final isMacOS = defaultTargetPlatform == TargetPlatform.macOS;
    return switch (_alarmState) {
      AlarmAuthorizationState.unsupported => context.tr(
        '이 기기에서는 일정 알람을 쓸 수 없어요.',
      ),
      AlarmAuthorizationState.denied => context.tr(
        '시스템 설정에서 Daily의 알람 권한을 허용해 주세요.',
      ),
      AlarmAuthorizationState.notDetermined =>
        isMacOS
            ? context.tr('켜면 알림 권한을 묻고, 시작할 때 소리로 알려요.')
            : context.tr('켜면 알람 권한을 묻고, 시작할 때 알림 대신 알람이 울려요.'),
      AlarmAuthorizationState.authorized =>
        isMacOS
            ? (_allDay || _alarmCustomTimes.isNotEmpty || !_onlyBaseAlarm
                  ? context.tr('선택한 시각에 소리로 알려요. 나중에 다시 울리게 할 수도 있어요.')
                  : context.tr('시작할 때 소리로 알려요. 나중에 다시 울리게 할 수도 있어요.'))
            : (_allDay || _alarmCustomTimes.isNotEmpty || !_onlyBaseAlarm
                  ? context.tr('선택한 시각에 시스템 알람이 울려요.')
                  : context.tr('시작할 때 알림 대신 알람이 울려요.')),
    };
  }

  Future<void> _loadAlarmState() async {
    final state = await widget.alarmService.authorizationState();
    if (!mounted) {
      return;
    }
    setState(() {
      _alarmState = state;
      _alarmStateLoading = false;
    });
  }

  Future<void> _toggleAlarm(bool enabled) async {
    var state = _alarmState;
    if (enabled && state == AlarmAuthorizationState.notDetermined) {
      state = await widget.alarmService.requestAuthorization(
        openSettings: true,
      );
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _alarmState = state;
      _alarmEnabled = enabled && state == AlarmAuthorizationState.authorized;
    });
  }

  /// Relative alarms follow the edited start; only a custom time is absolute.
  DateTime get _alarmBaseTime => _allDay
      ? DateTime(
          _startDate.year,
          _startDate.month,
          _startDate.day,
          _allDayAlarmTime.hour,
          _allDayAlarmTime.minute,
        )
      : DateTime(
          _startDate.year,
          _startDate.month,
          _startDate.day,
          _startTime.hour,
          _startTime.minute,
        );

  bool get _onlyBaseAlarm =>
      _alarmMinutes.length == 1 && _alarmMinutes.first == 0;

  /// Every selected fire time, earliest first.
  List<DateTime> get _alarmFireTimes => alarmFireTimesOf(
    resolveAlarmTriggers(
      base: _alarmBaseTime,
      minutesBefore: _legacyAlarmMinutes,
      customAt: null,
      minutesList: _alarmMinutes,
      customList: _alarmCustomTimes,
    ),
    _alarmBaseTime,
  );

  int get _alarmTriggerCount => _alarmMinutes.length + _alarmCustomTimes.length;

  /// Toggles one "N minutes before" trigger like the reminder chips. The last
  /// remaining trigger stays: turn the alarm switch off to remove all.
  void _toggleAlarmMinutes(int minutes, bool selected) {
    if (!selected && _alarmTriggerCount <= 1) return;
    setState(() {
      _alarmMinutes = normalizeReminderMinutes(
        selected
            ? [..._alarmMinutes, minutes]
            : _alarmMinutes.where((value) => value != minutes),
      );
    });
  }

  void _removeAlarmCustomAt(DateTime value) {
    if (_alarmTriggerCount <= 1) return;
    setState(() {
      _alarmCustomTimes = _alarmCustomTimes
          .where((time) => !time.isAtSameMomentAs(value))
          .toList(growable: false);
    });
  }

  Widget _buildAlarmTimeSelector(BuildContext context) {
    final options = normalizeReminderMinutes([
      0,
      10,
      30,
      60,
      1440,
      ..._alarmMinutes,
    ]);
    final fireTimes = _alarmFireTimes;
    final now = DateTime.now();
    final passed = fireTimes.where((time) => !time.isAfter(now)).length;
    final canRemove = _alarmTriggerCount > 1;
    return InputDecorator(
      decoration: InputDecoration(
        labelText: context.tr('알람 시각'),
        prefixIcon: const Icon(Icons.alarm_on_outlined),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final minutes in options)
                FilterChip(
                  label: Text(eventReminderLabel(context, minutes)),
                  selected: _alarmMinutes.contains(minutes),
                  onSelected: (selected) =>
                      _toggleAlarmMinutes(minutes, selected),
                ),
              IconButton.outlined(
                tooltip: context.tr('알람 직접 입력'),
                onPressed: _pickAlarmMinutesBefore,
                icon: const Icon(Icons.edit_outlined),
              ),
              for (final custom in _alarmCustomTimes)
                InputChip(
                  label: Text(_formatAlarmDateTime(custom)),
                  selected: true,
                  showCheckmark: false,
                  onDeleted: canRemove
                      ? () => _removeAlarmCustomAt(custom)
                      : null,
                ),
              ActionChip(
                avatar: const Icon(Icons.add),
                label: Text(context.tr('날짜·시각 지정')),
                onPressed: _pickAlarmCustomAt,
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final time in fireTimes)
            Text(
              _formatAlarmDateTime(time),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          if (_alarmCustomTimes.isNotEmpty)
            Text(
              context.tr('일정 시각을 바꿔도 정한 알람 시각은 그대로예요.'),
              style: Theme.of(context).textTheme.labelSmall,
            ),
          if (passed > 0)
            Text(
              passed == fireTimes.length
                  ? context.tr('지난 시각이라 알람이 울리지 않아요.')
                  : context.tr('지난 시각의 알람은 울리지 않아요.'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
        ],
      ),
    );
  }

  String _formatAlarmDateTime(DateTime value) {
    final date = DateFormat.yMMMd(
      Localizations.localeOf(context).toLanguageTag(),
    ).format(value);
    return '$date ${_formatTime(TimeOfDay.fromDateTime(value))}';
  }

  Future<void> _pickAlarmMinutesBefore() async {
    _dismissInput();
    final picked = await _showNumberDialog(
      context: context,
      title: context.tr('알람 직접 입력'),
      label: context.tr('몇 분 전에 울릴까요?'),
      initialValue: _alarmMinutes.isEmpty ? 0 : _alarmMinutes.last,
      minValue: 0,
    );
    if (picked != null && mounted) {
      setState(() {
        _alarmMinutes = normalizeReminderMinutes([..._alarmMinutes, picked]);
      });
    }
  }

  /// The timetable's range, widened so a stored date outside it still opens.
  DateTime _firstPickerDate(DateTime initial) {
    final first = DateTime(1900);
    return initial.isBefore(first) ? initial : first;
  }

  DateTime _lastPickerDate(DateTime initial) {
    final last = DateTime(2100);
    return initial.isAfter(last) ? initial : last;
  }

  Future<void> _pickAlarmCustomAt() async {
    _dismissInput();
    final initial = _alarmFireTimes.first;
    final date = await showDatePicker(
      context: context,
      firstDate: _firstPickerDate(initial),
      lastDate: _lastPickerDate(initial),
      initialDate: initial,
    );
    if (date == null || !mounted) return;
    final time = await _showTimePicker(TimeOfDay.fromDateTime(initial));
    if (time == null || !mounted) return;
    setState(
      () => _alarmCustomTimes = normalizeAlarmCustomTimes([
        ..._alarmCustomTimes,
        DateTime(date.year, date.month, date.day, time.hour, time.minute),
      ]),
    );
  }

  Future<void> _pickAllDayAlarmTime() async {
    final picked = await _showTimePicker(_allDayAlarmTime);
    if (picked != null) {
      setState(() => _allDayAlarmTime = picked);
    }
  }

  /// The localizations that honor the app's 12-hour setting, or null when
  /// the inherited ones already do.
  MaterialLocalizations? _twelveHourLocalizations(BuildContext context) =>
      widget.use24HourTime
      ? null
      : twelveHourMaterialLocalizations(Localizations.localeOf(context));

  String _formatTime(TimeOfDay time) =>
      (_twelveHourLocalizations(context) ?? MaterialLocalizations.of(context))
          .formatTimeOfDay(time, alwaysUse24HourFormat: widget.use24HourTime);

  Future<TimeOfDay?> _showTimePicker(TimeOfDay initialTime) {
    _dismissInput();
    return showTimePicker(
      context: context,
      initialTime: initialTime,
      builder: (pickerContext, child) {
        final twelveHour = _twelveHourLocalizations(pickerContext);
        final picker = MediaQuery(
          data: MediaQuery.of(pickerContext).copyWith(
            textScaler: TextScaler.noScaling,
            alwaysUse24HourFormat: widget.use24HourTime,
          ),
          child: child!,
        );
        return twelveHour == null
            ? picker
            : Localizations.override(
                context: pickerContext,
                delegates: [FixedMaterialLocalizationsDelegate(twelveHour)],
                child: picker,
              );
      },
    );
  }

  EventCategory? _resolveCategory(EventCategory category) {
    final exact = _usableCategories
        .where((candidate) => candidate.id == category.id)
        .firstOrNull;
    if (exact != null) return exact;
    // Older SQLite rows store labels and reconstruct their IDs from the label.
    // Only a unique, exact legacy representation is accepted, never a guess.
    final legacy = _usableCategories
        .where(
          (candidate) =>
              candidate.label == category.label &&
              EventCategory.fromStored(candidate.label).id == category.id,
        )
        .toList();
    return legacy.length == 1 ? legacy.single : null;
  }

  EventCategory? get _selectedCategory =>
      _category == null ? null : _resolveCategory(_category!);

  /// The holiday category is locked to holidays, so no event is put into it.
  List<EventCategory> get _usableCategories {
    final categories = (widget.loadCategories?.call() ?? widget.categories)
        .where((category) => !category.locked)
        .toList();
    return categories.isEmpty ? const [EventCategory.basic] : categories;
  }

  String _formatDate(DateTime date) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    // The redesigned fields are half a card wide: the present year is left out.
    final short =
        DailyDesignTokens.of(context) != null &&
        date.year == DateTime.now().year;
    return (short ? DateFormat.MMMEd(locale) : DateFormat.yMMMMd(locale))
        .format(date);
  }

  String _frequencyUnitLabel() => frequencyUnitLabel(context.l10n, _frequency);
}

String eventReminderLabel(BuildContext context, int minutes) {
  if (minutes == 0) {
    return context.tr('시작할 때');
  }
  if (minutes < 60) {
    return context.tr('{count}분 전', args: {'count': minutes});
  }
  if (minutes % 1440 == 0) {
    return context.tr('{count}일 전', args: {'count': minutes ~/ 1440});
  }
  if (minutes % 60 == 0) {
    return context.tr('{count}시간 전', args: {'count': minutes ~/ 60});
  }
  return context.tr('{count}분 전', args: {'count': minutes});
}

/// How often the event repeats, such as "2주마다".
String eventIntervalLabel(
  BuildContext context,
  RecurrenceFrequency frequency,
  int interval,
) {
  final key = switch (frequency) {
    RecurrenceFrequency.daily => '{count}일마다',
    RecurrenceFrequency.weekly => '{count}주마다',
    RecurrenceFrequency.monthly => '{count}개월마다',
    RecurrenceFrequency.yearly => '{count}년마다',
    RecurrenceFrequency.none => '{count}번마다',
  };
  return context.tr(key, args: {'count': interval});
}

String eventFrequencyLabel(
  BuildContext context,
  RecurrenceFrequency frequency, [
  int interval = 1,
]) {
  if (interval > 1 && frequency != RecurrenceFrequency.none) {
    return eventIntervalLabel(context, frequency, interval);
  }
  return switch (frequency) {
    RecurrenceFrequency.none => context.tr('반복 없음'),
    RecurrenceFrequency.daily => context.tr('매일'),
    RecurrenceFrequency.weekly => context.tr('매주'),
    RecurrenceFrequency.monthly => context.tr('매월'),
    RecurrenceFrequency.yearly => context.tr('매년'),
  };
}

/// Cancel, title and save across the top of the full-screen editor.
class _DesignedEditorBar extends StatelessWidget {
  const _DesignedEditorBar({
    required this.title,
    required this.onCancel,
    required this.onSave,
  });

  final String title;
  final VoidCallback? onCancel;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final ink = DailyDesignTokens.of(context)!.ink;
    final style = TextButton.styleFrom(
      foregroundColor: ink,
      minimumSize: const Size(64, 48),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Row(
        children: [
          TextButton(
            onPressed: onCancel,
            style: style,
            child: Text(
              context.tr('취소'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w400),
            ),
          ),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          TextButton(
            onPressed: onSave,
            style: style,
            child: Text(
              context.tr('저장'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _DialogValidationMessage extends StatelessWidget {
  const _DialogValidationMessage({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colorScheme.error.withValues(alpha: 0.28)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline,
              color: colorScheme.onErrorContainer,
              size: 20,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onErrorContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LabeledPickerButton extends StatelessWidget {
  const _LabeledPickerButton({
    required this.label,
    required this.icon,
    required this.value,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final String value;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 4),
        SizedBox(
          width: double.infinity,
          child: FilledButton.tonalIcon(
            onPressed: onPressed,
            icon: Icon(
              icon,
              size: 18,
              color: DailyUi.primaryForeground(context),
            ),
            label: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
            style: FilledButton.styleFrom(
              backgroundColor:
                  DailyDesignTokens.of(context)?.field ??
                  DailyUi.elevatedSurface(context),
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              minimumSize: const Size.fromHeight(43),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Future<int?> _showNumberDialog({
  required BuildContext context,
  required String title,
  required String label,
  required int initialValue,
  required int minValue,
  int? maxValue,
}) => showDialog<int>(
  context: context,
  builder: (_) => _NumberDialog(
    title: title,
    label: label,
    initialValue: initialValue,
    minValue: minValue,
    maxValue: maxValue,
  ),
);

/// Owns its controller: the field keeps rebuilding while the route animates
/// out, after showDialog has already returned the result.
class _NumberDialog extends StatefulWidget {
  const _NumberDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    required this.minValue,
    this.maxValue,
  });

  final String title;
  final String label;
  final int initialValue;
  final int minValue;

  /// A larger initial value, from before the limit or from another calendar,
  /// can be kept as it is.
  final int? maxValue;

  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  late final _controller = TextEditingController(
    text: '${widget.initialValue}',
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = int.tryParse(_controller.text.trim());
    if (value == null || value < widget.minValue) {
      setState(() {
        _errorText = widget.minValue == 0
            ? context.tr('0 이상의 숫자를 입력해 주세요.')
            : context.tr(
                '{count} 이상의 숫자를 입력해 주세요.',
                args: {'count': widget.minValue},
              );
      });
      return;
    }
    final maxValue = widget.maxValue;
    if (maxValue != null && value > maxValue && value != widget.initialValue) {
      setState(() {
        _errorText = context.tr(
          '{count} 이하의 숫자를 입력해 주세요.',
          args: {'count': maxValue},
        );
      });
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: false,
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        labelText: widget.label,
        errorText: _errorText,
      ),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr('취소')),
      ),
      FilledButton(onPressed: _submit, child: Text(context.tr('적용'))),
    ],
  );
}

/// A template that cannot be applied as-is; [message] is a translation key.
class EventTemplateUnavailable implements Exception {
  const EventTemplateUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

class _QuickAddTemplates extends StatelessWidget {
  const _QuickAddTemplates({
    required this.templates,
    required this.busy,
    required this.onSelected,
  });

  final List<EventTemplate> templates;
  final bool busy;
  final ValueChanged<EventTemplate> onSelected;

  @override
  Widget build(BuildContext context) {
    final ordered = [
      ...templates.where((t) => t.favorite),
      ...templates.where((t) => !t.favorite),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              context.tr('빠른 추가'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(width: 8),
            if (busy)
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final template in ordered)
              ActionChip(
                avatar: Icon(
                  template.favorite
                      ? Icons.star_rounded
                      : Icons.bookmark_outline_rounded,
                  size: 18,
                ),
                label: Text(template.name),
                tooltip: context.tr(
                  '{name} 바로 추가',
                  args: {'name': template.name},
                ),
                onPressed: busy ? null : () => onSelected(template),
              ),
          ],
        ),
      ],
    );
  }
}

/// Unit word for "repeat every how many {unit}?".
@visibleForTesting
String frequencyUnitLabel(
  AppLocalizations l10n,
  RecurrenceFrequency frequency,
) {
  final unit = switch (frequency) {
    RecurrenceFrequency.daily => '일',
    RecurrenceFrequency.weekly => '주',
    RecurrenceFrequency.monthly => '개월',
    RecurrenceFrequency.yearly => '년',
    RecurrenceFrequency.none => '번',
  };
  // Dedicated keys: '일' alone is the Sunday label and '일 보기' the day view.
  return l10n.languageCode == 'ko' ? unit : l10n.text('반복 간격 단위: $unit');
}
