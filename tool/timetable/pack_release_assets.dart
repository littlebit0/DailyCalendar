import 'dart:convert';
import 'dart:io';

/// 릴리스 작업 흐름이 `flutter build` 바로 앞에서 부른다. `assets/timetable`을
/// 그 자리에서 바꾸므로 CI의 일회용 작업 폴더에서만 실행한다.
///
/// pubspec의 `transformers`로 부르지 않는 까닭: Flutter가 파일마다 `dart run`을
/// 동시에 띄우고, 저장소 안의 도구는 실행할 때마다 같은 스냅숏 파일을 다시 쓴다.
void main() {
  if (Platform.environment['CI'] != 'true') {
    stderr.writeln('저장소의 원본을 바꾸는 도구라 CI에서만 실행해요.');
    exitCode = 64;
    return;
  }
  var before = 0;
  var after = 0;
  for (final file in Directory('assets/timetable').listSync()) {
    if (file is! File || !file.path.endsWith('.json')) continue;
    before += file.lengthSync();
    file.writeAsStringSync(packTimetableAsset(file.readAsStringSync()));
    after += file.lengthSync();
  }
  stdout.writeln('강좌 자료: $before → $after 바이트');
}

/// 앱이 강좌 하나에서 읽는 칸. `UniversityCourse.fromJson`과 조직 연결이 읽는
/// 칸이 늘면 여기에도 넣는다(`timetable_asset_packer_test.dart`가 확인).
const packagedCourseFields = {
  'sourceId',
  'sourceIdAliases',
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
