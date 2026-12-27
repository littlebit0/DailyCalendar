import 'dart:convert';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart' show StringCharacters;

import '../../../core/sync/sync_version.dart';
import '../../../core/sync/synced_document.dart';
import '../domain/timetable.dart';
import '../domain/timetable_term.dart';

/// A persisted LWW register. Null is a deletion, not an absent record.
class TimetableSyncValue {
  TimetableSyncValue(Object? value, DateTime? changedAt, this.deviceId)
    : value = _freeze(value),
      changedAt = changedAt?.toUtc() {
    if (changedAt != null && deviceId.isEmpty) {
      throw const FormatException('Missing timetable writer');
    }
  }

  final Object? value;
  final DateTime? changedAt;
  final String deviceId;

  int compareTo(TimetableSyncValue other) {
    if (changedAt == null && other.changedAt != null) return -1;
    if (changedAt != null && other.changedAt == null) return 1;
    final time = (changedAt?.microsecondsSinceEpoch ?? 0).compareTo(
      other.changedAt?.microsecondsSinceEpoch ?? 0,
    );
    if (time != 0) return time;
    final deletion = (value == null ? 1 : 0).compareTo(
      other.value == null ? 1 : 0,
    );
    if (deletion != 0) return deletion;
    final writer = deviceId.compareTo(other.deviceId);
    if (writer != 0) return writer;
    return canonicalSyncJson(value).compareTo(canonicalSyncJson(other.value));
  }

  Map<String, Object?> toJson() => {
    'value': value,
    'changedAt': changedAt?.toIso8601String(),
    'deviceId': deviceId,
  };

  factory TimetableSyncValue.fromJson(Map<String, dynamic> json) {
    if (!json.containsKey('value') ||
        !json.containsKey('changedAt') ||
        json['deviceId'] is! String) {
      throw const FormatException('Invalid timetable register');
    }
    final raw = json['changedAt'];
    DateTime? date;
    if (raw != null) {
      if (raw is! String ||
          !RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(raw) ||
          (date = DateTime.tryParse(raw)) == null) {
        throw const FormatException('Invalid timetable revision');
      }
    }
    return TimetableSyncValue(json['value'], date, json['deviceId'] as String);
  }
}

String timetableCourseSyncKey(TimetableClass course) => course.sourceId == null
    ? 'manual/${course.id}'
    : 'source/${jsonEncode([course.academicYear, course.semester, course.sourceId])}';

String timetableTermSyncKey(int year, String semester) =>
    jsonEncode([year, semester]);

/// One exam of a course, by `timetableCourseSyncKey` and its key in
/// [TimetableClass.exams].
String timetableExamSyncKey(String courseKey, String examKey) =>
    jsonEncode([courseKey, examKey]);

Map<String, Object?> _courseValue(TimetableClass course) => {
  // Exams are their own register (see [TimetableSyncDocument.courseExams]).
  ...course.toJson()..remove('exams'),
  // Dataset imports on two devices have unrelated editor UUIDs. Their shared
  // record uses a stable ID, while each existing local editor ID is retained.
  if (course.sourceId != null) 'id': timetableCourseSyncKey(course),
};

bool _isDatasetCourse(TimetableSyncValue record) =>
    (record.value as Map)['sourceId'] != null &&
    (record.value as Map)['sourceType'] == 'universityDataset';

(int, int, int) _slot(ClassMeeting meeting) =>
    (meeting.weekday, meeting.originalStartMinute, meeting.originalEndMinute);

