import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../../../core/sync/sync_version.dart';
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

Map<String, Object?> _courseValue(TimetableClass course) => {
  // Exams are their own register (see [TimetableSyncDocument.courseExams]).
  ...course.toJson()..remove('exams'),
  // Dataset imports on two devices have unrelated editor UUIDs. Their shared
  // record uses a stable ID, while each existing local editor ID is retained.
  if (course.sourceId != null) 'id': timetableCourseSyncKey(course),
};

/// A separate Drive document, never projected into ordinary event sync.
class TimetableSyncDocument {
  const TimetableSyncDocument()
    : courses = const {},
      termNames = const {},
      termPeriods = const {},
      courseExams = const {},
      activeTerm = null,
      _minimumSchemaVersion = 1;

  TimetableSyncDocument.records({
    Map<String, TimetableSyncValue> courses = const {},
    Map<String, TimetableSyncValue> termNames = const {},
    Map<String, TimetableSyncValue> termPeriods = const {},
    Map<String, TimetableSyncValue> courseExams = const {},
    this.activeTerm,
    int schemaVersion = 1,
  }) : _minimumSchemaVersion = schemaVersion,
       courses = Map.unmodifiable(courses),
       termNames = Map.unmodifiable(termNames),
       termPeriods = Map.unmodifiable(termPeriods),
       courseExams = Map.unmodifiable(courseExams) {
    _validate();
  }

  final int _minimumSchemaVersion;

  // Older clients reject version 2 rather than silently repeating dated classes
  // every week or uploading a copy that dropped their date constraints, and
  // version 3 rather than showing a replaced class and dropping its exam.
  // Deletion records alone do not need version 3: an older client that drops
  // them on rewrite only loses protection against a stale exam, which the
  // devices that wrote them restore on their next merge.
  int get schemaVersion =>
      _minimumSchemaVersion == 3 || _hasLiveExams(courseExams)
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

  /// Exams of each course (`timetableCourseSyncKey`), a register apart from
  /// the course record: an edit of the class by a device that did not know
  /// its exams neither deletes them nor outdates a later exam change.
  final Map<String, TimetableSyncValue> courseExams;
  // Kept only to round-trip and merge older documents. The current selection
  // belongs to each device and must not read or modify this legacy register.
  final TimetableSyncValue? activeTerm;

