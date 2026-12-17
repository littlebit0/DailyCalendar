import 'timetable_term.dart';

enum LectureMode { inPerson, liveOnline, video, cancelled }

String lectureModeLabel(LectureMode mode) => switch (mode) {
  LectureMode.inPerson => '대면 강의',
  LectureMode.liveOnline => '실시간 비대면 강의',
  LectureMode.video => '영상 강의',
  LectureMode.cancelled => '휴강',
};

String timetableDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// Timetable blocks use half-hour boundaries, including the break after a class.
/// These are presentation/scheduling boundaries, not a rewrite of source times.
int timetableSlotStart(int minute) => minute ~/ 30 * 30;
int timetableSlotEnd(int minute) => (minute + 29) ~/ 30 * 30;

/// Distinct weekday/time/room rows for timetable information displays.
/// This is presentation only: dated meetings remain intact for occurrences,
/// editing, overrides and sync. A different time or room retains its own row.
Iterable<ClassMeeting> timetableDisplayMeetings(
  Iterable<ClassMeeting> meetings,
) sync* {
  final seen = <(int, int, int, String)>{};
  for (final meeting in meetings) {
    if (seen.add((
      meeting.weekday,
      meeting.startMinute,
      meeting.endMinute,
      meeting.classroom,
    ))) {
      yield meeting;
    }
  }
}

class ClassMeeting {
  const ClassMeeting({
    required this.id,
    required this.weekday,
    required int startMinute,
    required int endMinute,
    this.classroom = '',
    this.date,
  }) : originalStartMinute = startMinute,
       originalEndMinute = endMinute;
  final String id;
  final int weekday;
  final int originalStartMinute;
  final int originalEndMinute;
  int get startMinute => timetableSlotStart(originalStartMinute);
  int get endMinute => timetableSlotEnd(originalEndMinute);
  final String classroom;

  /// An exact published teaching date. Null retains the weekly recurrence.
  /// Date-only text preserves the calendar date across devices and time zones.
  final String? date;
  DateTime? get teachingDate => date == null ? null : DateTime.tryParse(date!);
  bool occursOn(DateTime day) =>
      date == null ? weekday == day.weekday : date == timetableDateKey(day);
  bool get _validDate {
    if (date == null) return true;
    final value = teachingDate;
    return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date!) &&
        value != null &&
        value.year >= 1900 &&
        value.year <= 9999 &&
        timetableDateKey(value) == date &&
        value.weekday == weekday;
  }

  bool get isValid =>
      id.isNotEmpty &&
      weekday >= 1 &&
      weekday <= 7 &&
      originalStartMinute >= 0 &&
      originalEndMinute <= 1440 &&
      originalStartMinute < originalEndMinute &&
      _validDate;
  Map<String, Object?> toJson() => {
    'id': id,
    'weekday': weekday,
    'startMinute': originalStartMinute,
    'endMinute': originalEndMinute,
    'classroom': classroom,
    if (date != null) 'date': date,
  };
  factory ClassMeeting.fromJson(Map<String, dynamic> json) => ClassMeeting(
    id: json['id'] as String,
    weekday: json['weekday'] as int,
    startMinute: json['startMinute'] as int,
    endMinute: json['endMinute'] as int,
    classroom: json['classroom'] as String? ?? '',
    date: json['date'] as String?,
  );
}

class TimetableClass {
  TimetableClass({
    required this.id,
    required this.title,
    required List<ClassMeeting> meetings,
    required this.academicYear,
    required this.semester,
    this.professor = '',
    this.note = '',
    this.colorValue = 0xff2563eb,
    this.defaultMode = LectureMode.inPerson,
    this.sourceId,
    this.sourceType = 'manual',
    this.period,
    Map<String, LectureMode> overrides = const {},
  }) : meetings = List.unmodifiable(meetings),
       overrides = Map.unmodifiable(overrides);
  final String id;
  final String title;
  final List<ClassMeeting> meetings;
  final int academicYear;
  final String semester;
  final String professor;
  final String note;
  final int colorValue;
  final LectureMode defaultMode;
  final String sourceType;
  final String? sourceId;

  /// A published shorter teaching period, intersected with the saved term.
  final TimetablePeriod? period;
  // Meeting identity avoids applying one block's exception to another on the same day.
  final Map<String, LectureMode> overrides;
  bool get isValid =>
      id.isNotEmpty &&
      title.trim().isNotEmpty &&
      academicYear >= 1900 &&
      academicYear <= 9999 &&
      semester.isNotEmpty &&
      (meetings.isNotEmpty || isUntimedSourceCourse) &&
      meetings.every(
        (m) =>
            m.isValid &&
            (m.date == null ||
                period == null ||
                period!.contains(m.teachingDate!)),
      ) &&
      meetings.map((m) => m.id).toSet().length == meetings.length &&
      defaultMode != LectureMode.cancelled;

