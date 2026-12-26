import 'package:flutter_test/flutter_test.dart';

/// 원문에 있는 요일이 빠져 있던 강좌(#1521). `tool/timetable/fill_missing_weekdays.py`로
/// 수업을 더하고 비고를 고쳤으므로 그 전의 검토본과는 이 두 가지만 다르다.
final filledWeekdayCourses = {
  for (final section in [
    'ARCH106-01',
    'ARCH106-02',
    'ARCH106-03',
    'SEMI110-00',
    'LIBT369-00',
  ])
    'korea/seoul/2026-2/$section',
  'korea/sejong/2026-2/GSSO091-00',
  'ssu/main/2026-2/2150551501',
  for (var section = 1; section <= 12; section++)
    'ssu/main/2026-2/21500785${'$section'.padLeft(2, '0')}',
};

/// [now]에서 채운 수업과 비고를 [before] 값으로 되돌린다. 전에 있던 수업은 그대로 있어야 한다.
void undoFilledWeekdays(
  Map<String, dynamic> now,
  Map<dynamic, dynamic> before,
) {
  if (!filledWeekdayCourses.contains(now['sourceId'])) return;
  Set<String> slots(Map<dynamic, dynamic> course) => {
    for (final m in course['schedules'] as List)
      '${m['date']} ${m['startMinute']}-${m['endMinute']} ${m['classroom']}',
  };
  expect(slots(now), containsAll(slots(before)), reason: '${now['sourceId']}');
  expect(slots(now).length, greaterThan(slots(before).length));
  for (final field in ['schedules', 'remarks', 'departmentRemarks']) {
    if (now.containsKey(field)) now[field] = before[field];
  }
}
