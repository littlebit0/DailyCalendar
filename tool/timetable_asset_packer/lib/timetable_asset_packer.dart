import 'dart:convert';

/// 앱이 강좌 하나에서 읽는 칸. `UniversityCourse.fromJson`과 조직 연결이 읽는
/// 칸이 늘면 여기에도 넣는다(`timetable_asset_packer_test.dart`가 확인).
const packagedCourseFields = {
  'sourceId',
  'campus',
  'academicYear',
  'semester',
  'courseCode',
  'courseName',
  'courseNameAliases',
  'section',
  'professor',
  'sourceSchedule',
  'sourceClassroom',
  'scheduleStatus',
  'classification',
  'classificationGroup',
  'remarks',
  'period',
  'credits',
  'departments',
  'departmentCredits',
  'departmentClassifications',
  'departmentRemarks',
  'offeringOrganizations',
  'schedules',
};

/// 강좌 자료에서 앱이 읽지 않는 강좌 칸을 뺀 배포용 내용.
/// 강좌 자료가 아닌 파일(`catalog.json`, `term-periods.json`)은 그대로 돌려준다.
String packTimetableAsset(String source) {
  final data = jsonDecode(source);
  if (data is! Map || data['courses'] is! List) return source;
  return jsonEncode({
    ...data,
    'courses': [
      for (final course in (data['courses'] as List).cast<Map>())
        {
          for (final MapEntry(:key, :value) in course.entries)
            if (packagedCourseFields.contains(key)) key: value,
        },
    ],
  });
}