  /// A school course whose source publishes no weekday or time. It has no
  /// meetings, so it is listed apart from the weekly grid. Manual classes
  /// always need a time.
  bool get isUntimedSourceCourse =>
      meetings.isEmpty && sourceType == 'universityDataset' && sourceId != null;
  String overrideKey(ClassMeeting meeting, DateTime date) =>
      '${meeting.id}/${timetableDateKey(date)}';

  /// Meetings of this class on [date]; one class day may span several blocks.
  Iterable<ClassMeeting> meetingsOn(DateTime date) =>
      meetings.where((m) => m.occursOn(date));

  /// One mode per class day (#1277). Blocks saved apart by older versions or
  /// published sources are unified to the mode that keeps the class attended:
  /// enum order (대면 → 실시간 → 영상 → 휴강), so a stray 휴강 never hides a class.
  LectureMode modeOn(ClassMeeting meeting, DateTime date) {
    LectureMode? best;
    for (final m in {meeting, ...meetingsOn(date)}) {
      final mode = overrides[overrideKey(m, date)] ?? defaultMode;
      if (best == null || mode.index < best.index) best = mode;
    }
    return best!;
  }

  /// The day's explicit change, or null when every block uses the default.
  LectureMode? dayOverride(ClassMeeting meeting, DateTime date) =>
      {
        meeting,
        ...meetingsOn(date),
      }.any((m) => overrides.containsKey(overrideKey(m, date)))
      ? modeOn(meeting, date)
      : null;

  /// Applies [mode] to every block of the class day, keeping the per-block
  /// `meetingId/date` storage so older versions and sync read it unchanged.
  TimetableClass withOverride(
    ClassMeeting meeting,
    DateTime date,
    LectureMode? mode,
  ) {
    final next = {...overrides};
    for (final m in {meeting, ...meetingsOn(date)}) {
      final key = overrideKey(m, date);
      if (mode == null) {
        next.remove(key);
      } else {
        next[key] = mode;
      }
    }
    return TimetableClass.fromJson({
      ...toJson(),
      'overrides': next.map((k, v) => MapEntry(k, v.name)),
    });
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'meetings': meetings.map((m) => m.toJson()).toList(),
    'academicYear': academicYear,
    'semester': semester,
    'professor': professor,
    'note': note,
    'colorValue': colorValue,
    'defaultMode': defaultMode.name,
    'sourceType': sourceType,
    'sourceId': sourceId,
    if (period != null) 'period': period!.toJson(),
    'overrides': overrides.map((k, v) => MapEntry(k, v.name)),
  };
  factory TimetableClass.fromJson(Map<String, dynamic> json) => TimetableClass(
    id: json['id'] as String,
    title: json['title'] as String,
    meetings: (json['meetings'] as List)
        .map((m) => ClassMeeting.fromJson(Map<String, dynamic>.from(m as Map)))
        .toList(),
    academicYear: json['academicYear'] as int,
    semester: json['semester'] as String,
    professor: json['professor'] as String? ?? '',
    note: json['note'] as String? ?? '',
    colorValue: json['colorValue'] as int,
    defaultMode: LectureMode.values.byName(json['defaultMode'] as String),
    sourceType: json['sourceType'] as String? ?? 'manual',
    sourceId: json['sourceId'] as String?,
    period: json['period'] == null
        ? null
        : TimetablePeriod.fromJson(
            Map<String, dynamic>.from(json['period'] as Map),
          ),
    overrides: (json['overrides'] as Map? ?? {}).map(
      (k, v) => MapEntry(k as String, LectureMode.values.byName(v as String)),
    ),
  );
}

class ClassOccurrence {
  const ClassOccurrence(
    this.course,
    this.meeting,
    this.date,
    this.mode, {
    List<ClassMeeting>? meetings,
  }) : _meetings = meetings;
  final TimetableClass course;

  /// The first block; [meetings] holds every block of a merged class day.
  final ClassMeeting meeting;
  final DateTime date;
  final LectureMode mode;
  final List<ClassMeeting>? _meetings;
  List<ClassMeeting> get meetings => _meetings ?? [meeting];
  String get id =>
      'timetable/${course.id}/${meeting.id}/${timetableDateKey(date)}';
  int get startMinute =>
      meetings.map((m) => m.startMinute).reduce((a, b) => a < b ? a : b);
  int get endMinute =>
      meetings.map((m) => m.endMinute).reduce((a, b) => a > b ? a : b);

