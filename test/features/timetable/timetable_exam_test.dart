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

final _sourceKey = timetableCourseSyncKey(_course(sourceId: 'smu/1', id: 'x'));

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

    test('an exam on one block replaces the whole class day (#1277)', () {
      const later = ClassMeeting(
        id: 'mon2',
        weekday: 1,
        startMinute: 660,
        endMinute: 720,
      );
      final monday = DateTime(2026, 10, 19);
      final twoBlocks = _course(
        meetings: const [_mon, later, _wed],
      ).withOverride(later, monday, LectureMode.video);
      final withExam = twoBlocks.withExam(
        'mon/2026-10-19',
        const ClassExam(date: '2026-10-19', startMinute: 540, endMinute: 600),
      );
      expect(withExam.overrides, isEmpty);
      expect(withExam.modeOn(later, monday), LectureMode.exam);
      final day = classOccurrences([withExam], [monday]);
      expect(day.map((o) => o.examKey), ['mon/2026-10-19']);
      // An added exam on a class day stays apart from the merged class.
      final added = twoBlocks
          .withOverride(later, monday, null)
          .withExam(
            '/a',
            const ClassExam(
              date: '2026-10-19',
              startMinute: 800,
              endMinute: 860,
            ),
          );
      final merged = mergeClassDays(classOccurrences([added], [monday]));
      expect(merged.map((o) => o.examKey), [null, '/a']);
      expect(merged.first.meetings.map((m) => m.id), ['mon', 'mon2']);
      // A mode change on any block ends the day's exam.
      final restored = withExam.withOverride(later, monday, null);
      expect(restored.exams, isEmpty);
      expect(classOccurrences([restored], [monday]).length, 2);
    });

    test('only an exam replacing a current class day clears its changes', () {
      const later = ClassMeeting(
        id: 'mon2',
        weekday: 1,
        startMinute: 660,
        endMinute: 720,
      );
      final monday = DateTime(2026, 10, 19);
      const exam = ClassExam(
        date: '2026-10-19',
        startMinute: 540,
        endMinute: 600,
      );
      const edited = ClassExam(
        date: '2026-10-19',
        startMinute: 560,
        endMinute: 620,
        classroom: 'B101',
      );
      final base = _course(meetings: const [_mon, later, _wed]);
      // An exam made for block 'mon', which was then removed from the class.
      TimetableClass orphaned() => TimetableClass.fromJson({
        ...base.withExam('mon/2026-10-19', exam).toJson(),
        'meetings': [later.toJson(), _wed.toJson()],
      }).withOverride(later, monday, LectureMode.cancelled);
      final standalone = base
          .withExam('/a', exam)
          .withOverride(later, monday, LectureMode.cancelled);

      for (final (name, course, key) in [
        ('orphaned', orphaned(), 'mon/2026-10-19'),
        ('standalone', standalone, '/a'),
      ]) {
        expect(course.replacesOccurrence(key), isFalse, reason: name);
        for (final (step, value) in [('edit', edited), ('delete', null)]) {
          final next = course.withExam(key, value);
          expect(next.overrides, course.overrides, reason: '$name $step');
          expect(next.modeOn(later, monday), LectureMode.cancelled);
          expect(next.exams.containsKey(key), value != null);
        }
        // Adding another standalone exam on that day keeps the change too.
        expect(
          course.overrides,
          containsPair('mon2/2026-10-19', LectureMode.cancelled),
        );
        expect(
          course.withExam('/b', exam).overrides,
          course.overrides,
          reason: '$name add',
        );
      }

      // An exam replacing a current class day clears the day's changes when
      // it is added or edited, and deleting it brings the class day back.
      final changed = base.withOverride(later, monday, LectureMode.video);
      final added = changed.withExam('mon/2026-10-19', exam);
      expect(added.overrides, isEmpty);
      expect(added.modeOn(later, monday), LectureMode.exam);
      final reEdited = added.withExam('mon/2026-10-19', edited);
      expect(reEdited.overrides, isEmpty);
      expect(reEdited.exams['mon/2026-10-19']!.classroom, 'B101');
      final removed = reEdited.withExam('mon/2026-10-19', null);
      expect(removed.exams, isEmpty);
      expect(removed.modeOn(later, monday), LectureMode.inPerson);
      expect(classOccurrences([removed], [monday]).length, 2);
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
      // Keys that name no occurrence at all.
      for (final key in ['mon', 'mon/2026-10', '/', 'a/b/2026-10-19']) {
        expect(_course().withExam(key, _exam).isValid, isFalse, reason: key);
      }
      expect(_course(mode: LectureMode.exam).isValid, isFalse);
      expect(
        _course()
            .withOverride(_mon, DateTime(2026, 10, 19), LectureMode.exam)
            .isValid,
        isFalse,
      );
    });

    test('moving or removing a block keeps its exams as added exams', () {
      const tue = ClassMeeting(
        id: 'mon',
        weekday: 2,
        startMinute: 540,
        endMinute: 600,
      );
      final moved = TimetableClass.fromJson({
        ...course.toJson(),
        'meetings': [tue.toJson(), _wed.toJson()],
      });
      expect(moved.isValid, isTrue);
      expect(moved.replacesOccurrence('mon/2026-10-19'), isFalse);
      // The moved class still meets on Tuesday and the exam still shows.
      final week = classOccurrences([moved], _days(DateTime(2026, 10, 19), 7));
      expect(week.any((o) => o.date == DateTime(2026, 10, 20)), isTrue);
      expect(
        classOccurrences([moved], [DateTime(2026, 12, 24)]).single.examKey,
        'mon/2026-10-19',
      );
      // Back on Monday the same key replaces that occurrence again.
      expect(course.replacesOccurrence('mon/2026-10-19'), isTrue);
      expect(course.replacesOccurrence('/x'), isFalse);
      // Exams of two removed occurrences, even on the same date, both show.
      final untimed = TimetableClass.fromJson({
        ...course
            .withExam(
              'wed/2026-10-21',
              const ClassExam(
                date: '2026-12-24',
                startMinute: 840,
                endMinute: 900,
              ),
            )
            .toJson(),
        'meetings': <Object>[],
        'sourceId': 'X-1',
        'sourceType': 'universityDataset',
      });
      expect(untimed.isValid, isTrue);
      expect(
        classOccurrences([untimed], [DateTime(2026, 12, 24)]),
        hasLength(2),
      );
    });

    test('a class without exams keeps its earlier JSON', () {
      expect(_course().toJson().containsKey('exams'), isFalse);
      final json = course.toJson();
      expect(TimetableClass.fromJson(json).toJson(), json);
    });
  });

  group('sync document', () {
    TimetableSyncDocument change(
      TimetableSyncDocument doc,
      List<TimetableClass> before,
      List<TimetableClass> after,
      int day,
      String device,
    ) => doc.recordChanges(
      before: before,
      after: after,
      beforeNames: const {},
      afterNames: const {},
      beforePeriods: const {},
      afterPeriods: const {},
      changedAt: DateTime.utc(2026, 10, day),
      deviceId: device,
    );
    final withExam = _course().withExam('mon/2026-10-19', _exam);
    final renamed = TimetableClass.fromJson({
      ..._course().toJson(),
      'title': '새 이름',
    });
    Map<String, Object?> json(Map<String, ClassExam> exams) =>
        exams.map((k, v) => MapEntry(k, v.toJson()));
    TimetableClass only(TimetableSyncDocument doc) =>
        doc.materializeClasses().single;

    test('exams are their own register and raise the schema to 3', () {
      final doc = change(const TimetableSyncDocument(), [], [withExam], 1, 'a');
      expect(doc.schemaVersion, 3);
      expect(
        (doc.courses.values.single.value as Map).containsKey('exams'),
        isFalse,
      );
      expect(only(doc).exams.keys, ['mon/2026-10-19']);
      final json = doc.toJson();
      expect(TimetableSyncDocument.fromJson(json).sameAs(doc), isTrue);
      expect(
        () => TimetableSyncDocument.fromJson({...json, 'schemaVersion': 2}),
        throwsFormatException,
      );
      // Documents without exams are unchanged for older clients.
      final plain = change(
        const TimetableSyncDocument(),
        [],
        [_course()],
        1,
        'a',
      );
      expect(plain.schemaVersion, lessThan(3));
      expect(plain.toJson().containsKey('courseExams'), isFalse);
    });

    test('removing the last exam leaves a deletion and version 3', () {
      final added = change(
        const TimetableSyncDocument(),
        [],
        [withExam],
        1,
        'a',
      );
      final removed = change(added, [withExam], [_course()], 2, 'a');
      expect(removed.schemaVersion, 3);
      expect(removed.courseExams.values.single.value, isNull);
      expect(only(removed).exams, isEmpty);
    });

    test('a later deletion wins in every merge order', () {
      final a = change(const TimetableSyncDocument(), [], [withExam], 1, 'a');
      final b = change(a, [withExam], [_course()], 2, 'b');
      // A device that did not know the exam renames the class later.
      final c = change(
        change(const TimetableSyncDocument(), [], [_course()], 1, 'c'),
        [_course()],
        [renamed],
        3,
        'c',
      );
      for (final merged in [
        a.merge(c).merge(b),
        a.merge(b).merge(c),
        c.merge(a).merge(b),
        b.merge(c).merge(a),
      ]) {
        expect(only(merged).title, '새 이름');
        expect(only(merged).exams, isEmpty);
      }
    });

    test('a later edit that did not know the exam keeps it in every order', () {
      final older = change(
        const TimetableSyncDocument(),
        [],
        [withExam],
        1,
        'a',
      );
      final other = _course(id: 'other').withExam('mon/2026-10-26', _exam);
      final unrelated = change(
        const TimetableSyncDocument(),
        [],
        [other],
        2,
        'c',
      );
      final preExam = change(
        change(const TimetableSyncDocument(), [], [_course()], 1, 'b'),
        [_course()],
        [renamed],
        5,
        'b',
      );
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

    test(
      'a course added again drops exams left from before it was deleted',
      () {
        final base = change(
          const TimetableSyncDocument(),
          [],
          [_course()],
          1,
          'a',
        );
        final exam = change(base, [_course()], [withExam], 3, 'a');
        final deleted = change(base, [_course()], [], 2, 'b');
        final merged = deleted.merge(exam);
        expect(merged.materializeClasses(), isEmpty);
        final readded = change(merged, [], [_course()], 4, 'b');
        expect(
          readded.examResets.values.single.changedAt,
          DateTime.utc(2026, 10, 4),
        );
        expect(only(readded).exams, isEmpty);
      },
    );

    test('an exam arriving after the course was added again stays out', () {
      final base = change(
        const TimetableSyncDocument(),
        [],
        [_course()],
        1,
        'a',
      );
      final exam = change(base, [_course()], [withExam], 2, 'a');
      final deleted = change(base, [_course()], [], 3, 'b');
      final readded = change(deleted, [], [_course()], 4, 'b');
      expect(
        readded.examResets.values.single.changedAt,
        DateTime.utc(2026, 10, 4),
      );
      expect(only(readded.merge(exam)).exams, isEmpty);
      expect(only(exam.merge(readded)).exams, isEmpty);
      // A course added for the first time leaves documents without exams alone.
      final fresh = change(
        const TimetableSyncDocument(),
        [],
        [_course()],
        1,
        'c',
      );
      expect(fresh.courseExams, isEmpty);
      expect(fresh.examResets, isEmpty);
    });

    // Every time order of one device adding an exam, another deleting the
    // class and adding it back, with the deleting device having seen the exam
    // or not, merged in every order: an exam shows only on a live class and
    // only when it is newer than the class's last deletion or re-add.
    test('exam, deletion and re-add converge in every order', () {
      final base = change(
        const TimetableSyncDocument(),
        [],
        [_course()],
        1,
        'a',
      );
      List<List<T>> orders<T>(List<T> items) => items.length <= 1
          ? [items]
          : [
              for (final item in items)
                for (final rest in orders([...items]..remove(item)))
                  [item, ...rest],
            ];
      for (final readd in [false, true]) {
        for (final sees in [false, true]) {
          for (final times in orders([2, 3, 4])) {
            final tExam = times[0], tDelete = times[1], tReadd = times[2];
            if (readd && tReadd < tDelete) continue;
            final exam = change(base, [_course()], [withExam], tExam, 'a');
            // Device b deletes (and maybe adds back) the class, having merged
            // device a's document first when [sees] and the exam came earlier.
            var b = base;
            void act(int time, List<TimetableClass> after) {
              if (sees && tExam < time) b = b.merge(exam);
              b = change(b, b.materializeClasses(), after, time, 'b');
            }

            act(tDelete, []);
            if (readd) act(tReadd, [_course()]);
            // Device c never synced and adds the class itself after the deletion.
            final c = change(
              const TimetableSyncDocument(),
              [],
              [_course()],
              tReadd,
              'c',
            );
            final restart = readd ? tReadd : tDelete;
            final label =
                'readd=$readd sees=$sees exam=$tExam '
                'delete=$tDelete readd=$tReadd';
            if (!readd) {
              // c's first add starts no new history: only the deletion counts.
              for (final merged in [
                exam.merge(b).merge(c),
                c.merge(b).merge(exam),
                b.merge(c).merge(exam),
              ]) {
                if (tReadd < tDelete) continue;
                expect(
                  only(merged).exams.isNotEmpty,
                  tExam > tDelete,
                  reason: '$label fresh add',
                );
              }
            }
            for (final merged in [exam.merge(b), b.merge(exam)]) {
              final classes = merged.materializeClasses();
              expect(classes.length, readd ? 1 : 0, reason: label);
              if (readd) {
                expect(
                  classes.single.exams.isNotEmpty,
                  tExam > restart,
                  reason: label,
                );
              }
              // Older clients never receive a document with a live exam.
              if (merged.courseExams.values.any((r) => r.value != null)) {
                expect(merged.schemaVersion, 3, reason: label);
              }
            }
          }
        }
      }
    });

    test('two devices adding the same class keep each other\'s exams', () {
      const source = 'smu/1';
      final a0 = _course(id: _sourceKey, sourceId: source);
      final aExam = a0.withExam('mon/2026-10-19', _exam);
      final a = change(
        change(const TimetableSyncDocument(), [], [a0], 1, 'a'),
        [a0],
        [aExam],
        2,
        'a',
      );
      // Device c never synced and adds the same class later.
      final c = change(const TimetableSyncDocument(), [], [a0], 3, 'c');
      for (final merged in [a.merge(c), c.merge(a)]) {
        expect(only(merged).exams.keys, ['mon/2026-10-19']);
      }
    });

    test('deleting or adding back a class alone keeps older clients', () {
      final base = change(
        const TimetableSyncDocument(),
        [],
        [_course()],
        1,
        'a',
      );
      final deleted = change(base, [_course()], [], 2, 'a');
      final readded = change(deleted, [], [_course()], 3, 'a');
      for (final doc in [deleted, readded]) {
        expect(doc.examResets, isNotEmpty);
        expect(doc.schemaVersion, lessThan(3));
        final json = doc.toJson();
        expect(TimetableSyncDocument.fromJson(json).sameAs(doc), isTrue);
      }
    });

    test('a block moved on another device keeps its exam as an added one', () {
      final base = change(
        const TimetableSyncDocument(),
        [],
        [_course()],
        1,
        'a',
      );
      final exam = change(base, [_course()], [withExam], 2, 'a');
      const tue = ClassMeeting(
        id: 'mon',
        weekday: 2,
        startMinute: 540,
        endMinute: 600,
      );
      final moved = _course(meetings: const [tue, _wed]);
      final edit = change(base, [_course()], [moved], 3, 'b');
      final course = only(exam.merge(edit));
      expect(course.meetings.first.weekday, 2);
      expect(course.exams.keys, ['mon/2026-10-19']);
      expect(course.isValid, isTrue);

      expect(course.replacesOccurrence('mon/2026-10-19'), isFalse);

      // Editing the class never rewrites its exams, so moving the block back
      // makes the exam replace Monday again, and a later rename by a device
      // that missed an exam deletion does not bring the exam back.
      var doc = exam.merge(edit);
      for (final meetings in [
        const [tue, _wed],
        const [_mon, _wed],
      ]) {
        final before = only(doc);
        final after = TimetableClass.fromJson({
          ...before.toJson(),
          'meetings': [for (final m in meetings) m.toJson()],
        });
        doc = change(doc, [before], [after], doc.latestChangedAt!.day + 1, 'b');
        expect(
          doc.courseExams.values.single.changedAt,
          DateTime.utc(2026, 10, 2),
        );
        expect(json(only(doc).exams), json(after.exams));
      }
      expect(only(doc).replacesOccurrence('mon/2026-10-19'), isTrue);
      final removed = change(exam, [withExam], [_course()], 20, 'a');
      final renamed = only(doc);
      final renamedDoc = change(
        doc,
        [renamed],
        [
          TimetableClass.fromJson({...renamed.toJson(), 'title': '새 이름'}),
        ],
        21,
        'b',
      );
      for (final merged in [
        removed.merge(renamedDoc),
        renamedDoc.merge(removed),
      ]) {
        expect(only(merged).title, '새 이름');
        expect(only(merged).exams, isEmpty);
      }
    });

    test('two devices changing different exams keep both changes', () {
      final base = change(
        const TimetableSyncDocument(),
        [],
        [withExam],
        1,
        'a',
      );
      final other = withExam.withExam('/x', _exam);
      // a adds another exam while b, unaware, removes the first one.
      final a = change(base, [withExam], [other], 2, 'a');
      final b = change(base, [withExam], [_course()], 3, 'b');
      for (final merged in [a.merge(b), b.merge(a)]) {
        expect(only(merged).exams.keys, ['/x']);
      }
    });

    test('a single exams record of an earlier build becomes one per exam', () {
      final at = DateTime.utc(2026, 10, 2);
      final doc = TimetableSyncDocument.fromJson({
        ...change(
          const TimetableSyncDocument(),
          [],
          [_course()],
          1,
          'a',
        ).toJson(),
        'schemaVersion': 3,
        'courseExams': {
          timetableCourseSyncKey(_course()): TimetableSyncValue(
            json(withExam.exams),
            at,
            'a',
          ).toJson(),
        },
      });
      expect(only(doc).exams.keys, ['mon/2026-10-19']);
      expect(doc.examResets.values.single.changedAt, at);
      // An exam written earlier elsewhere stays out: that record held them all.
      final older = change(
        change(const TimetableSyncDocument(), [], [_course()], 1, 'b'),
        [_course()],
        [_course().withExam('/y', _exam)],
        1,
        'b',
      );
      expect(only(doc.merge(older)).exams.keys, ['mon/2026-10-19']);
    });

    test('exams inside a course record of an earlier draft are moved out', () {
      final record = TimetableSyncValue(
        withExam.toJson(),
        DateTime.utc(2026, 10, 1),
        'a',
      );
      final doc = TimetableSyncDocument.fromJson({
        'schemaVersion': 3,
        'courses': {timetableCourseSyncKey(withExam): record.toJson()},
        'termNames': {},
        'activeTerm': null,
      });
      expect(
        (doc.courses.values.single.value as Map).containsKey('exams'),
        isFalse,
      );
      expect(only(doc).exams.keys, ['mon/2026-10-19']);
    });

    test('an empty exams field of an earlier draft stays a deletion', () {
      Map<String, Object?> draft(TimetableClass course, int day) => {
        'schemaVersion': 3,
        'courses': {
          timetableCourseSyncKey(course): TimetableSyncValue(
            {
              ...course.toJson(),
              'exams': course.exams.map((k, v) => MapEntry(k, v.toJson())),
            },
            DateTime.utc(2026, 10, day),
            'a',
          ).toJson(),
        },
        'termNames': {},
        'activeTerm': null,
      };
      final removed = TimetableSyncDocument.fromJson(draft(_course(), 2));
      final older = TimetableSyncDocument.fromJson(draft(withExam, 1));
      expect(removed.courseExams, isEmpty);
      expect(
        removed.examResets.values.single.changedAt,
        DateTime.utc(2026, 10, 2),
      );
      expect(only(older.merge(removed)).exams, isEmpty);
      expect(only(removed.merge(older)).exams, isEmpty);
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

    test('filling in a default term period keeps the exams', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = TimetableStore(prefs);
      await store.save(_course());
      await store.setExam('course', 'mon/2026-10-19', _exam);
      await store.seedTermPeriods({
        timetableTermSyncKey(2026, '2'): TimetablePeriod(
          start: DateTime(2026, 9, 1),
          end: DateTime(2026, 12, 20),
        ),
      });
      expect(store.syncDocument().termPeriods, isNotEmpty);
      expect(store.syncDocument().courseExams, hasLength(1));
      final restarted = TimetableStore(prefs);
      expect(restarted.loadError, isNull);
      expect(restarted.classes.single.exams.keys, ['mon/2026-10-19']);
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
