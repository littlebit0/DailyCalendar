import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/university_course.dart';
import 'package:flutter_test/flutter_test.dart';

// Words only the people converting the data used.
final _conversionNotes = RegExp(
  '예약 ?계획|사용자 ?수업 ?방식|사용자 ?결정|별도 원문 큐|근거 없음은 반증|이어 계산'
  '|미생성|override|partialCoverage|예약0'
  r'|내부 식별자|예약 블록|교시 시각:|기존 검증 기준|실제 등교|\{"\w+":',
);

Map<String, dynamic> _course(Map<String, dynamic> extra) => {
  'sourceId': 'sample/1',
  'campus': '본교',
  'academicYear': 2026,
  'semester': '2',
  'courseCode': 'A1',
  'courseName': '표본',
  'section': '1',
  'professor': '',
  'credits': 3,
  'departmentCredits': <String, num>{},
  'departments': ['표본학과'],
  'schedules': <Map<String, dynamic>>[],
  'scheduleStatus': 'unscheduled',
  ...extra,
};

void main() {
  test('conversion notes stay out of the details and the class memo', () {
    final course = UniversityCourse.fromJson(
      _course({
        'remarks': '2026-11-23 사용자 결정: 확정\n원문 비고: 공대분반',
        'appRemarks': {'remarks': '원문 비고: 공대분반'},
      }),
    );

    expect(course.remarks, contains('사용자 결정'));
    expect(course.displayRemarks, '원문 비고: 공대분반');
    expect(
      course.toTimetable(id: 'a', mode: LectureMode.inPerson).note,
      '원문 비고: 공대분반',
    );
  });

  test('a course whose remark held only notes shows no remark', () {
    final course = UniversityCourse.fromJson(
      _course({
        'departmentRemarks': {'표본학과': '주간 예약 계획입니다.'},
        'appRemarks': {
          'departmentRemarks': {'표본학과': ''},
        },
      }),
    );

    expect(course.displayRemarks, isEmpty);
  });

  test('a course without separated remarks shows the school text as is', () {
    final course = UniversityCourse.fromJson(
      _course({'remarks': '  1학년만\n수강 '}),
    );

    expect(course.displayRemarks, '  1학년만\n수강 ');
  });

  test('notices written by the school stay', () {
    const notices = {
      ('skku-humanities', 'skku-2026-2-BUS2003-07'):
          'Exam will be held in the classroom.',
      ('skku-icampus', 'skku-2026-2-BIZ2022-I1'):
          'all exams would be held OFFLINE',
      ('skku-naturalScience', 'skku-2026-2-GEDB002-43'):
          'The midterm exam will be held in week 8 (Oct. 20, 18:00 - 19:00)',
      ('skku-naturalScience', 'skku-2026-2-GEDB002-57'):
          'Missing 1/4 or more of total classes will result in an F.',
      ('skku-naturalScience', 'skku-2026-2-SPT4009-41'):
          'The instructor needs a letter of documentation.',
      ('khu-seoul', 'khu/2026/2/seoul/TRADE305200'):
          'Classes are held in person, except on holidays',
      ('gachon-global', 'gachon/20/2026/2/10959/001'):
          'being physically present to participate in this class',
      ('cnu-unknown', 'cnu/unknown/2026-2/1102-7011-00'):
          'a native speaker of English',
      ('cnu-unknown', 'cnu/unknown/2026-2/1133-7002-02'):
          '성격강점과 덕성에 대해 탐색하고, 정신건강과 관련짓는 장애 등에 대하여 알아봅니다.',
      ('cnu-unknown', 'cnu/unknown/2026-2/1213-2006-00'):
          '선수 학습: 수학 1, 2, 공학수학1',
      ('khu-seoul', 'khu/2026/2/seoul/TRADE305700'):
          '이론 보다는 케이스 기반의 데이터 분석의 활용에 중점을 둡니다.',
      ('korea-seoul', 'korea/seoul/2026-2/SEDU101-01'):
          'Course not open for foreign exchange students',
      ('koreatech-unknown', 'koreatech/unknown/2026-2/CON321-01'):
          '4학년 우선 수강신청(쿼터제) 적용',
      ('koreatech-unknown', 'koreatech/unknown/2026-2/MEG876-01'): '수강학점 미반영',
      // Written in one sentence with a conversion note.
      ('skku-humanities', 'skku-2026-2-BUS3020-01'): '노트북/충전기 지참, closed book',
      ('gachon-global', 'gachon/20/2026/2/13527/001'):
          '중간과 기말을 모두 응시·제출해야 통과합니다.',
      ('gachon-global', 'gachon/20/2026/2/15292/005'): '노트북 지참',
      ('sogang-unknown', 'sogang/unknown/2026/2/PHIG085-01'):
          '전자기기 사용과 청강이 금지되어 있습니다.',
      // English prose with a word that the conversion notes use too.
      ('skku-humanities', 'skku-2026-2-GEDG038-01'):
          'The main focus will be current world news',
    };
    for (final MapEntry(key: (file, id), value: notice) in notices.entries) {
      final dataset = UniversityDataset.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(
                File('assets/timetable/$file-2026-2.json').readAsStringSync(),
              )
              as Map,
        ),
      );
      final course = dataset.courses.singleWhere((item) => item.sourceId == id);
      expect(course.displayRemarks, contains(notice), reason: id);
    }
  });

  test('no school shows conversion notes in course remarks', () {
    final files =
        Directory('assets/timetable')
            .listSync()
            .whereType<File>()
            .where((file) => file.path.endsWith('-2026-2.json'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);

    final problems = <String>[];
    for (final file in files) {
      final dataset = UniversityDataset.fromJson(
        Map<String, dynamic>.from(jsonDecode(file.readAsStringSync()) as Map),
      );
      for (final course in dataset.courses) {
        final note = _conversionNotes.firstMatch(course.displayRemarks);
        if (note != null) problems.add('${course.sourceId}: ${note[0]}');
      }
    }

    expect(problems, isEmpty, reason: problems.take(20).join('\n'));
  });

  test('remarks published by the school survive the separation', () {
    String plain(String text) => text.replaceAll(RegExp(r'\s'), '');
    var checked = 0;
    final missing = <String>[];
    // Schools whose own remark is also stored in a separate field.
    for (final (file, field) in [
      ('dongguk-seoul', '비고'),
      ('dongguk-ilsan', '비고'),
      ('daegu-main', '비고'),
      ('yonsei-sinchon', 'atntnMattrDesc'),
      ('yonsei-international', 'atntnMattrDesc'),
      ('yonsei-mirae', 'atntnMattrDesc'),
    ]) {
      final data = jsonDecode(
        File('assets/timetable/$file-2026-2.json').readAsStringSync(),
      );
      final dataset = UniversityDataset.fromJson(data as Map<String, dynamic>);
      final rows = data['courses'] as List;
      for (final (index, course) in dataset.courses.indexed) {
        final row = rows[index] as Map<String, dynamic>;
        for (final text in _values(row, field)) {
          final remark = plain(text);
          if (remark.isEmpty || !plain(course.remarks).contains(remark)) {
            continue;
          }
          checked++;
          if (!plain(course.displayRemarks).contains(remark)) {
            missing.add('${course.sourceId}: $text');
          }
        }
      }
    }

    expect(checked, greaterThan(1000));
    expect(missing, isEmpty, reason: missing.take(20).join('\n'));
  });
}

Iterable<String> _values(Object? node, String field) sync* {
  if (node is Map) {
    for (final entry in node.entries) {
      if (entry.key == field && entry.value is String) {
        yield entry.value as String;
      } else {
        yield* _values(entry.value, field);
      }
    }
  } else if (node is List) {
    for (final item in node) {
      yield* _values(item, field);
    }
  }
}