/// Moves the exams that replace a class day of [weekly] to the block of
/// [merged] taught on that date, when [merged] took published dates and so
/// other block IDs. The moved record and the removal of the old one are just
/// later than the exam, so both win on every device. A device that still has
/// the weekly days removes the exam under its old key; that removal is later
/// than the moved record, which tells it from the one written by the move.
/// An exam from before sync kept revisions has no time and gets none: among
/// records without one a removal wins, and every real edit is later.
void _moveReplacedDays(
  Map<String, TimetableSyncValue> exams,
  String courseKey, {
  required TimetableSyncValue weekly,
  required TimetableSyncValue merged,
}) {
  List<ClassMeeting> read(TimetableSyncValue record) => TimetableClass.fromJson(
    Map<String, dynamic>.from(record.value as Map),
  ).meetings;
  final from = read(weekly), to = read(merged);
  if (from.any((meeting) => meeting.date != null) ||
      to.every((meeting) => meeting.date == null)) {
    return;
  }
  for (final entry in exams.entries.toList()) {
    final (course, exam) = _readExamKey(entry.key);
    final changedAt = entry.value.changedAt;
    // An exam that replaces no class day has no block to move with.
    if (course != courseKey || exam.startsWith('/')) continue;
    final slash = exam.lastIndexOf('/');
    final id = exam.substring(0, slash);
    final day = DateTime.parse(exam.substring(slash + 1));
    final old = from.where((meeting) => meeting.id == id).firstOrNull;
    final taught = to.where((meeting) => meeting.occursOn(day));
    if (old == null || taught.any((meeting) => meeting.id == id)) continue;
    final block = taught
        .where((meeting) => _slot(meeting) == _slot(old))
        .firstOrNull;
    if (block == null) continue;
    final key = timetableExamSyncKey(
      courseKey,
      '${block.id}/${exam.substring(slash + 1)}',
    );
    final moved = exams[key];
    if (entry.value.value == null) {
      // Only a move writes a removal without a time.
      if (changedAt == null) continue;
      if (moved?.changedAt == null || changedAt.isAfter(moved!.changedAt!)) {
        exams[key] = _winner(moved, entry.value)!;
      }
      continue;
    }
    TimetableSyncValue later(Object? value) => TimetableSyncValue(
      value,
      changedAt?.add(const Duration(microseconds: 1)),
      entry.value.deviceId,
    );
    exams[key] = _winner(moved, later(entry.value.value))!;
    exams[entry.key] = later(null);
  }
}

/// [winner] with the times, dates and period it lacks taken from [other]'s
/// data of the same school course. The editor can neither clear the times nor
/// change the period, so a missing one was never the user's choice. Times that
/// differ from [other]'s are kept: the user may have entered them.
TimetableSyncValue _withPublishedSchedule(
  TimetableSyncValue winner,
  TimetableSyncValue other,
) {
  TimetableClass read(TimetableSyncValue record) =>
      TimetableClass.fromJson(Map<String, dynamic>.from(record.value as Map));
  final course = read(winner), source = read(other);
  var meetings = course.meetings;
  var overrides = course.overrides;
  if (meetings.isEmpty) {
    meetings = source.meetings;
    overrides = source.overrides;
  } else if (meetings.every((meeting) => meeting.date == null) &&
      source.meetings.any((meeting) => meeting.date != null) &&
      setEquals(
        meetings.map(_slot).toSet(),
        source.meetings.map(_slot).toSet(),
      )) {
    final weekly = {for (final meeting in meetings) _slot(meeting): meeting};
    meetings = [
      for (final meeting in source.meetings)
        ClassMeeting.fromJson({
          ...meeting.toJson(),
          // The editor can clear the classroom, so an empty one is kept too.
          'classroom': weekly[_slot(meeting)]!.classroom,
        }),
    ];
    // A change of one class day moves to the block taught on that date. The
    // later course decides: a day it does not list was set back to normal.
    overrides = {
      for (final meeting in meetings)
        for (final entry in course.overrides.entries)
          if (entry.key.startsWith('${weekly[_slot(meeting)]!.id}/') &&
              meeting.occursOn(
                DateTime.parse(
                  entry.key.substring(entry.key.lastIndexOf('/') + 1),
                ),
              ))
            '${meeting.id}/${entry.key.substring(entry.key.lastIndexOf('/') + 1)}':
                entry.value,
    };
  }
  final period = course.period ?? source.period;
  if (identical(meetings, course.meetings) && period == course.period) {
    return winner;
  }
  Map<String, Object?> value(TimetablePeriod? period) => {
    ...Map<String, Object?>.from(winner.value as Map),
    'meetings': [for (final meeting in meetings) meeting.toJson()],
    'overrides': overrides.map((key, mode) => MapEntry(key, mode.name)),
    if (period != null) 'period': period.toJson(),
  };
  for (final filled in [
    value(period),
    // Dates outside the other data's period: keep the dates without it.
    if (period != course.period) value(course.period),
  ]) {
    if (TimetableClass.fromJson(filled).isValid) {
      return TimetableSyncValue(filled, winner.changedAt, winner.deviceId);
    }
  }
  return winner;
}

