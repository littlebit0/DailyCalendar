import 'package:daily/features/timetable/data/timetable_sync_document.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter_test/flutter_test.dart';

final _period = TimetablePeriod.fromJson({
  'startDate': '2026-09-01',
  'endDate': '2026-10-20',
});

ClassMeeting _tuesday(
  String id, {
  String? date,
  int start = 540,
  String? room,
}) => ClassMeeting(
  id: id,
  weekday: DateTime.tuesday,
  startMinute: start,
  endMinute: 600,
  classroom: room ?? (date == null ? '102' : '101'),
  date: date,
);

final _dates = [
  _tuesday('meeting-0', date: '2026-09-01'),
  _tuesday('meeting-1', date: '2026-09-08'),
];

TimetableClass _course(
  List<ClassMeeting> meetings, {
  TimetablePeriod? period,
  String note = '',
  int color = 1,
  bool manual = false,
  Map<String, LectureMode> overrides = const {},
}) => TimetableClass(
  id: 'source/[2026,"2","s"]',
  title: '강좌',
  academicYear: 2026,
  semester: '2',
  sourceId: manual ? null : 's',
  sourceType: manual ? 'manual' : 'universityDataset',
  meetings: meetings,
  period: period,
  note: note,
  colorValue: color,
  overrides: overrides,
);

TimetableSyncDocument _document(TimetableClass course, int day, String device) {
  final document = TimetableSyncDocument.records(
    courses: {
      timetableCourseSyncKey(course): TimetableSyncValue(
        course.toJson(),
        DateTime.utc(2026, 9, day),
        device,
      ),
    },
  );
  return document;
}

TimetableClass _merged(TimetableClass published, TimetableClass later) {
  final a = _document(published, 1, 'pc'), b = _document(later, 2, 'phone');
  final merged = a.merge(b);
  expect(merged.sameAs(b.merge(a)), isTrue, reason: 'commutative');
  expect(merged.merge(a).sameAs(merged), isTrue, reason: 'keeps its result');
  expect(merged.merge(b).sameAs(merged), isTrue, reason: 'keeps its result');
  expect(TimetableSyncDocument.fromJson(merged.toJson()).sameAs(merged), true);
  return merged.materializeClasses().single;
}

