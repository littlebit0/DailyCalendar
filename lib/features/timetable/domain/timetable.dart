import 'timetable_term.dart';

/// [exam] is only an occurrence change (see [ClassExam]), never a default mode
/// or an [TimetableClass.overrides] value.
enum LectureMode { inPerson, liveOnline, video, cancelled, exam }

String lectureModeLabel(LectureMode mode) => switch (mode) {
  LectureMode.inPerson => '대면 강의',
  LectureMode.liveOnline => '실시간 비대면 강의',
  LectureMode.video => '영상 강의',
  LectureMode.cancelled => '휴강',
  LectureMode.exam => '시험',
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

/// A user-chosen exam that replaces one class occurrence, or for a course
/// without meetings is only added. Its own date may fall in another week or
/// outside the term.
class ClassExam {
  const ClassExam({
    required this.date,
    required this.startMinute,
    required this.endMinute,
    this.classroom = '',
  });
  final String date;
  final int startMinute;
  final int endMinute;
  final String classroom;
  DateTime? get day => DateTime.tryParse(date);
  bool get isValid {
    final value = day;
    return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) &&
        value != null &&
        value.year >= 1900 &&
        value.year <= 9999 &&
        timetableDateKey(value) == date &&
        startMinute >= 0 &&
        endMinute <= 1440 &&
        startMinute < endMinute;
  }

  Map<String, Object?> toJson() => {
    'date': date,
    'startMinute': startMinute,
    'endMinute': endMinute,
    'classroom': classroom,
  };
  factory ClassExam.fromJson(Map<String, dynamic> json) => ClassExam(
    date: json['date'] as String,
    startMinute: json['startMinute'] as int,
    endMinute: json['endMinute'] as int,
    classroom: json['classroom'] as String? ?? '',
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
    Map<String, ClassExam>? exams,
  }) : meetings = List.unmodifiable(meetings),
       overrides = Map.unmodifiable(overrides),
       exams = Map.unmodifiable(exams ?? const {}),
       examsRecorded = exams != null;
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

  /// Keyed like [overrides] for the occurrence an exam replaces, or by
  /// any other key starting with `/` for an exam that replaces nothing.
  final Map<String, ClassExam> exams;

  /// Whether this record was written by a client that knows exams, even when
  /// it holds none: a sync merge keeps the other side's exams otherwise.
  final bool examsRecorded;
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
      defaultMode != LectureMode.cancelled &&
      defaultMode != LectureMode.exam &&
      !overrides.values.contains(LectureMode.exam) &&
      exams.entries.every(
        (e) =>
            e.value.isValid &&
            (e.key.startsWith('/')
                ? e.key.length > 1
                : occurrenceOverridesForMeetings(meetings, {
                    e.key: LectureMode.exam,
                  }).isNotEmpty),
      );

  /// A school course whose source publishes no weekday or time. It has no
  /// meetings, so it is listed apart from the weekly grid. Manual classes
  /// always need a time.
  bool get isUntimedSourceCourse =>
      meetings.isEmpty && sourceType == 'universityDataset' && sourceId != null;
  String overrideKey(ClassMeeting meeting, DateTime date) =>
      '${meeting.id}/${timetableDateKey(date)}';
  LectureMode modeOn(ClassMeeting meeting, DateTime date) {
    final key = overrideKey(meeting, date);
    return exams.containsKey(key)
        ? LectureMode.exam
        : overrides[key] ?? defaultMode;
  }

  /// Sets the plain mode of one occurrence, ending an exam that replaced it.
  TimetableClass withOverride(
    ClassMeeting meeting,
    DateTime date,
    LectureMode? mode,
  ) {
    final next = {...overrides};
    final key = overrideKey(meeting, date);
    if (mode == null) {
      next.remove(key);
    } else {
      next[key] = mode;
    }
    return TimetableClass.fromJson({
      ...toJson(),
      'overrides': next.map((k, v) => MapEntry(k, v.name)),
      if (exams.containsKey(key)) 'exams': _examsJson({...exams}..remove(key)),
    });
  }

  /// Replaces the occurrence [key] by [exam] (null restores it), or for a
  /// key starting with `/` sets or removes an exam that replaces nothing.
  TimetableClass withExam(String key, ClassExam? exam) {
    final next = {...exams}..remove(key);
    if (exam != null) next[key] = exam;
    return TimetableClass.fromJson({
      ...toJson(),
      'overrides': ({
        ...overrides,
      }..remove(key)).map((k, v) => MapEntry(k, v.name)),
      'exams': _examsJson(next),
    });
  }

  /// The occurrence shown for exam [key] on its own date.
  ClassOccurrence examOccurrence(String key) {
    final exam = exams[key]!;
    final day = exam.day!;
    return ClassOccurrence(
      this,
      ClassMeeting(
        id: key.startsWith('/') ? '' : key.substring(0, key.lastIndexOf('/')),
        weekday: day.weekday,
        startMinute: exam.startMinute,
        endMinute: exam.endMinute,
        classroom: exam.classroom,
      ),
      day,
      LectureMode.exam,
      examKey: key,
    );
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
    // Absent until a class first has an exam, so others keep their earlier form.
    if (examsRecorded) 'exams': _examsJson(exams),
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
    exams: (json['exams'] as Map?)?.map(
      (k, v) => MapEntry(
        k as String,
        ClassExam.fromJson(Map<String, dynamic>.from(v as Map)),
      ),
    ),
  );
}