/// A separate Drive document, never projected into ordinary event sync.
class TimetableSyncDocument implements SyncedDocument {
  const TimetableSyncDocument()
    : courses = const {},
      termNames = const {},
      termPeriods = const {},
      courseExams = const {},
      examResets = const {},
      activeTerm = null,
      _minimumSchemaVersion = 1;

  TimetableSyncDocument.records({
    Map<String, TimetableSyncValue> courses = const {},
    Map<String, TimetableSyncValue> termNames = const {},
    Map<String, TimetableSyncValue> termPeriods = const {},
    Map<String, TimetableSyncValue> courseExams = const {},
    Map<String, TimetableSyncValue> examResets = const {},
    this.activeTerm,
    int schemaVersion = 1,
  }) : _minimumSchemaVersion = schemaVersion,
       courses = Map.unmodifiable(courses),
       termNames = Map.unmodifiable(termNames),
       termPeriods = Map.unmodifiable(termPeriods),
       courseExams = Map.unmodifiable(courseExams),
       examResets = Map.unmodifiable(examResets) {
    _validate();
  }

  final int _minimumSchemaVersion;

  // Older clients reject version 2 rather than silently repeating dated classes
  // every week or uploading a copy that dropped their date constraints, and
  // version 3 rather than showing a replaced class and dropping its exam.
  // Removals and resets alone do not need version 3: an older client that
  // drops them on rewrite only loses protection against a stale exam, which
  // the devices that wrote them restore on their next merge.
  int get schemaVersion =>
      _minimumSchemaVersion == 3 ||
          courseExams.values.any((record) => record.value != null)
      ? 3
      : _minimumSchemaVersion == 2 ||
            courses.values.any(
              (record) =>
                  record.value is Map &&
                  ((record.value as Map)['period'] != null ||
                      ((record.value as Map)['meetings'] as List).isEmpty ||
                      ((record.value as Map)['meetings'] as List).any(
                        (meeting) => (meeting as Map)['date'] != null,
                      )),
            )
      ? 2
      : 1;

  final Map<String, TimetableSyncValue> courses;
  final Map<String, TimetableSyncValue> termNames;
  final Map<String, TimetableSyncValue> termPeriods;

  /// Each exam (`timetableExamSyncKey`) is its own register, apart from the
  /// course record, and null once removed. So an edit of the class by a
  /// device that did not know an exam neither removes nor outdates it, and
  /// two devices changing different exams of one class keep both changes.
  final Map<String, TimetableSyncValue> courseExams;

  /// When each course (`timetableCourseSyncKey`) was last deleted or added
  /// back. Exams written before then belong to the earlier class and stay
  /// out, even those that reach this document later from another device.
  final Map<String, TimetableSyncValue> examResets;
  // Kept only to round-trip and merge older documents. The current selection
  // belongs to each device and must not read or modify this legacy register.
  final TimetableSyncValue? activeTerm;

  @override
  bool get isEmpty =>
      courses.isEmpty &&
      termNames.isEmpty &&
      termPeriods.isEmpty &&
      courseExams.isEmpty &&
      examResets.isEmpty &&
      activeTerm == null;

