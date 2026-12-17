import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:daily/features/timetable/presentation/timetable_schedule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 수요일. 같은 날 여러 칸인 수업은 캘린더에서 하나로 다룬다 (#1277).
final _day = DateTime(2026, 10, 14);

ClassMeeting _block(String id, int start, int end, [String room = '']) =>
    ClassMeeting(
      id: id,
      weekday: _day.weekday,
      startMinute: start,
      endMinute: end,
      classroom: room,
    );

TimetableClass _course(
  List<ClassMeeting> meetings, {
  Map<String, LectureMode> overrides = const {},
}) => TimetableClass(
  id: 'linear',
  title: '선형대수학',
  academicYear: 2026,
  semester: '2',
  meetings: meetings,
  overrides: overrides,
);

List<ClassOccurrence> _calendarDays(TimetableClass course) => mergeClassDays(
  classOccurrences([course], [_day], includeUnscheduled: true),
);

void main() {
  test('adjacent blocks in different rooms become one class day', () {
    final course = _course([
      _block('a', 540, 615, '공학관 101'),
      _block('b', 630, 705, '공학관 202'),
    ]);
    final days = _calendarDays(course);
    expect(days, hasLength(1));
    expect(days.single.start, DateTime(2026, 10, 14, 9));
    expect(days.single.end, DateTime(2026, 10, 14, 12));
    expect(days.single.classrooms, ['공학관 101', '공학관 202']);
    expect(days.single.meetings.map((m) => m.id), ['a', 'b']);
    // The timetable grid keeps the blocks apart.
    expect(classOccurrences([course], [_day]), hasLength(2));
  });

  test('blocks apart on one day span first start to last end', () {
    final days = _calendarDays(
      _course([_block('late', 900, 960), _block('early', 540, 600)]),
    );
    expect(days, hasLength(1));
    expect(days.single.start, DateTime(2026, 10, 14, 9));
    expect(days.single.end, DateTime(2026, 10, 14, 16));
    expect(days.single.meeting.id, 'early');
    expect(days.single.id, 'timetable/linear/early/2026-10-14');
  });

  test('three blocks become one; a shared room is listed once', () {
    final days = _calendarDays(
      _course([
        _block('a', 540, 600, '101'),
        _block('b', 600, 660, '101'),
        _block('c', 780, 840, '305'),
      ]),
    );
    expect(days, hasLength(1));
    expect(days.single.classrooms, ['101', '305']);
    expect(days.single.end, DateTime(2026, 10, 14, 14));
  });

  test('a mode change on one block applies to the whole day and reverts', () {
    final course = _course([
      _block('a', 540, 615),
      _block('b', 630, 705),
      _block('c', 900, 960),
    ]);
    for (final mode in [
      LectureMode.cancelled,
      LectureMode.video,
      LectureMode.liveOnline,
    ]) {
      final changed = course.withOverride(course.meetings[1], _day, mode);
      expect(changed.overrides, {
        'a/2026-10-14': mode,
        'b/2026-10-14': mode,
        'c/2026-10-14': mode,
      });
      for (final m in changed.meetings) {
        expect(changed.modeOn(m, _day), mode);
      }
      expect(changed.dayOverride(changed.meetings.first, _day), mode);
      final days = _calendarDays(changed);
      expect(days, hasLength(1));
      expect(days.single.mode, mode);
      // Per-block keys survive the stored/synced JSON unchanged.
      expect(
        TimetableClass.fromJson(changed.toJson()).overrides,
        changed.overrides,
      );
      final reverted = changed.withOverride(changed.meetings[2], _day, null);
      expect(reverted.overrides, isEmpty);
      expect(reverted.dayOverride(reverted.meetings.first, _day), isNull);
    }
  });

  test('a day change leaves other dates alone', () {
    final course = _course(
      [_block('a', 540, 600), _block('b', 600, 660)],
      overrides: {'a/2026-10-21': LectureMode.video},
    );
    final changed = course.withOverride(
      course.meetings.first,
      _day,
      LectureMode.cancelled,
    );
    expect(changed.overrides, {
      'a/2026-10-21': LectureMode.video,
      'a/2026-10-14': LectureMode.cancelled,
      'b/2026-10-14': LectureMode.cancelled,
    });
  });

  test('blocks saved apart are unified to the attended mode', () {
    final legacy = _course(
      [_block('a', 540, 615), _block('b', 630, 705)],
      overrides: {'a/2026-10-14': LectureMode.cancelled},
    );
    for (final m in legacy.meetings) {
      expect(legacy.modeOn(m, _day), LectureMode.inPerson);
    }
    // The day is not shown as 휴강, so the class is not missed.
    expect(_calendarDays(legacy).single.mode, LectureMode.inPerson);
    expect(classOccurrences([legacy], [_day]), hasLength(2));

    final mixed = _course(
      [_block('a', 540, 615), _block('b', 630, 705)],
      overrides: {
        'a/2026-10-14': LectureMode.video,
        'b/2026-10-14': LectureMode.liveOnline,
      },
    );
    expect(mixed.modeOn(mixed.meetings.first, _day), LectureMode.liveOnline);
    expect(
      mixed.dayOverride(mixed.meetings.first, _day),
      LectureMode.liveOnline,
    );
  });

  test(
    'a cancelled two-block day is one calendar change after saving',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final store = settings.timetableStore;
      await store.selectTerm(2026, '2');
      await store.setTermPeriod(
        2026,
        '2',
        TimetablePeriod(
          start: DateTime(2026, 9, 1),
          end: DateTime(2026, 12, 20),
        ),
      );
      await store.save(
        _course([_block('a', 540, 615, '101'), _block('b', 630, 705, '202')]),
      );
      await store.setOverride('linear', 'b', _day, LectureMode.cancelled);

      final saved = store.classes.single;
      expect(saved.overrides.keys, {'a/2026-10-14', 'b/2026-10-14'});
      final changes = lectureModeChangeOccurrences(store, [_day]);
      expect(changes, hasLength(1));
      expect(changes.single.mode, LectureMode.cancelled);
      expect(changes.single.classrooms, ['101', '202']);
      expect(calendarClassDays(store, [_day]), hasLength(1));

      await store.setOverride('linear', 'a', _day, null);
      expect(store.classes.single.overrides, isEmpty);
      expect(lectureModeChangeOccurrences(store, [_day]), isEmpty);
    },
  );

  test('a dated meeting after the term keeps its own id on that day', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final store = settings.timetableStore;
    await store.selectTerm(2026, '2');
    await store.setTermPeriod(
      2026,
      '2',
      TimetablePeriod(start: DateTime(2026, 9, 1), end: DateTime(2026, 12, 20)),
    );
    final makeUp = DateTime(2026, 12, 23); // 수요일, 학기 끝난 뒤 보강
    await store.save(
      _course([
        _block('weekly', 540, 615, '101'),
        ClassMeeting(
          id: 'makeup',
          weekday: makeUp.weekday,
          startMinute: 780,
          endMinute: 855,
          classroom: '202',
          date: timetableDateKey(makeUp),
        ),
      ]),
    );
    await store.setOverride('linear', 'makeup', makeUp, LectureMode.video);

    // 일정 열기도 같은 목록을 써야 바뀐 일정의 ID가 맞는다.
    final days = calendarClassDays(store, [makeUp]);
    expect(days, hasLength(1));
    expect(days.single.meeting.id, 'makeup');
    expect(
      days.single.id,
      lectureModeChangeOccurrences(store, [makeUp]).single.id,
    );
  });
}