Map<String, Object?> _examsJson(Map<String, ClassExam> exams) =>
    exams.map((k, v) => MapEntry(k, v.toJson()));

/// [exams] kept for [meetings]. An exam whose replaced block was removed or
/// moved to another weekday stays as an added exam rather than being lost.
Map<String, ClassExam> examsForMeetings(
  Iterable<ClassMeeting> meetings,
  Map<String, ClassExam> exams,
) {
  final kept = <String, ClassExam>{};
  final orphans = <MapEntry<String, ClassExam>>[];
  for (final entry in exams.entries) {
    if (entry.key.startsWith('/') ||
        occurrenceOverridesForMeetings(meetings, {
          entry.key: LectureMode.exam,
        }).isNotEmpty) {
      kept[entry.key] = entry.value;
    } else {
      orphans.add(entry);
    }
  }
  // The old key is unique, so each orphan keeps its own entry.
  for (final entry in orphans) {
    var key = '/${entry.key}';
    for (var n = 2; kept.containsKey(key); n++) {
      key = '/${entry.key}#$n';
    }
    kept[key] = entry.value;
  }
  return kept;
}

class ClassOccurrence {
  const ClassOccurrence(
    this.course,
    this.meeting,
    this.date,
    this.mode, {
    this.examKey,
  });
  final TimetableClass course;
  final ClassMeeting meeting;
  final DateTime date;
  final LectureMode mode;

  /// The [TimetableClass.exams] key of an exam occurrence.
  final String? examKey;
  String get id => examKey != null
      ? 'timetable/${course.id}/exam/$examKey'
      : 'timetable/${course.id}/${meeting.id}/${timetableDateKey(date)}';
  DateTime get start => DateTime(
    date.year,
    date.month,
    date.day,
    meeting.startMinute ~/ 60,
    meeting.startMinute % 60,
  );
  DateTime get end => DateTime(
    date.year,
    date.month,
    date.day,
    meeting.endMinute ~/ 60,
    meeting.endMinute % 60,
  );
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
    for (final course in classes) ...[
      for (final meeting in course.meetings)
        if ((meeting.date != null ||
                periodFor == null ||
                periodFor(course)?.contains(date) == true) &&
            (course.period == null || course.period!.contains(date)) &&
            meeting.occursOn(date) &&
            // An exam replaces this occurrence and is listed on its own date.
            !course.exams.containsKey(course.overrideKey(meeting, date)) &&
            (includeUnscheduled ||
                (course.modeOn(meeting, date) != LectureMode.cancelled &&
                    course.modeOn(meeting, date) != LectureMode.video)))
          ClassOccurrence(course, meeting, date, course.modeOn(meeting, date)),
      // Exams keep their user-chosen date, even outside the term.
      for (final entry in course.exams.entries)
        if (entry.value.date == timetableDateKey(date))
          course.examOccurrence(entry.key),
    ],
];