  factory TimetableSyncDocument.fromJson(Map<String, dynamic> json) {
    final version = json['schemaVersion'];
    if (version != 1 && version != 2 && version != 3) {
      throw const FormatException('Unsupported timetable sync version');
    }
    Map<String, TimetableSyncValue> read(String key) =>
        Map<String, dynamic>.from(json[key] as Map).map(
          (key, value) => MapEntry(
            key,
            TimetableSyncValue.fromJson(
              Map<String, dynamic>.from(value as Map),
            ),
          ),
        );
    final courses = read('courses');
    final courseExams = <String, TimetableSyncValue>{};
    final examResets = json.containsKey('examResets')
        ? read('examResets')
        : <String, TimetableSyncValue>{};
    // Earlier builds of version 3 kept one record of all exams of a course, in
    // the course record or under the course key. It held every exam as of its
    // time, so it becomes a reset then plus a record of each exam it held.
    void whole(String courseKey, TimetableSyncValue record, Object? exams) {
      final reset = TimetableSyncValue(null, record.changedAt, record.deviceId);
      examResets[courseKey] = _winner(examResets[courseKey], reset)!;
      if (exams is! Map) return;
      for (final exam in exams.entries) {
        final key = timetableExamSyncKey(courseKey, exam.key as String);
        courseExams[key] = _winner(
          courseExams[key],
          TimetableSyncValue(exam.value, record.changedAt, record.deviceId),
        )!;
      }
    }

    if (json.containsKey('courseExams')) {
      for (final entry in read('courseExams').entries) {
        if (entry.key.startsWith('[')) {
          courseExams[entry.key] = _winner(
            courseExams[entry.key],
            entry.value,
          )!;
        } else {
          whole(entry.key, entry.value, entry.value.value);
        }
      }
    }
    for (final entry in courses.entries.toList()) {
      final value = entry.value.value;
      if (value is! Map || !value.containsKey('exams')) continue;
      courses[entry.key] = TimetableSyncValue(
        {...value}..remove('exams'),
        entry.value.changedAt,
        entry.value.deviceId,
      );
      whole(entry.key, entry.value, value['exams']);
    }
    final document = TimetableSyncDocument.records(
      schemaVersion: version as int,
      courses: courses,
      termNames: read('termNames'),
      termPeriods: json.containsKey('termPeriods') ? read('termPeriods') : {},
      courseExams: courseExams,
      examResets: examResets,
      activeTerm: json['activeTerm'] == null
          ? null
          : TimetableSyncValue.fromJson(
              Map<String, dynamic>.from(json['activeTerm'] as Map),
            ),
    );
    if (version == 1 &&
        document.courses.values.any(
          (record) =>
              record.value is Map &&
              (((record.value as Map)['meetings'] as List).isEmpty ||
                  ((record.value as Map)['meetings'] as List).any(
                    (meeting) => (meeting as Map)['date'] != null,
                  )),
        )) {
      throw const FormatException(
        'Dated or untimed classes require timetable sync version 2',
      );
    }
    if (version != 3 &&
        document.courseExams.values.any((record) => record.value != null)) {
      throw const FormatException('Exams require timetable sync version 3');
    }
    return document;
  }

  factory TimetableSyncDocument.legacy({
    required List<TimetableClass> courses,
    required Map<int, Map<String, String>> termNames,
    Map<int, Map<String, TimetablePeriod>> termPeriods = const {},
    required int activeYear,
    required String activeSemester,
  }) => TimetableSyncDocument.records(
    courses: {
      for (final course in courses)
        timetableCourseSyncKey(course): TimetableSyncValue(
          _courseValue(course),
          null,
          '',
        ),
    },
    termNames: {
      for (final year in termNames.entries)
        for (final name in year.value.entries)
          timetableTermSyncKey(year.key, name.key): TimetableSyncValue(
            name.value,
            null,
            '',
          ),
    },
    termPeriods: {
      for (final year in termPeriods.entries)
        for (final period in year.value.entries)
          timetableTermSyncKey(year.key, period.key): TimetableSyncValue(
            period.value.toJson(),
            null,
            '',
          ),
    },
    courseExams: {
      for (final course in courses)
        for (final exam in course.exams.entries)
          timetableExamSyncKey(timetableCourseSyncKey(course), exam.key):
              TimetableSyncValue(exam.value.toJson(), null, ''),
    },
    activeTerm: TimetableSyncValue(
      {'academicYear': activeYear, 'semester': activeSemester},
      null,
      '',
    ),
  );

