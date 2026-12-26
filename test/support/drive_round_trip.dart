import 'dart:convert';

import 'package:daily/features/timetable/data/timetable_sync_document.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:flutter_test/flutter_test.dart';

/// Saves [classes] as one Drive document keyed per course and expects every
/// record to come back unchanged. Returns the number of records.
int expectDriveRecordsPreserved(Iterable<TimetableClass> classes) {
  final values = <String, TimetableSyncValue>{};
  for (final c in classes) {
    final key = timetableCourseSyncKey(c);
    expect(values.containsKey(key), false, reason: c.sourceId);
    values[key] = TimetableSyncValue(
      {...c.toJson(), 'id': key},
      DateTime.utc(2026, 10, 9),
      'research',
    );
  }
  final document = TimetableSyncDocument.records(courses: values);
  final decoded = TimetableSyncDocument.fromJson(
    jsonDecode(jsonEncode(document.toJson())) as Map<String, dynamic>,
  );
  expect(decoded.toJson(), document.toJson());
  for (final e in values.entries) {
    expect(decoded.courses[e.key]!.value, e.value.value);
  }
  return values.length;
}

/// Saves [classes] in the first Drive document form and expects each class to
/// come back valid and unchanged apart from its id. Returns the restored list.
List<TimetableClass> expectLegacyDrivePreserved(List<TimetableClass> classes) {
  final document = TimetableSyncDocument.legacy(
    courses: classes,
    termNames: {},
    activeYear: 2026,
    activeSemester: '2',
  );
  final restored = TimetableSyncDocument.fromJson(
    jsonDecode(jsonEncode(document.toJson())) as Map<String, dynamic>,
  ).materializeClasses();
  expect(restored, hasLength(classes.length));
  final original = {for (final c in classes) c.sourceId: c};
  for (final c in restored) {
    expect(c.isValid, true);
    expect(
      c.toJson()..remove('id'),
      original[c.sourceId]!.toJson()..remove('id'),
    );
  }
  return restored;
}