  /// Distinct rooms in block order.
  List<String> get classrooms => [
    ...{
      for (final m in meetings)
        if (m.classroom.isNotEmpty) m.classroom,
    },
  ];
  DateTime get start => DateTime(
    date.year,
    date.month,
    date.day,
    startMinute ~/ 60,
    startMinute % 60,
  );
  DateTime get end => DateTime(
    date.year,
    date.month,
    date.day,
    endMinute ~/ 60,
    endMinute % 60,
  );
}

/// One occurrence per class day for calendar surfaces (#1277): blocks of the
/// same class on the same date, adjacent or apart, become first start to last
/// end. The timetable grid keeps the separate blocks.
List<ClassOccurrence> mergeClassDays(Iterable<ClassOccurrence> occurrences) {
  final groups = <(String, String), List<ClassOccurrence>>{};
  for (final o in occurrences) {
    groups
        .putIfAbsent((o.course.id, timetableDateKey(o.date)), () => [])
        .add(o);
  }
  return [
    for (final group in groups.values)
      if (group.length == 1)
        group.single
      else
        () {
          final blocks = [for (final o in group) ...o.meetings]
            ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
          final first = group.first;
          return ClassOccurrence(
            first.course,
            blocks.first,
            first.date,
            first.mode,
            meetings: blocks,
          );
        }(),
  ];
}

/// Occurrence changes (`meetingId/yyyy-MM-dd`) that still point at a lesson date
/// of their meeting. Moving a weekly block to another weekday leaves the old
/// dates behind, and the synced document rejects them.
Map<String, LectureMode> occurrenceOverridesForMeetings(
  Iterable<ClassMeeting> meetings,
  Map<String, LectureMode> overrides,
) {
  final weekdays = {
    for (final meeting in meetings) meeting.id: meeting.weekday,
  };
  return {
    for (final entry in overrides.entries)
      if (_overrideMatches(entry.key, weekdays)) entry.key: entry.value,
  };
}

bool _overrideMatches(String key, Map<String, int> weekdays) {
  final slash = key.lastIndexOf('/');
  if (slash < 0) return false;
  final weekday = weekdays[key.substring(0, slash)];
  final date = DateTime.tryParse(key.substring(slash + 1));
  return weekday != null &&
      date != null &&
      key.substring(slash + 1) == timetableDateKey(date) &&
      weekday == date.weekday;
}

List<ClassOccurrence> classOccurrences(
  Iterable<TimetableClass> classes,
  Iterable<DateTime> days, {
  bool includeUnscheduled = false,
  TimetablePeriod? Function(TimetableClass)? periodFor,
}) => [
  for (final date in days)
    for (final course in classes)
      for (final meeting in course.meetings)
        if ((meeting.date != null ||
                periodFor == null ||
                periodFor(course)?.contains(date) == true) &&
            (course.period == null || course.period!.contains(date)) &&
            meeting.occursOn(date) &&
            (includeUnscheduled ||
                (course.modeOn(meeting, date) != LectureMode.cancelled &&
                    course.modeOn(meeting, date) != LectureMode.video)))
          ClassOccurrence(course, meeting, date, course.modeOn(meeting, date)),
];

/// Week number in [period] counted by Monday–Sunday weeks, the week holding
/// the first day being week 1. Null when [date] is outside [period].
int? timetableWeekNumber(TimetablePeriod period, DateTime date) {
  if (!period.contains(date)) return null;
  // UTC days keep the count exact across daylight-saving changes.
  int mondayIndex(DateTime d) {
    final day = DateTime.utc(d.year, d.month, d.day);
    return day.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay -
        (d.weekday - 1);
  }

  return (mondayIndex(date) - mondayIndex(period.start)) ~/ 7 + 1;
}

/// '3' for a once-a-week class or '3-2' for its second class day that week.
/// Every class day of the full Monday–Sunday week counts, including cancelled
/// ones and days before the term starts, so the order stays fixed.
String? classWeekLabel(ClassOccurrence occurrence, TimetablePeriod? period) {
  if (period == null) return null;
  final week = timetableWeekNumber(period, occurrence.date);
  if (week == null) return null;
  final date = occurrence.date;
  // One class day is one session (#1277 merges a day's blocks in calendars).
  final days = [
    for (var i = 0; i < 7; i++)
      if (occurrence.course
          .meetingsOn(
            DateTime(date.year, date.month, date.day - date.weekday + 1 + i),
          )
          .isNotEmpty)
        i,
  ];
  if (days.length < 2) return '$week';
  return '$week-${days.indexOf(date.weekday - 1) + 1}';
}