  @override
  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'courses': courses.map((key, value) => MapEntry(key, value.toJson())),
    'termNames': termNames.map((key, value) => MapEntry(key, value.toJson())),
    'termPeriods': termPeriods.map(
      (key, value) => MapEntry(key, value.toJson()),
    ),
    // Absent when empty, so documents without exams keep their earlier form.
    if (courseExams.isNotEmpty)
      'courseExams': courseExams.map(
        (key, value) => MapEntry(key, value.toJson()),
      ),
    if (examResets.isNotEmpty)
      'examResets': examResets.map(
        (key, value) => MapEntry(key, value.toJson()),
      ),
    'activeTerm': activeTerm?.toJson(),
  };

  @override
  bool sameAs(TimetableSyncDocument other) =>
      canonicalSyncJson(toJson()) == canonicalSyncJson(other.toJson());

  @override
  TimetableSyncDocument merge(TimetableSyncDocument other) {
    final mergedCourses = _mergeValues(courses, other.courses);
    final mergedExams = _mergeValues(courseExams, other.courseExams);
    for (final key in mergedCourses.keys) {
      final ours = courses[key], theirs = other.courses[key];
      final winner = mergedCourses[key]!;
      if (ours?.value == null ||
          theirs?.value == null ||
          winner.value == null) {
        continue;
      }
      // Two app versions may carry different data of one school course. The
      // later edit wins, but what its data did not know yet is kept.
      if (_isDatasetCourse(ours!) && _isDatasetCourse(theirs!)) {
        mergedCourses[key] = _withPublishedSchedule(
          winner,
          identical(winner, ours) ? theirs : ours,
        );
        for (final side in [ours, theirs]) {
          _moveReplacedDays(
            mergedExams,
            key,
            weekly: side,
            merged: mergedCourses[key]!,
          );
        }
        continue;
      }
      bool dated(TimetableSyncValue record) =>
          ((record.value as Map)['meetings'] as List).any(
            (meeting) => (meeting as Map)['date'] != null,
          );
      // A still-offline old client may edit its weekly copy after another device
      // upgraded that course. Fail before writing instead of losing its dates.
      bool losesPublishedSchedule(TimetableSyncValue previous) =>
          (dated(previous) && !dated(winner)) ||
          ((previous.value as Map)['period'] != null &&
              (winner.value as Map)['period'] == null);
      if ((_minimumSchemaVersion == 1 &&
              identical(winner, ours) &&
              losesPublishedSchedule(theirs!)) ||
          (other._minimumSchemaVersion == 1 &&
              identical(winner, theirs) &&
              losesPublishedSchedule(ours))) {
        throw const FormatException(
          'An older timetable edit would remove published teaching dates or period',
        );
      }
    }
    return TimetableSyncDocument.records(
      schemaVersion: schemaVersion > other.schemaVersion
          ? schemaVersion
          : other.schemaVersion,
      courses: mergedCourses,
      termNames: _mergeValues(termNames, other.termNames),
      termPeriods: _mergeValues(termPeriods, other.termPeriods),
      courseExams: mergedExams,
      examResets: _mergeValues(examResets, other.examResets),
      activeTerm: _winner(activeTerm, other.activeTerm),
    );
  }

  DateTime? get latestChangedAt {
    DateTime? latest;
    for (final record in [
      ...courses.values,
      ...termNames.values,
      ...termPeriods.values,
      ...courseExams.values,
      ...examResets.values,
      ?activeTerm,
    ]) {
      final date = record.changedAt;
      if (date != null && (latest == null || date.isAfter(latest))) {
        latest = date;
      }
    }
    return latest;
  }

  TimetableSyncDocument recordChanges({
    required List<TimetableClass> before,
    required List<TimetableClass> after,
    required Map<int, Map<String, String>> beforeNames,
    required Map<int, Map<String, String>> afterNames,
    required Map<int, Map<String, TimetablePeriod>> beforePeriods,
    required Map<int, Map<String, TimetablePeriod>> afterPeriods,
    required DateTime changedAt,
    required String deviceId,
  }) {
    final oldCourses = {
      for (final course in before)
        timetableCourseSyncKey(course): _courseValue(course),
    };
    final nextCourses = {
      for (final course in after)
        timetableCourseSyncKey(course): _courseValue(course),
    };
    final changedCourses = {...courses};
    for (final key in {...oldCourses.keys, ...nextCourses.keys}) {
      if (canonicalSyncJson(oldCourses[key]) !=
          canonicalSyncJson(nextCourses[key])) {
        changedCourses[key] = TimetableSyncValue(
          nextCourses[key],
          changedAt,
          deviceId,
        );
      }
    }
    // Only exams that actually changed are written, each on its own; editing
    // the class alone leaves every exam record and its time as it was.
    Map<String, Object?> examsOf(Iterable<TimetableClass> classes) => {
      for (final course in classes)
        for (final exam in course.exams.entries)
          timetableExamSyncKey(timetableCourseSyncKey(course), exam.key): exam
              .value
              .toJson(),
    };
    final oldExams = examsOf(before), nextExams = examsOf(after);
    final changedExams = {...courseExams};
    for (final key in {...oldExams.keys, ...nextExams.keys}) {
      if (canonicalSyncJson(oldExams[key]) !=
          canonicalSyncJson(nextExams[key])) {
        changedExams[key] = TimetableSyncValue(
          nextExams[key],
          changedAt,
          deviceId,
        );
      }
    }
    // Deleting a course, or adding back one this document knew, starts a new
    // exam history now: exams written before, here or still on another device,
    // stay out. A first add resets nothing, so two devices adding the same
    // class keep each other's exams.
    final known = {
      ...courses.keys,
      ...examResets.keys,
      for (final key in courseExams.keys) _readExamKey(key).$1,
    };
    final changedResets = {...examResets};
    for (final key in {
      for (final key in oldCourses.keys)
        if (!nextCourses.containsKey(key)) key,
      for (final key in nextCourses.keys)
        if (!oldCourses.containsKey(key) && known.contains(key)) key,
    }) {
      changedResets[key] = TimetableSyncValue(null, changedAt, deviceId);
    }
    Map<String, String> flatten(Map<int, Map<String, String>> names) => {
      for (final year in names.entries)
        for (final name in year.value.entries)
          timetableTermSyncKey(year.key, name.key): name.value,
    };
    final oldNames = flatten(beforeNames), nextNames = flatten(afterNames);
    final changedNames = {...termNames};
    for (final key in {...oldNames.keys, ...nextNames.keys}) {
      if (oldNames[key] != nextNames[key]) {
        changedNames[key] = TimetableSyncValue(
          nextNames[key],
          changedAt,
          deviceId,
        );
      }
    }
    Map<String, Object?> flattenPeriods(
      Map<int, Map<String, TimetablePeriod>> periods,
    ) => {
      for (final year in periods.entries)
        for (final period in year.value.entries)
          timetableTermSyncKey(year.key, period.key): period.value.toJson(),
    };
    final oldPeriods = flattenPeriods(beforePeriods);
    final nextPeriods = flattenPeriods(afterPeriods);
    final changedPeriods = {...termPeriods};
    for (final key in {...oldPeriods.keys, ...nextPeriods.keys}) {
      if (canonicalSyncJson(oldPeriods[key]) !=
          canonicalSyncJson(nextPeriods[key])) {
        changedPeriods[key] = TimetableSyncValue(
          nextPeriods[key],
          changedAt,
          deviceId,
        );
      }
    }
    return TimetableSyncDocument.records(
      schemaVersion: schemaVersion,
      courses: changedCourses,
      termNames: changedNames,
      termPeriods: changedPeriods,
      courseExams: changedExams,
      examResets: changedResets,
      activeTerm: activeTerm,
    );
  }

  List<TimetableClass> materializeClasses({
    List<TimetableClass> existing = const [],
  }) {
    final ids = {
      for (final course in existing) timetableCourseSyncKey(course): course.id,
    };
    final keys = courses.keys.toList()..sort();
    return [
      for (final key in keys)
        if (courses[key]!.value != null)
          _withSyncedExams(
            TimetableClass.fromJson({
              ...Map<String, dynamic>.from(courses[key]!.value as Map),
              if (ids.containsKey(key)) 'id': ids[key],
            }),
            _liveExams[key] ?? const {},
          ),
    ];
  }

  /// [course]'s exams in this document.
  Map<String, ClassExam> examsOf(TimetableClass course) =>
      _liveExams[timetableCourseSyncKey(course)] ?? const {};

  // Exams not removed and written after their course's last reset. Equal
  // times count as after: adding a class back may bring its exams in one edit.
  Map<String, Map<String, ClassExam>> get _liveExams =>
      _liveExamsCache[this] ??= _readLiveExams();
  static final _liveExamsCache = Expando<Map<String, Map<String, ClassExam>>>();

  Map<String, Map<String, ClassExam>> _readLiveExams() {
    final result = <String, Map<String, ClassExam>>{};
    for (final entry in courseExams.entries) {
      final value = entry.value.value;
      if (value == null) continue;
      final (course, exam) = _readExamKey(entry.key);
      final reset = examResets[course];
      if (reset != null && _isBefore(entry.value, reset)) continue;
      (result[course] ??= {})[exam] = ClassExam.fromJson(
        Map<String, dynamic>.from(value as Map),
      );
    }
    return result;
  }

  Map<int, Map<String, String>> materializeNames() {
    final result = <int, Map<String, String>>{};
    for (final entry in termNames.entries) {
      if (entry.value.value == null) continue;
      final term = _readTermKey(entry.key);
      (result[term.$1] ??= {})[term.$2] = entry.value.value as String;
    }
    return result;
  }

  Map<int, Map<String, TimetablePeriod>> materializePeriods() {
    final result = <int, Map<String, TimetablePeriod>>{};
    for (final entry in termPeriods.entries) {
      if (entry.value.value == null) continue;
      final term = _readTermKey(entry.key);
      (result[term.$1] ??= {})[term.$2] = TimetablePeriod.fromJson(
        Map<String, dynamic>.from(entry.value.value as Map),
      );
    }
    return result;
  }

  int? get activeYear => (activeTerm?.value as Map?)?['academicYear'] as int?;
  String? get activeSemester =>
      (activeTerm?.value as Map?)?['semester'] as String?;

  void _validate() {
    if (_minimumSchemaVersion < 1 || _minimumSchemaVersion > 3) {
      throw const FormatException('Unsupported timetable sync version');
    }
    for (final entry in courses.entries) {
      if (entry.value.value == null) {
        _validateCourseKey(entry.key);
        continue;
      }
      final course = TimetableClass.fromJson(
        Map<String, dynamic>.from(entry.value.value as Map),
      );
      if (!course.isValid ||
          course.exams.isNotEmpty ||
          course.semester.trim().isEmpty ||
          course.sourceId?.isEmpty == true ||
          entry.key != timetableCourseSyncKey(course) ||
          (course.sourceId != null && course.id != entry.key)) {
        throw const FormatException('Invalid synced course');
      }
      for (final key in course.overrides.keys) {
        final slash = key.lastIndexOf('/');
        final date = slash < 0
            ? null
            : DateTime.tryParse(key.substring(slash + 1));
        final meetings = course.meetings.where(
          (meeting) => meeting.id == key.substring(0, slash < 0 ? 0 : slash),
        );
        if (date == null ||
            key.substring(slash + 1) != timetableDateKey(date) ||
            meetings.isEmpty ||
            meetings.single.weekday != date.weekday) {
          throw const FormatException('Invalid synced class occurrence');
        }
      }
    }
    for (final entry in courseExams.entries) {
      final (course, exam) = _readExamKey(entry.key);
      _validateCourseKey(course);
      final value = entry.value.value;
      if (!isClassExamKey(exam) ||
          (value != null &&
              (value is! Map ||
                  !ClassExam.fromJson(
                    Map<String, dynamic>.from(value),
                  ).isValid))) {
        throw const FormatException('Invalid synced exam');
      }
    }
    for (final entry in examResets.entries) {
      _validateCourseKey(entry.key);
      if (entry.value.value != null) {
        throw const FormatException('Invalid synced exam reset');
      }
    }
    for (final entry in termNames.entries) {
      _readTermKey(entry.key);
      final name = entry.value.value;
      if (name != null &&
          (name is! String ||
              name.trim().isEmpty ||
              name != name.trim() ||
              name.characters.length > 60)) {
        throw const FormatException('Invalid synced timetable name');
      }
    }
    for (final entry in termPeriods.entries) {
      _readTermKey(entry.key);
      if (entry.value.value != null) {
        TimetablePeriod.fromJson(
          Map<String, dynamic>.from(entry.value.value as Map),
        );
      }
    }
    if (activeTerm != null) {
      final term = activeTerm!.value as Map;
      _validateTerm(term['academicYear'], term['semester']);
    }
    final ids = materializeClasses().map((course) => course.id).toList();
    if (ids.toSet().length != ids.length) {
      throw const FormatException('Duplicate synced course IDs');
    }
  }
}

