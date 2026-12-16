import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/data/timetable_sync_document.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _mon = ClassMeeting(
  id: 'mon',
  weekday: 1,
  startMinute: 540,
  endMinute: 600,
);
const _wed = ClassMeeting(
  id: 'wed',
  weekday: 3,
  startMinute: 540,
  endMinute: 600,
);

TimetableClass _course({
  String id = 'course',
  List<ClassMeeting> meetings = const [_mon, _wed],
  LectureMode mode = LectureMode.inPerson,
  String? sourceId,
}) => TimetableClass(
  id: id,
  title: '자료구조',
  meetings: meetings,
  academicYear: 2026,
  semester: '2',
  defaultMode: mode,
  sourceId: sourceId,
  sourceType: sourceId == null ? 'manual' : 'universityDataset',
  period: TimetablePeriod(
    start: DateTime(2026, 9, 1),
    end: DateTime(2026, 12, 20),
  ),
);

// Thursday, another week and after the course period ends.
const _exam = ClassExam(
  date: '2026-12-24',
  startMinute: 600,
  endMinute: 720,
  classroom: '대강당',
);

List<DateTime> _days(DateTime from, int count) => [
  for (var i = 0; i < count; i++) DateTime(from.year, from.month, from.day + i),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('domain', () {
    final course = _course().withExam('mon/2026-10-19', _exam);

    test('an exam replaces only the chosen occurrence', () {
      final week = classOccurrences([course], _days(DateTime(2026, 10, 19), 7));
      expect(week.map((o) => o.meeting.id), ['wed']);
      final other = classOccurrences([
        course,
      ], _days(DateTime(2026, 10, 26), 7));
      expect(other.map((o) => o.meeting.id), ['mon', 'wed']);
    });

    test('the exam appears on its own date, outside the period', () {
      final exam = classOccurrences([course], [DateTime(2026, 12, 24)]).single;
      expect(exam.mode, LectureMode.exam);
      expect(exam.start, DateTime(2026, 12, 24, 10));
      expect(exam.end, DateTime(2026, 12, 24, 12));
      expect(exam.meeting.classroom, '대강당');
      expect(exam.examKey, 'mon/2026-10-19');
      expect(exam.id, 'timetable/course/exam/mon/2026-10-19');
      expect(lectureModeLabel(exam.mode), '시험');
    });

    test('restoring or choosing another mode brings the class back', () {
      final restored = course.withExam('mon/2026-10-19', null);
      expect(restored.exams, isEmpty);
      expect(
        classOccurrences([restored], [DateTime(2026, 10, 19)]).single.mode,
        LectureMode.inPerson,
      );
      final video = course.withOverride(
        _mon,
        DateTime(2026, 10, 19),
        LectureMode.video,
      );
      expect(video.exams, isEmpty);
      expect(
        classOccurrences(
          [video],
          [DateTime(2026, 10, 19)],
          includeUnscheduled: true,
        ).single.mode,
        LectureMode.video,
      );
      expect(classOccurrences([video], [DateTime(2026, 12, 24)]), isEmpty);
    });

    test(
      'an exam replaces a cancelled-or-video override of that occurrence',
      () {
        final changed = _course()
            .withOverride(_mon, DateTime(2026, 10, 19), LectureMode.cancelled)
            .withExam('mon/2026-10-19', _exam);
        expect(changed.overrides, isEmpty);
        expect(changed.modeOn(_mon, DateTime(2026, 10, 19)), LectureMode.exam);
      },
    );

    test('non in-person and untimed courses take exams', () {
      final video = _course(
        mode: LectureMode.video,
      ).withExam('mon/2026-10-19', _exam);
      expect(classOccurrences([video], [DateTime(2026, 12, 24)]), hasLength(1));
      final untimed = _course(
        meetings: const [],
        sourceId: 'X-1',
      ).withExam('/a', _exam);
      expect(untimed.isValid, isTrue);
      // Two exams on one date keep their own entries.
      final two = untimed.withExam(
        '/b',
        const ClassExam(date: '2026-12-24', startMinute: 840, endMinute: 900),
      );
      expect(two.isValid, isTrue);
      expect(classOccurrences([two], [DateTime(2026, 12, 24)]), hasLength(2));
      final moved = two.withExam(
        '/a',
        const ClassExam(date: '2026-12-21', startMinute: 540, endMinute: 600),
      );
      expect(moved.exams.keys, ['/b', '/a']);
      expect(
        classOccurrences([moved], [DateTime(2026, 12, 21)]).single.examKey,
        '/a',
      );
      expect(untimed.withExam('/', _exam).isValid, isFalse);
    });

    test('invalid exams and exam as a plain mode are rejected', () {
      for (final exam in const [
        ClassExam(date: '2026-12-24', startMinute: 600, endMinute: 600),
        ClassExam(date: '2026-12-24', startMinute: 660, endMinute: 600),
        ClassExam(date: '2026-12-32', startMinute: 540, endMinute: 600),
      ]) {
        expect(_course().withExam('mon/2026-10-19', exam).isValid, isFalse);
      }
      // A key that is not an occurrence of the class.
      expect(_course().withExam('mon/2026-10-20', _exam).isValid, isFalse);
      expect(_course(mode: LectureMode.exam).isValid, isFalse);
      expect(
        _course()
            .withOverride(_mon, DateTime(2026, 10, 19), LectureMode.exam)
            .isValid,
        isFalse,
      );
    });

    test('moving or removing a block keeps its exams as added exams', () {
      final kept = examsForMeetings(const [
        ClassMeeting(id: 'mon', weekday: 2, startMinute: 540, endMinute: 600),
      ], course.exams);
      expect(kept, {'/mon/2026-10-19': isA<ClassExam>()});
      // Exams of two removed occurrences on the same date both survive.
      final twice = course.withExam(
        'wed/2026-10-21',
        const ClassExam(date: '2026-12-24', startMinute: 840, endMinute: 900),
      );
      final both = examsForMeetings(const [], twice.exams);
      expect(both.keys.toSet(), {'/mon/2026-10-19', '/wed/2026-10-21'});
      expect(
        _course(
          meetings: const [],
          sourceId: 'X-1',
        ).withExam('/x', _exam).isValid,
        isTrue,
      );
      expect(examsForMeetings(const [_mon], course.exams).keys, [
        'mon/2026-10-19',
      ]);
    });

    test('a class without exams keeps its earlier JSON', () {
      expect(_course().toJson().containsKey('exams'), isFalse);
      final json = course.toJson();
      expect(TimetableClass.fromJson(json).toJson(), json);
    });
  });

  group('sync document', () {
    TimetableSyncDocument doc(
      TimetableClass course, {
      DateTime? at,
      String device = 'a',
      int version = 1,
    }) => TimetableSyncDocument.records(
      schemaVersion: version,
      courses: {
        timetableCourseSyncKey(course): TimetableSyncValue(
          course.toJson(),
          at ?? DateTime.utc(2026, 10, 1),
          device,
        ),
      },
    );

    test('exams raise the schema to 3 and older versions reject them', () {
      final withExam = doc(_course().withExam('mon/2026-10-19', _exam));
      expect(withExam.schemaVersion, 3);
      final json = withExam.toJson();
      expect(TimetableSyncDocument.fromJson(json).sameAs(withExam), isTrue);
      expect(
        () => TimetableSyncDocument.fromJson({...json, 'schemaVersion': 2}),
        throwsFormatException,
      );
      // Documents without exams are unchanged for older clients.
      expect(doc(_course()).schemaVersion, lessThan(3));
    });

    test('a version 3 document stays 3 after its last exam is removed', () {
      final withExam = doc(_course().withExam('mon/2026-10-19', _exam));
      final removed = withExam.recordChanges(
        before: [_course().withExam('mon/2026-10-19', _exam)],
        after: [_course()],
        beforeNames: const {},
        afterNames: const {},
        beforePeriods: const {},
        afterPeriods: const {},
        changedAt: DateTime.utc(2026, 10, 2),
        deviceId: 'a',
      );
      expect(removed.schemaVersion, 3);
    });

    test('merge order does not decide whether an exam survives', () {
      final withExam = _course().withExam('mon/2026-10-19', _exam);
      final other = _course(id: 'other').withExam('mon/2026-10-26', _exam);
      TimetableSyncDocument docOf(
        List<TimetableClass> courses,
        DateTime at,
        String device,
        int version,
      ) => TimetableSyncDocument.records(
        schemaVersion: version,
        courses: {
          for (final c in courses)
            timetableCourseSyncKey(c): TimetableSyncValue(
              c.toJson(),
              at,
              device,
            ),
        },
      );
      final older = docOf([withExam], DateTime.utc(2026, 10, 1), 'a', 3);
      final unrelated = docOf([other], DateTime.utc(2026, 10, 2), 'c', 3);
      final renamed = TimetableClass.fromJson({
        ..._course().toJson(),
        'title': '새 이름',
      });
      final preExam = docOf([renamed], DateTime.utc(2026, 10, 5), 'b', 2);
      for (final merged in [
        unrelated.merge(preExam).merge(older),
        preExam.merge(unrelated).merge(older),
        older.merge(preExam).merge(unrelated),
      ]) {
        final course = merged.materializeClasses().firstWhere(
          (c) => c.id == 'course',
        );
        expect(course.title, '새 이름');
        expect(course.exams.keys, ['mon/2026-10-19']);
      }
    });

    test('a newer edit from a pre-exam writer keeps the exams', () {
      final ours = doc(_course().withExam('mon/2026-10-19', _exam), version: 3);
      final renamed = TimetableClass.fromJson({
        ..._course().toJson(),
        'title': '새 이름',
      });
      final theirs = doc(renamed, at: DateTime.utc(2026, 10, 5), device: 'b');
      for (final merged in [ours.merge(theirs), theirs.merge(ours)]) {
        final course = merged.materializeClasses().single;
        expect(course.title, '새 이름');
        expect(course.exams.keys, ['mon/2026-10-19']);
        expect(merged.schemaVersion, 3);
      }
    });

    test('a version 3 writer that removed the exam is respected', () {
      final ours = doc(_course().withExam('mon/2026-10-19', _exam), version: 3);
      final theirs = doc(
        _course()
            .withExam('mon/2026-10-19', _exam)
            .withExam('mon/2026-10-19', null),
        at: DateTime.utc(2026, 10, 5),
        device: 'b',
        version: 3,
      );
      expect(ours.merge(theirs).materializeClasses().single.exams, isEmpty);
      expect(theirs.merge(ours).materializeClasses().single.exams, isEmpty);
    });
  });

  group('store', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('exams persist across restart and are cleared on restore', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = TimetableStore(prefs);
      await store.save(_course());
      await store.setExam('course', 'mon/2026-10-19', _exam);
      final restarted = TimetableStore(prefs);
      expect(restarted.loadError, isNull);
      expect(
        restarted.classes.single.exams['mon/2026-10-19']?.classroom,
        '대강당',
      );
      expect(restarted.syncDocument().schemaVersion, 3);

      await restarted.setExam('course', 'mon/2026-10-19', null);
      expect(TimetableStore(prefs).classes.single.exams, isEmpty);
    });

    test('an invalid exam is not saved', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = TimetableStore(prefs);
      await store.save(_course());
      await expectLater(
        store.setExam(
          'course',
          'mon/2026-10-19',
          const ClassExam(date: '2026-12-24', startMinute: 720, endMinute: 600),
        ),
        throwsArgumentError,
      );
      expect(store.classes.single.exams, isEmpty);
    });
  });
}
