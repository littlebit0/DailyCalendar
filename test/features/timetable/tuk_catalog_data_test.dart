import 'dart:convert';
import '../../support/source_fixture.dart';
import 'package:crypto/crypto.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/data/timetable_sync_document.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:flutter_test/flutter_test.dart';

const directory = 'work/university-research/catalog-n';
Map<String, dynamic> read(String f) {
  final match = RegExp(
    r'^tuk-(first|unknown)-2026-2\.published-regular',
  ).firstMatch(f);
  final path = match == null
      ? '$directory/$f'
      : 'assets/timetable/tuk-${match[1]}-2026-2.json';
  return jsonDecode(fixtureFile(path).readAsStringSync())
      as Map<String, dynamic>;
}

void main() {
  test('TUK integrated identity rejects another university campus', () {
    for (final id in [
      'institution:academyinfo:0000247',
      'academyinfo:0000247',
    ]) {
      final profile = AcademicProfile(
        universityId: id,
        universityName: '한국공학대학교',
        schoolKind: 'fourYear',
      );
      expect(profile.timetableUniversity, 'tuk');
      expect(profile.timetableCampus, 'first');
      expect(
        AcademicProfile(
          universityId: id,
          universityName: '한국공학대학교',
          schoolKind: 'fourYear',
          campusId: 'academyinfo:0000117',
        ).timetableSupported,
        isFalse,
      );
    }
  });
  final audit = read('tuk-published-regular-1346-v2-next-audit-20261008.json');
  final raw = [
    for (final e in audit['datasets'] as List)
      ...read(e['file'])['courses'] as List,
  ];
  final courses = [
    for (final e in audit['datasets'] as List)
      ...UniversityDataset.fromJson(read(e['file'])).courses,
  ];
  test(
    '1466 native education lossless with physical campus evidence separate',
    () {
      // 2026-11-23 사용자 결정: 9/8 공개 폐강 목록 35강좌도 7월 원표 그대로 넣는다.
      expect(courses, hasLength(1466));
      for (final e in audit['datasets'] as List) {
        expect(
          sha256
              .convert(fixtureFile('$directory/${e['file']}').readAsBytesSync())
              .toString(),
          e['sha256'],
        );
      }
      for (final a
          in read('tuk-research-safe-snapshot-candidates.json')['courses']
              as List) {
        final b = raw.singleWhere((b) => b['sourceId'] == a['sourceId']) as Map;
        for (final k in a.keys) {
          if (![
            'campus',
            'researchOnly',
            'productionRegistered',
            'scheduleStatus',
            'schedules',
            'departmentRemarks',
            // 2026-11-23 확정으로 보류 사유·투영 표시·안내문을 갱신했다.
            'individualBlockingReasons',
            'sourceEducation',
            'remarks',
          ].contains(k)) {
            expect(b[k], a[k]);
          }
        }
        expect(b['sourceSnapshotSchedules'], a['schedules']);
        expect(b['sourceDepartmentRemarks'], a['departmentRemarks']);
        expect(b['sourceCampusPreparationAlias'], 'main');
        for (final e in (a['departmentRemarks'] as Map).entries) {
          expect(b['departmentRemarks'][e.key], startsWith(e.value));
        }
      }
      expect(courses.where((c) => c.campus == 'first'), hasLength(848));
      expect(courses.where((c) => c.campus == 'unknown'), hasLength(618));
    },
  );
  for (final mode in [
    LectureMode.inPerson,
    LectureMode.liveOnline,
    LectureMode.video,
  ]) {
    test('1449 dated school plans actual sync roundtrip $mode', () {
      final values = <String, TimetableSyncValue>{};
      var count = 0;
      for (final c in courses) {
        if (c.meetings.isEmpty) {
          continue;
        }
        final saved = c.toTimetable(id: c.sourceId, mode: mode);
        expect(saved.isValid, isTrue);
        expect(saved.period!.end, DateTime(2026, 12, 22));
        expect(saved.note, contains('통합정보시스템'));
        final source =
            raw.singleWhere((b) => b['sourceId'] == c.sourceId) as Map;
        // 2026-11-23 사용자 결정: 원격·온라인강좌 슬롯도 원문 시각으로 확정한다.
        final snapshot = source['sourceSnapshotSchedules'] as List;
        final blocks = snapshot.isNotEmpty
            ? snapshot
            : source['snapshotActualSlotCandidates'] as List;
        final seen = <String>{};
        for (final m in saved.meetings) {
          count++;
          final date = m.date!;
          expect(
            date.compareTo('2026-09-01') >= 0 &&
                date.compareTo('2026-12-07') <= 0,
            isTrue,
          );
          expect(
            date.compareTo('2026-10-20') >= 0 &&
                date.compareTo('2026-10-26') <= 0,
            isFalse,
          );
          expect(
            [
              '2026-09-24',
              '2026-09-25',
              '2026-09-26',
              '2026-10-03',
              '2026-10-05',
              '2026-10-09',
            ].contains(date),
            isFalse,
          );
          // 현장연구·사회봉사는 스냅샷 후보가 없어 원문 강의시간 칸만 비교한다.
          final b = blocks.isEmpty
              ? null
              : blocks.singleWhere(
                  (b) =>
                      b['weekday'] == m.weekday &&
                      b['startMinute'] == m.originalStartMinute &&
                      b['endMinute'] == m.originalEndMinute &&
                      b['classroom'] == m.classroom,
                );
          if (b == null) {
            expect(source['sourceSchedule'], contains(m.classroom));
          }
          expect(
            saved.modeOn(m, m.teachingDate!),
            b?['deliveryMode'] == 'liveOnline' ? LectureMode.liveOnline : mode,
          );
          expect(
            seen.add(
              '$date/${m.originalStartMinute}/${m.originalEndMinute}/${m.classroom}',
            ),
            isTrue,
          );
        }
        values[timetableCourseSyncKey(saved)] = TimetableSyncValue(
          {...saved.toJson(), 'id': timetableCourseSyncKey(saved)},
          DateTime.utc(2026, 10, 8),
          'research',
        );
      }
      expect(values, hasLength(1449));
      expect(count, 21893);
      final doc = TimetableSyncDocument.records(
        courses: values,
        schemaVersion: 2,
      );
      final restored = TimetableSyncDocument.fromJson(
        jsonDecode(jsonEncode(doc.toJson())) as Map<String, dynamic>,
      );
      for (final c in restored.materializeClasses()) {
        expect(c.isValid, isTrue);
        expect(c.toJson(), values[timetableCourseSyncKey(c)]!.value);
        expect(c.note, contains('공식 이수구분'));
        expect(c.note, isNot(contains('최종 활성')));
      }
    });
  }
  test(
    'online uncertainty and source native labels survive in user-visible notes',
    () {
      final partial = audit['partialOnlineScope'] as List;
      expect(partial, hasLength(10));
      for (final x in partial) {
        final c = courses.singleWhere((c) => c.sourceId == x['sourceId']);
        final source =
            raw.singleWhere((b) => b['sourceId'] == c.sourceId) as Map;
        expect(c.hasSchedulableMeetings, isTrue, reason: c.sourceId);
        expect(
          c.meetings
              .map((m) => '${m.weekday}/${m.originalStartMinute}')
              .toSet(),
          {
            for (final b in source['snapshotActualSlotCandidates'] as List)
              '${b['weekday']}/${b['startMinute']}',
          },
        );
        expect(c.remarks, isNot(contains('미반영 사유')));
      }
      for (final c in courses) {
        expect(
          RegExp(r'[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}').hasMatch(c.remarks),
          isFalse,
        );
      }
    },
  );

  test('원문 교시·시각 쌍이 수업운영에 관한 규정 제3조 제1항 교시표와 일치', () {
    // 근거: 수업운영에 관한 규정 제3조 제1항(강의시간 50분, 교시별 시간표),
    // https://rule.tukorea.ac.kr/lmxsrv/law/lawFullView.do?SEQ=116 (2026-10-24 조회).
    // 학칙·학칙시행세칙에는 교시·쉬는 시간 조문이 없다.
    const periods = {
      1: ['09:30', '10:20'],
      2: ['10:30', '11:20'],
      3: ['11:30', '12:20'],
      4: ['12:30', '13:20'],
      5: ['13:30', '14:20'],
      6: ['14:30', '15:20'],
      7: ['15:30', '16:20'],
      8: ['16:30', '17:20'],
      9: ['17:25', '18:15'],
      10: ['18:15', '19:05'],
      11: ['19:05', '19:55'],
      12: ['20:00', '20:50'],
      13: ['20:50', '21:40'],
      14: ['21:40', '22:30'],
    };
    final block = RegExp(r'\[(\d+)(?:~(\d+))?\]\s*(\d\d:\d\d)~(\d\d:\d\d)');
    var checked = 0;
    for (final c in raw) {
      for (final m in block.allMatches(c['sourceSchedule'] as String)) {
        final first = int.parse(m[1]!);
        final last = int.parse(m[2] ?? m[1]!);
        expect(periods[first]![0], m[3], reason: '${c['sourceId']}');
        expect(periods[last]![1], m[4], reason: '${c['sourceId']}');
        checked++;
      }
    }
    expect(checked, 1785);
  });
}