void _validateCourseKey(String key) {
  if (key.startsWith('manual/')) {
    if (key.length <= 'manual/'.length) {
      throw const FormatException('Invalid deleted course identity');
    }
  } else if (key.startsWith('source/')) {
    final identity = jsonDecode(key.substring('source/'.length)) as List;
    if (identity.length != 3 ||
        identity[2] is! String ||
        (identity[2] as String).isEmpty) {
      throw const FormatException('Invalid deleted source identity');
    }
    _validateTerm(identity[0], identity[1]);
    if (key != 'source/${jsonEncode(identity)}') {
      throw const FormatException('Noncanonical source identity');
    }
  } else {
    throw const FormatException('Invalid deleted course identity');
  }
}

(int, String) _readTermKey(String key) {
  final term = jsonDecode(key) as List;
  if (term.length != 2 || jsonEncode(term) != key) {
    throw const FormatException('Invalid timetable term key');
  }
  _validateTerm(term[0], term[1]);
  return (term[0] as int, term[1] as String);
}

void _validateTerm(Object? year, Object? semester) {
  if (year is! int ||
      year < 1900 ||
      year > 9999 ||
      semester is! String ||
      semester.trim().isEmpty) {
    throw const FormatException('Invalid timetable term');
  }
}

(String, String) _readExamKey(String key) {
  final parts = jsonDecode(key);
  if (parts is! List ||
      parts.length != 2 ||
      parts[0] is! String ||
      parts[1] is! String ||
      key != timetableExamSyncKey(parts[0] as String, parts[1] as String)) {
    throw const FormatException('Invalid synced exam identity');
  }
  return (parts[0] as String, parts[1] as String);
}