void main() {
  test('a later course without times keeps the published times and period', () {
    final course = _merged(
      _course(
        _dates,
        period: _period,
        overrides: {'meeting-1/2026-09-08': LectureMode.video},
      ),
      _course(const [], note: '메모', color: 7),
    );
    expect(course.meetings.map((m) => m.date), ['2026-09-01', '2026-09-08']);
    expect(course.period!.toJson(), _period.toJson());
    expect(course.overrides, {'meeting-1/2026-09-08': LectureMode.video});
    expect((course.note, course.colorValue), ('메모', 7));
  });

  test('a later weekly copy keeps the published dates and its own changes', () {
    final course = _merged(
      _course(_dates, period: _period),
      _course(
        [_tuesday('meeting-0')],
        note: '메모',
        overrides: {
          'meeting-0/2026-09-08': LectureMode.cancelled,
          'meeting-0/2026-12-01': LectureMode.cancelled,
        },
      ),
    );
    expect(course.meetings.map((m) => m.date), ['2026-09-01', '2026-09-08']);
    expect(course.meetings.map((m) => m.classroom), ['102', '102']);
    expect(course.period!.toJson(), _period.toJson());
    expect(course.note, '메모');
    expect(course.overrides, {'meeting-1/2026-09-08': LectureMode.cancelled});
  });

  test('a classroom the user cleared later stays cleared', () {
    final course = _merged(
      _course(_dates, period: _period),
      _course([_tuesday('meeting-0', room: '')]),
    );
    expect(course.meetings.map((m) => m.date), ['2026-09-01', '2026-09-08']);
    expect(course.meetings.map((m) => m.classroom), ['', '']);
  });

  test('a class day set back to normal later stays normal', () {
    final course = _merged(
      _course(
        _dates,
        period: _period,
        overrides: {'meeting-1/2026-09-08': LectureMode.cancelled},
      ),
      _course([_tuesday('meeting-0')]),
    );
    expect(course.meetings.map((m) => m.date), ['2026-09-01', '2026-09-08']);
    expect(course.overrides, isEmpty);
  });

  test(
    'an exam that replaced a weekly class day replaces the published one',
    () {
      const exam = ClassExam(
        date: '2026-09-09',
        startMinute: 600,
        endMinute: 660,
      );
      final weekly = _course([_tuesday('meeting-0')]);
      for (final (publishedDay, weeklyDay) in [(1, 2), (2, 1)]) {
        final a = _document(
          _course(_dates, period: _period),
          publishedDay,
          'pc',
        );
        final phone = _document(weekly, weeklyDay, 'phone');
        final b = TimetableSyncDocument.records(
          courses: phone.courses,
          courseExams: {
            timetableExamSyncKey(
              timetableCourseSyncKey(weekly),
              'meeting-0/2026-09-08',
            ): TimetableSyncValue(
              exam.toJson(),
              DateTime.utc(2026, 9, 3),
              'phone',
            ),
          },
        );
        final merged = a.merge(b);
        expect(merged.sameAs(b.merge(a)), isTrue, reason: 'commutative');
        expect(merged.merge(a).sameAs(merged), isTrue);
        expect(merged.merge(b).sameAs(merged), isTrue);
        final course = merged.materializeClasses().single;
        expect(course.exams.keys, ['meeting-1/2026-09-08']);
        expect(
          course.modeOn(course.meetings.last, DateTime(2026, 9, 8)),
          LectureMode.exam,
        );
      }
    },
  );

  group('exams kept by a device with the weekly schedule', () {
    const exam = ClassExam(
      date: '2026-09-09',
      startMinute: 600,
      endMinute: 660,
    );
    final weekly = _course([_tuesday('meeting-0')]);
    String key(String examKey) =>
        timetableExamSyncKey(timetableCourseSyncKey(weekly), examKey);
    TimetableSyncDocument phone(Map<String, (ClassExam?, int)> exams) =>
        TimetableSyncDocument.records(
          courses: _document(weekly, 1, 'phone').courses,
          courseExams: {
            for (final MapEntry(key: id, value: (value, day)) in exams.entries)
              key(id): TimetableSyncValue(
                value?.toJson(),
                DateTime.utc(2026, 9, day),
                'phone',
              ),
          },
        );
    final pc = _document(_course(_dates, period: _period), 2, 'pc');
    Map<String, ClassExam> examsOf(TimetableSyncDocument document) =>
        document.materializeClasses().single.exams;

    test('an exam that replaces no class day stays as it is', () {
      final standalone = phone({'/3f2b': (exam, 3)});
      final merged = pc.merge(standalone);
      expect(merged.sameAs(standalone.merge(pc)), isTrue);
      expect(examsOf(merged).keys, ['/3f2b']);
    });

    test('an exam from before sync kept revisions is moved too', () {
      final legacy = TimetableSyncDocument.records(
        courses: _document(weekly, 1, 'phone').courses,
        courseExams: {
          key('meeting-0/2026-09-08'): TimetableSyncValue(
            exam.toJson(),
            null,
            '',
          ),
        },
      );
      final moved = pc.merge(legacy);
      expect(moved.sameAs(legacy.merge(pc)), isTrue);
      expect(moved.merge(legacy).sameAs(moved), isTrue);
      expect(moved.merge(pc).sameAs(moved), isTrue);
      expect(
        TimetableSyncDocument.fromJson(moved.toJson()).sameAs(moved),
        isTrue,
      );
      expect(examsOf(moved).keys, ['meeting-1/2026-09-08']);
      // No edit time is made up, so any real edit is later.
      expect(moved.courseExams.values.map((e) => e.changedAt), [null, null]);
      final removed = phone({'meeting-0/2026-09-08': (null, 4)});
      expect(examsOf(moved.merge(removed)), isEmpty);
      expect(examsOf(removed.merge(moved)), isEmpty);
    });

    test('an exam removed there after it was moved stays removed', () {
      final moved = pc.merge(phone({'meeting-0/2026-09-08': (exam, 3)}));
      expect(examsOf(moved).keys, ['meeting-1/2026-09-08']);
      final removed = phone({'meeting-0/2026-09-08': (null, 4)});
      final merged = moved.merge(removed);
      expect(merged.sameAs(removed.merge(moved)), isTrue);
      expect(merged.merge(removed).sameAs(merged), isTrue);
      expect(examsOf(merged), isEmpty);
      // Also when the removal reaches the published schedule first.
      expect(examsOf(pc.merge(removed).merge(moved)), isEmpty);
    });

    test('an exam changed on the published day after the removal stays', () {
      final moved = pc.merge(phone({'meeting-0/2026-09-08': (exam, 3)}));
      final changed = TimetableSyncDocument.records(
        courses: moved.courses,
        courseExams: {
          ...moved.courseExams,
          key('meeting-1/2026-09-08'): TimetableSyncValue(
            exam.toJson(),
            DateTime.utc(2026, 9, 5),
            'pc',
          ),
        },
      );
      final removed = phone({'meeting-0/2026-09-08': (null, 4)});
      expect(examsOf(changed.merge(removed)).keys, ['meeting-1/2026-09-08']);
      expect(examsOf(removed.merge(changed)).keys, ['meeting-1/2026-09-08']);
    });
  });

  test('a later weekly course keeps a published period', () {
    final course = _merged(
      _course([_tuesday('meeting-0')], period: _period),
      _course([_tuesday('meeting-0')], color: 7),
    );
    expect(course.period!.toJson(), _period.toJson());
    expect(course.colorValue, 7);
  });

  test('times the user edited are not replaced by published ones', () {
    final course = _merged(
      _course(_dates, period: _period),
      _course([_tuesday('meeting-0', start: 570)]),
    );
    expect(course.meetings.single.date, isNull);
    expect(course.meetings.single.originalStartMinute, 570);
    expect(course.period!.toJson(), _period.toJson());
  });

  test('a deleted course stays deleted', () {
    final published = _course(_dates, period: _period);
    final deleted = TimetableSyncDocument.records(
      courses: {
        timetableCourseSyncKey(published): TimetableSyncValue(
          null,
          DateTime.utc(2026, 9, 2),
          'phone',
        ),
      },
    );
    expect(
      _document(published, 1, 'pc').merge(deleted).materializeClasses(),
      isEmpty,
    );
  });

  test('a class made by hand still refuses to lose its dates', () {
    final dated = _document(_course(_dates, manual: true), 1, 'pc');
    final weekly = _document(
      _course([_tuesday('meeting-0')], manual: true),
      2,
      'phone',
    );
    expect(() => dated.merge(weekly), throwsFormatException);
  });
}
