import 'dart:convert';
import '../../support/source_fixture.dart';
import '../../support/file_asset_bundle.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/data/timetable_sync_document.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'CBNU frozen prior11 published reservations retain closure and unknown modes',
    () {
      const root = 'work/university-research/catalog-f/cbnu/';
      final raw =
          jsonDecode(
                fixtureFile(
                  'work/university-research/catalog-f/cbnu/current-whole-public-path-and-politics-partial-v3-20261009/prior11-current-asset-snapshot.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final dataset = UniversityDataset.fromJson(raw);
      expect(dataset.courses, hasLength(11));
      expect(raw['institutionId'], 'institution:academyinfo:0000030');
      expect(raw['wholeSchoolCourseCoverageComplete'], isFalse);
      expect(raw['completionClaim'], isFalse);
      expect(raw['campusName'], '본교');
      expect(
        dataset.courses.any((c) => c.code == '0912002' && c.section == '10'),
        isFalse,
      );
      final prior = UniversityDataset.fromJson(
        jsonDecode(
              fixtureFile(
                '${root}cbnu-main-2026-2.korean-track-partial-v1.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>,
      );
      for (final c in prior.courses) {
        final next = dataset.courses.singleWhere(
          (n) => n.sourceId == c.sourceId,
        );
        expect(
          next.meetings.map((m) => m.toJson()).toList(),
          c.meetings.map((m) => m.toJson()).toList(),
        );
      }
      expect(dataset.courses.map((c) => '${c.code}-${c.section}').toSet(), {
        '0932009-01',
        '0914002-19',
        '0923050-01',
        '0912002-04',
        '0922075-01',
        '0932010-02',
        '0921037-01',
        '0922006-01',
        '0934004-03',
        '5665084-01',
        '0914009-01',
      });
      expect(
        dataset.courses.fold<int>(0, (n, c) => n + c.meetings.length),
        435,
      );
      final expectedDates = {
        '0932009-01': 14,
        '0914002-19': 14,
        '0923050-01': 12,
        '0912002-04': 12,
        '0922075-01': 14,
        '0932010-02': 12,
        '0921037-01': 14,
        '0922006-01': 14,
        '0934004-03': 14,
        '5665084-01': 13,
        '0914009-01': 12,
      };
      for (final c in dataset.courses) {
        final key = '${c.code}-${c.section}';
        expect(c.credits, isNull);
        expect(c.departmentCredits, isEmpty);
        expect(
          c.meetings.map((m) => m.date).toSet(),
          hasLength(expectedDates[key]!),
        );
        for (final m in c.meetings) {
          expect(m.originalEndMinute - m.originalStartMinute, 50);
          expect(m.originalStartMinute % 60, 0);
          expect(m.originalEndMinute % 60, 50);
          expect(DateTime.parse(m.date!).weekday, m.weekday);
          expect(m.date!.compareTo('2026-09-01') >= 0, isTrue);
          expect(m.date!.compareTo('2026-12-06') <= 0, isTrue);
          expect({
            '2026-09-24',
            '2026-09-25',
            '2026-09-26',
            '2026-09-27',
            '2026-10-03',
            '2026-10-05',
            '2026-10-09',
          }, isNot(contains(m.date)));
        }
        final grouped = <String, List<ClassMeeting>>{};
        for (final m in c.meetings) {
          (grouped[m.date!] ??= []).add(m);
        }
        for (final sameDate in grouped.values) {
          expect(sameDate, hasLength(3));
          expect(
            sameDate[1].originalStartMinute - sameDate[0].originalEndMinute,
            10,
          );
          expect(
            sameDate[2].originalStartMinute - sameDate[1].originalEndMinute,
            10,
          );
        }
      }
      for (final mode in [
        LectureMode.inPerson,
        LectureMode.liveOnline,
        LectureMode.video,
      ]) {
        final originals = dataset.courses
            .map((c) => c.toTimetable(id: c.sourceId, mode: mode))
            .toList();
        final doc = TimetableSyncDocument.legacy(
          courses: originals,
          termNames: {},
          activeYear: 2026,
          activeSemester: '2',
        );
        final restored = TimetableSyncDocument.fromJson(
          jsonDecode(jsonEncode(doc.toJson())) as Map<String, dynamic>,
        ).materializeClasses();
        expect(restored, hasLength(11));
        final lookup = {for (final c in originals) c.sourceId: c};
        for (final c in restored) {
          final original = lookup[c.sourceId]!;
          expect(c.isValid, isTrue);
          expect(c.note, original.note);
          expect(c.note, contains('공개 주간 예약 계획, 실제 운영/날짜 미확인'));
          expect(
            c.note,
            contains(
              c.sourceId!.endsWith('/0921037-01') ||
                      c.sourceId!.endsWith('/0922006-01') ||
                      c.sourceId!.endsWith('/0934004-03') ||
                      c.sourceId!.endsWith('/5665084-01') ||
                      c.sourceId!.endsWith('/0914009-01')
                  ? '행정학과 1학년'
                  : '한국어트랙 가반',
            ),
          );
          expect(c.note, contains('12월 7~18일'));
          expect(
            c.meetings.map((m) => m.toJson()).toList(),
            original.meetings.map((m) => m.toJson()).toList(),
          );
          for (final m in c.meetings) {
            expect(c.modeOn(m, DateTime.parse(m.date!)), mode);
          }
        }
      }
    },
  );

  test(
    'CBNU lists every section printed in the department timetables',
    () async {
      final dataset = (await UniversityCatalog.load(
        bundle: FileAssetBundle(),
        university: 'cbnu',
      )).singleWhere((d) => d.universityId == 'cbnu');
      final byKey = {for (final c in dataset.courses) c.codeAndSection: c};
      // 국제학부 가반·나반 표 전체와 행정학과 0912002-10(#1912).
      const printed = <String, (String, int, List<int>, String, int)>{
        '0932009-01': ('손자영', 2, [10, 11, 12], 'N14동 202호', 14),
        '0914002-19': ('김달현', 3, [9, 10, 11, 12], 'E8-8-206(학연)', 14),
        '0923050-01': ('이소현', 5, [10, 11, 12], 'N14동 108호', 12),
        '0912002-04': ('안리경', 1, [15, 16, 17], 'N23동 204호', 12),
        '0922075-01': ('이주용', 2, [15, 16, 17], 'N14동 109호', 14),
        '0932010-02': ('박대아', 5, [14, 15, 16], 'N14동 203호', 12),
        '0922075-02': ('이주용', 3, [10, 11, 12], 'N14동 109호', 14),
        '0914002-20': ('방화룡', 4, [9, 10, 11, 12], 'E9-241(학연)', 13),
        '0932010-03': ('양가영', 5, [10, 11, 12], 'N14동 206호', 12),
        '0912002-05': ('전소영', 1, [15, 16, 17], 'N13동 502호', 12),
        '0932009-02': ('박현주', 3, [14, 15, 16], 'N14동 203호', 14),
        '0923050-02': ('이소현', 5, [14, 15, 16], 'N14동 109호', 12),
        '0912002-10': ('김보현', 2, [15, 16, 17], 'N23-205', 14),
      };
      for (final MapEntry(:key, value: (professor, weekday, hours, room, days))
          in printed.entries) {
        final course = byKey[key]!;
        expect(course.professor, professor, reason: key);
        expect(course.meetings, hasLength(hours.length * days), reason: key);
        expect(
          {
            for (final m in course.meetings)
              (
                m.weekday,
                m.originalStartMinute,
                m.originalEndMinute,
                m.classroom,
              ),
          },
          {for (final h in hours) (weekday, h * 60, h * 60 + 50, room)},
          reason: key,
        );
        expect(
          course.toTimetable(id: key, mode: LectureMode.inPerson).isValid,
          isTrue,
          reason: key,
        );
      }
      final section10 = byKey['0912002-10']!;
      expect(section10.title, '글쓰기와 발표');
      expect(section10.departments, ['행정학과']);
      // 학교 폐강 목록에 있는 분반도 원문대로 싣고 비고에 알린다.
      expect(section10.departmentRemarks['행정학과'], contains('폐강 목록'));
    },
  );
}
