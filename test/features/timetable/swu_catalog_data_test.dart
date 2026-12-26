import 'dart:convert';
import '../../support/source_fixture.dart';
import 'package:crypto/crypto.dart';
import 'package:daily/features/timetable/domain/university_course.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/data/timetable_sync_document.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:flutter_test/flutter_test.dart';

const directory = 'work/university-research/catalog-c/swu-current-20261008';
Map<String, dynamic> read(String file) =>
    jsonDecode(fixtureFile('$directory/$file').readAsStringSync())
        as Map<String, dynamic>;
void main() {
  test(
    'SWU academic identity and official native qualifications remain distinct',
    () {
      for (final id in [
        'institution:academyinfo:0000126',
        'academyinfo:0000126',
      ]) {
        final profile = AcademicProfile(
          universityId: id,
          universityName: '서울여자대학교',
          schoolKind: 'fourYear',
        );
        expect(profile.timetableUniversity, 'swu');
        expect(profile.timetableCampus, 'main');
        expect(
          AcademicProfile(
            universityId: id,
            universityName: '서울여자대학교',
            schoolKind: 'fourYear',
            campusId: 'academyinfo:0000117',
          ).timetableSupported,
          isFalse,
        );
      }
      expect(courseCategory('평교'), CourseCategory.certification);
      expect(courseCategory('복필'), CourseCategory.requiredMajor);
      expect(courseCategory('복선'), CourseCategory.electiveMajor);
    },
  );
  final audit = read('audit.json');
  final file = (audit['datasets'] as List).single['file'] as String;
  final raw =
      jsonDecode(
            fixtureFile(
              'assets/timetable/swu-main-2026-2.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final courses = UniversityDataset.fromJson(raw).courses;
  test('2026-10-23 official recheck classroom change is applied per slot', () {
    expect(raw['publishedDate'], '2026-10-23');
    final c = courses.singleWhere(
      (x) => x.sourceId == 'swu-2026-2-00000000000000334961',
    );
    expect(c.sourceSchedule, '화2/수3 / 인문사회관-404\r\n인문사회관-402');
    for (final m in c.meetings) {
      expect(
        m.classroom,
        m.originalStartMinute == 630 ? '인문사회관-404' : '인문사회관-402',
      );
    }
  });
  test(
    '172 actual selectors 2705 rows 1503 native offerings (1511 minus 8 graduate linked courses) and educational-only immutable metadata',
    () {
      expect(audit['queryCount'], 172);
      expect(audit['queryRows'], 2705);
      expect(courses, hasLength(1503));
      expect(
        sha256
            .convert(fixtureFile('$directory/$file').readAsBytesSync())
            .toString(),
        audit['datasets'][0]['sha256'],
      );
      expect(audit['finalClosureCount'], 66);
      expect(audit['finalClosuresStillPresent'], 0);
      for (final c in courses) {
        final record = (raw['courses'] as List).singleWhere(
          (x) => x['sourceId'] == c.sourceId,
        );
        final education =
            (record['publicEducationBySelection'] as List).first['education'];
        expect(c.code, education['SB_CD']);
        expect(c.section, education['DIVCLS_CD']);
        expect(c.title, education['SB_CD_NM']);
        expect(c.sourceSchedule, education['CLASS']);
        for (final row in record['publicEducationBySelection']) {
          expect(
            (row['education'] as Map).keys.any(
              (k) => RegExp('USER|IP_MAC|FILE|TLSN_REQ|CAPA').hasMatch(k),
            ),
            false,
          );
          final department = row['query']['department'];
          if (department != '') {
            expect(c.departments, isNotEmpty);
          }
        }
        expect(c.remarks, contains('실제'));
      }
      for (final value in (read('swu-onload.json')['root'] as Map).values) {
        if (value is Map && value['row'] is List) {
          for (final row in value['row']) {
            expect(
              (row as Map).keys.toSet().difference({
                'CD',
                'CD_NM',
                'SA_CD',
                'SA_NM',
              }),
              isEmpty,
            );
          }
        }
      }
    },
  );
  test(
    'Bahrom exact partial dates chapel videos and unknown dates cannot fabricate recurrent teaching',
    () {
      for (final c in courses.where((c) => c.code == 'UA03011')) {
        final n = int.parse(c.section);
        if (n <= 43) {
          // 2026-11-23 사용자 결정: 월~금 8~9교시(19:00~21:00 슬롯)를 각 분반의
          // 교육기간(바롬 차수표, 미운영 주·공휴일 제외)에만 넣는다.
          expect(c.meetings, isNotEmpty, reason: c.codeAndSection);
          for (final m in c.meetings) {
            expect(c.period!.contains(m.teachingDate!), isTrue);
            expect([m.originalStartMinute, m.originalEndMinute], [1140, 1260]);
            expect(m.weekday, inInclusiveRange(1, 5));
          }
          expect(
            c.meetings.where(
              (m) =>
                  m.date!.compareTo('2026-09-21') >= 0 &&
                  m.date!.compareTo('2026-09-25') <= 0,
            ),
            isEmpty,
          );
        } else {
          expect(
            c.meetings,
            hasLength(
              n <= 49
                  ? 7
                  : n <= 53
                  ? 6
                  : 7,
            ),
          );
          expect(c.meetings.every((m) => m.date != null), true);
          if (n >= 50 && n <= 53) expect(c.remarks, contains('*11월에는 없는지'));
        }
      }
      for (final c in courses.where(
        (c) => c.code == '1111111' || c.code == '1111112',
      )) {
        // 대면 경건회 01~05분반만 9/16 개강부터 공식 교시로 확정한다(2026-11-23 사용자 결정).
        if ((c.code == '1111111' && int.parse(c.section) <= 5) ||
            c.code == '1111112') {
          expect(
            c.meetings
                    .map((m) => m.date!)
                    .reduce((a, b) => a.compareTo(b) < 0 ? a : b)
                    .compareTo('2026-09-16') >=
                0,
            isTrue,
          );
        } else {
          expect(c.meetings, isEmpty);
        }
      }
      expect(courses.where((c) => c.meetings.isNotEmpty), hasLength(1328));
    },
  );

  test(
    'all dated plans match original weekday clock classroom and official holiday replacements',
    () {
      // 수강신청 안내 PDF 144쪽 교시표: 1~6교시 75분 수업+15분 쉬는 시간=90분 슬롯,
      // 7~11교시 50분 수업+10분 쉬는 시간=60분 슬롯(다음 교시 시작까지).
      const publishedClock = {
        1: [540, 630],
        2: [630, 720],
        3: [720, 810],
        4: [810, 900],
        5: [900, 990],
        6: [990, 1080],
        7: [1080, 1140],
        8: [1140, 1200],
        9: [1200, 1260],
        10: [1260, 1320],
        11: [1320, 1380],
      };
      const holidayDates = {
        '2026-09-24',
        '2026-09-25',
        '2026-09-26',
        '2026-10-03',
        '2026-10-05',
        '2026-10-09',
      };
      const replacements = {
        '2026-12-08': 1,
        '2026-12-09': 5,
        '2026-12-10': 4,
        '2026-12-11': 5,
      };
      const bahromDates = {
        'monday': [
          '2026-09-07',
          '2026-09-14',
          '2026-09-21',
          '2026-09-28',
          '2026-10-12',
          '2026-10-26',
          '2026-11-02',
        ],
        'tuesday': [
          '2026-09-01',
          '2026-09-08',
          '2026-09-15',
          '2026-09-22',
          '2026-10-06',
          '2026-10-13',
        ],
        'friday': [
          '2026-09-04',
          '2026-09-11',
          '2026-09-18',
          '2026-10-02',
          '2026-10-16',
          '2026-10-30',
          '2026-11-06',
        ],
      };
      for (final c in courses.where((c) => c.meetings.isNotEmpty)) {
        final record = (raw['courses'] as List).singleWhere(
          (x) => x['sourceId'] == c.sourceId,
        );
        final native = record['sourceSnapshotSchedules'] as List;
        final seen = <String>{};
        for (final m in c.meetings) {
          final nativeDay = c.code == 'UA03011'
              ? m.weekday
              : replacements[m.date] ?? m.weekday;
          final original = native.where(
            (x) =>
                x['weekday'] == nativeDay &&
                x['startMinute'] == m.originalStartMinute &&
                x['endMinute'] == m.originalEndMinute &&
                x['classroom'] == m.classroom,
          );
          expect(original, isNotEmpty, reason: c.codeAndSection);
          expect(
            seen.add(
              '${m.date}/${m.originalStartMinute}/${m.originalEndMinute}/${m.classroom}',
            ),
            true,
          );
          expect(
            publishedClock.values.any((x) => x[0] == m.originalStartMinute),
            true,
          );
          expect(
            publishedClock.values.any((x) => x[1] == m.originalEndMinute),
            true,
          );
          // 교시 시작 + 연속 교시를 합친 끝(마지막 교시 슬롯 끝)이어야 하고,
          // 같은 날 같은 강의실의 구간은 60분 미만으로 붙어 있지 않다.
          expect(
            publishedClock.values.any((x) => x[0] == m.originalStartMinute),
            true,
          );
          expect(
            c.meetings.any(
              (o) =>
                  !identical(o, m) &&
                  o.date == m.date &&
                  o.classroom == m.classroom &&
                  o.originalStartMinute >= m.originalEndMinute &&
                  o.originalStartMinute - m.originalEndMinute < 60,
            ),
            false,
            reason: '${c.codeAndSection} ${m.date}',
          );
          if (c.code != 'UA03011') {
            expect(holidayDates.contains(m.date), false);
            expect(
              m.teachingDate!.isAfter(DateTime(2026, 12, 7))
                  ? replacements.containsKey(m.date)
                  : true,
              true,
            );
          }
        }
        if (c.code == 'UA03011' && int.parse(c.section) <= 43) {
          // 2026-11-23 사용자 결정으로 확정한 바롬 분반은 자기 교육기간 안에만 있다.
          for (final m in c.meetings) {
            expect(c.period!.contains(m.teachingDate!), isTrue);
          }
        } else if (c.code == 'UA03011') {
          final section = int.parse(c.section);
          final expected =
              bahromDates[section <= 49
                  ? 'monday'
                  : section <= 53
                  ? 'tuesday'
                  : 'friday']!;
          expect(c.meetings.map((m) => m.date).toSet(), expected.toSet());
          expect(
            c.sourceClassroom,
            record['publicEducationBySelection'][0]['education']['CLASS'].split(
              ' / ',
            )[1],
          );
        } else {
          for (final b in native) {
            final expectedDates = <String>{};
            for (
              var day = DateTime(2026, 9, 1);
              !day.isAfter(DateTime(2026, 12, 7));
              day = DateTime(day.year, day.month, day.day + 1)
            ) {
              final date = timetableDateKey(day);
              // 대면 경건회는 9/16 개강.
              final chapelBefore =
                  (c.code == '1111111' || c.code == '1111112') &&
                  date.compareTo('2026-09-16') < 0;
              if (day.weekday == b['weekday'] &&
                  !holidayDates.contains(date) &&
                  !chapelBefore) {
                expectedDates.add(date);
              }
            }
            for (final e in replacements.entries) {
              if (e.value == b['weekday']) {
                expectedDates.add(e.key);
              }
            }
            final actual = c.meetings
                .where(
                  (m) =>
                      (replacements[m.date] ?? m.weekday) == b['weekday'] &&
                      m.originalStartMinute == b['startMinute'] &&
                      m.originalEndMinute == b['endMinute'] &&
                      m.classroom == b['classroom'],
                )
                .map((m) => m.date)
                .toSet();
            expect(
              actual,
              expectedDates,
              reason: '${c.codeAndSection} native weekday ${b['weekday']}',
            );
          }
        }
      }
    },
  );
  test('석사학위연계 graduate courses taken after admission are not listed', () {
    // 학칙 제34조의2·시행세칙 제27조의12: 입학 후 대학원장 승인으로 듣는 대학원 과목.
    const removed = {
      'CH04006',
      'CH04014',
      'CD03084',
      'CD14312',
      'BH00073',
      'BH00074',
      'BH00076',
      'DT00044',
    };
    expect(courses.where((c) => removed.contains(c.code)), isEmpty);
    expect(courses.where((c) => c.remarks.contains('석사학위연계')), isEmpty);
  });
  for (final mode in [
    LectureMode.inPerson,
    LectureMode.liveOnline,
    LectureMode.video,
  ]) {
    test(
      '1328 published plans 21095 dates actual full sync roundtrip $mode',
      () {
        final values = <String, TimetableSyncValue>{};
        var count = 0;
        for (final c in courses) {
          if (c.meetings.isEmpty) continue;
          final saved = c.toTimetable(id: c.sourceId, mode: mode);
          expect(saved.isValid, true);
          expect(saved.defaultMode, mode);
          expect(saved.note, c.displayRemarks);
          if (c.code == 'UA03011' && int.parse(c.section) <= 43) {
            // 바롬 분반은 자기 교육기간(차수)을 기간으로 쓴다.
            expect(saved.period, c.period);
          } else {
            expect(saved.period!.start, DateTime(2026, 9, 1));
            expect(saved.period!.end, DateTime(2026, 12, 21));
          }
          for (final m in saved.meetings) {
            count++;
            expect(m.isValid, true);
            expect(saved.period!.contains(m.teachingDate!), true);
            expect(saved.modeOn(m, m.teachingDate!), mode);
          }
          final key = timetableCourseSyncKey(saved);
          values[key] = TimetableSyncValue(
            {...saved.toJson(), 'id': key},
            DateTime.utc(2026, 10, 8),
            'research',
          );
        }
        expect(count, 21095);
        expect(values, hasLength(1328));
        final doc = TimetableSyncDocument.records(
          courses: values,
          schemaVersion: 2,
        );
        final json =
            jsonDecode(jsonEncode(doc.toJson())) as Map<String, dynamic>;
        final restored = TimetableSyncDocument.fromJson(json);
        expect(restored.materializeClasses(), hasLength(1328));
        for (final c in restored.materializeClasses()) {
          expect(c.isValid, true);
          expect(c.toJson(), values[timetableCourseSyncKey(c)]!.value);
        }
      },
    );
  }
}