  bool get isEmpty =>
      courses.isEmpty &&
      termNames.isEmpty &&
      termPeriods.isEmpty &&
      courseExams.isEmpty &&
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
    final courseExams = json.containsKey('courseExams')
        ? read('courseExams')
        : <String, TimetableSyncValue>{};
    // An earlier build of version 3 kept exams in the course record.
    for (final entry in courses.entries.toList()) {
      final value = entry.value.value;
      if (value is! Map || !value.containsKey('exams')) continue;
      final exams = value['exams'];
      courses[entry.key] = TimetableSyncValue(
        {...value}..remove('exams'),
        entry.value.changedAt,
        entry.value.deviceId,
      );
      // An empty map was an explicit removal: keep it as a deletion record.
      if (exams is Map) {
        courseExams.putIfAbsent(
          entry.key,
          () => TimetableSyncValue(
            exams.isEmpty ? null : exams,
            entry.value.changedAt,
            entry.value.deviceId,
          ),
        );
      }
    }
    final document = TimetableSyncDocument.records(
      schemaVersion: version as int,
      courses: courses,
      termNames: read('termNames'),
      termPeriods: json.containsKey('termPeriods') ? read('termPeriods') : {},
      courseExams: courseExams,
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
    if (version != 3 && _hasLiveExams(document.courseExams)) {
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
        if (course.exams.isNotEmpty)
          timetableCourseSyncKey(course): TimetableSyncValue(
            _examsValue(course),
            null,
            '',
          ),
    },
    activeTerm: TimetableSyncValue(
      {'academicYear': activeYear, 'semester': activeSemester},
      null,
      '',
    ),
  );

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
    'activeTerm': activeTerm?.toJson(),
  };

  bool sameAs(TimetableSyncDocument other) =>
      canonicalSyncJson(toJson()) == canonicalSyncJson(other.toJson());

  TimetableSyncDocument merge(TimetableSyncDocument other) {
    final mergedCourses = _mergeValues(courses, other.courses);
    for (final key in mergedCourses.keys) {
      final ours = courses[key], theirs = other.courses[key];
      final winner = mergedCourses[key]!;
      if (ours?.value == null ||
          theirs?.value == null ||
          winner.value == null) {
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
              losesPublishedSchedule(ours!))) {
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
      courseExams: _mergeValues(courseExams, other.courseExams),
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
    // Absent and empty are the same: a course without exams has no register
    // until it gets one, and a removed course or last exam leaves a deletion.
    final oldExams = {
      for (final course in before)
        if (course.exams.isNotEmpty)
          timetableCourseSyncKey(course): _examsValue(course),
    };
    final nextExams = {
      for (final course in after)
        if (course.exams.isNotEmpty)
          timetableCourseSyncKey(course): _examsValue(course),
    };
    // Deleting a course, or adding back one deleted before, starts a new exam
    // history at this time: exams written before it, here or still on another
    // device, stay out. A first add writes nothing, so two devices adding the
    // same class do not erase each other's exams.
    final restarted = {
      for (final key in oldCourses.keys)
        if (!nextCourses.containsKey(key)) key,
      for (final key in nextCourses.keys)
        if (!oldCourses.containsKey(key) &&
            (courses.containsKey(key) || courseExams.containsKey(key)))
          key,
    };
    // Local exams are fitted to the meetings (see [examsOf]); once the class
    // itself changes, the stored keys may no longer fit, so store them as kept.
    bool refitted(String key) =>
        canonicalSyncJson(oldCourses[key]) !=
            canonicalSyncJson(nextCourses[key]) &&
        canonicalSyncJson(courseExams[key]?.value) !=
            canonicalSyncJson(nextExams[key]);
    final changedExams = {...courseExams};
    for (final key in {
      ...oldExams.keys,
      ...nextExams.keys,
      ...restarted,
      ...courseExams.keys,
    }) {
      if (restarted.contains(key) ||
          refitted(key) ||
          canonicalSyncJson(oldExams[key]) !=
              canonicalSyncJson(nextExams[key])) {
        changedExams[key] = TimetableSyncValue(
          nextExams[key],
          changedAt,
          deviceId,
        );
      }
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
            courseExams[key]?.value,
          ),
    ];
  }

  /// [course]'s exams in this document, fitted to its current meetings.
  Map<String, ClassExam> examsOf(TimetableClass course) =>
      _syncedExams(course, courseExams[timetableCourseSyncKey(course)]?.value);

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
      _validateCourseKey(entry.key);
      final value = entry.value.value;
      if (value != null &&
          (value is! Map ||
              value.isEmpty ||
              _readExams(
                value,
              ).entries.any((e) => e.key.isEmpty || !e.value.isValid))) {
        throw const FormatException('Invalid synced exams');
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

bool _hasLiveExams(Map<String, TimetableSyncValue> exams) =>
    exams.values.any((record) => record.value != null);

Map<String, Object?> _examsValue(TimetableClass course) =>
    course.exams.map((key, exam) => MapEntry(key, exam.toJson()));

Map<String, ClassExam> _readExams(Object? value) => {
  for (final entry in ((value as Map?) ?? const {}).entries)
    entry.key as String: ClassExam.fromJson(
      Map<String, dynamic>.from(entry.value as Map),
    ),
};

// The class may have changed on another device since the exams were written,
// so exams of moved or removed blocks become exams that replace nothing.
Map<String, ClassExam> _syncedExams(TimetableClass course, Object? value) =>
    examsForMeetings(course.meetings, _readExams(value));

TimetableClass _withSyncedExams(TimetableClass course, Object? value) {
  final exams = _syncedExams(course, value);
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