bool _isBefore(TimetableSyncValue a, TimetableSyncValue b) =>
    (a.changedAt?.microsecondsSinceEpoch ?? -1) <
    (b.changedAt?.microsecondsSinceEpoch ?? -1);

TimetableClass _withSyncedExams(
  TimetableClass course,
  Map<String, ClassExam> exams,
) {
  if (exams.isEmpty && course.exams.isEmpty) return course;
  return TimetableClass.fromJson({
    ...course.toJson(),
    'exams': exams.map((key, exam) => MapEntry(key, exam.toJson())),
  });
}

TimetableSyncValue? _winner(TimetableSyncValue? a, TimetableSyncValue? b) =>
    a == null
    ? b
    : b == null || a.compareTo(b) >= 0
    ? a
    : b;

Map<String, TimetableSyncValue> _mergeValues(
  Map<String, TimetableSyncValue> a,
  Map<String, TimetableSyncValue> b,
) => {
  for (final key in {...a.keys, ...b.keys}) key: _winner(a[key], b[key])!,
};

Object? _freeze(Object? value) {
  if (value is Map) {
    return Map<String, Object?>.unmodifiable(
      value.map((key, value) => MapEntry(key as String, _freeze(value))),
    );
  }
  if (value is List) return List<Object?>.unmodifiable(value.map(_freeze));
  if (value == null || value is String || value is num || value is bool) {
    return value;
  }
  throw const FormatException('Invalid timetable JSON value');
}
