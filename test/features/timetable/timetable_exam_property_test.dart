import 'dart:math';

import 'package:daily/core/sync/sync_version.dart';
import 'package:daily/features/timetable/data/timetable_sync_document.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter_test/flutter_test.dart';

// Random edits of one class and its exams on three devices, merged in random
// directions, checked against a model of what the user did:
// - after every step the device's saved classes equal its document, and the
//   document reads back from JSON unchanged;
// - once every device has merged every other, all agree;
// - the class is there exactly when its latest add or edit is newer than its
//   latest deletion;
// - each exam is there exactly when its latest write was not a removal and
//   came after the class was last deleted or added back by a device that knew
//   it, so a removed exam never comes back and an exam is never lost to an
//   edit that did not touch it.

const _mon = ClassMeeting(
  id: 'mon',
  weekday: 1,
  startMinute: 540,
  endMinute: 600,
);
const _wed = ClassMeeting(
  id: 'wed',
  weekday: 3,
  startMinute: 600,
  endMinute: 660,
);
const _keys = ['mon/2026-10-19', 'wed/2026-10-21', '/a', '/b'];

TimetableClass _course(String title, bool moved) => TimetableClass(
  id: 'course',
  title: title,
  meetings: [
    moved
        ? const ClassMeeting(
            id: 'mon',
            weekday: 2,
            startMinute: 540,
            endMinute: 600,
          )
        : _mon,
    _wed,
  ],
  academicYear: 2026,
  semester: '2',
  defaultMode: LectureMode.inPerson,
  period: TimetablePeriod(
    start: DateTime(2026, 9, 1),
    end: DateTime(2026, 12, 20),
  ),
);

TimetableClass _with(TimetableClass course, Map<String, Object?> changes) =>
    TimetableClass.fromJson({...course.toJson(), ...changes});

String _json(Iterable<TimetableClass> classes) =>
    canonicalSyncJson([for (final c in classes) c.toJson()]);

class _Write {
  _Write(this.time, this.value);
  final int time;
  final Map<String, Object?>? value;
}

void main() {
  test(
    'random exam and class edits converge without lost or revived exams',
    () {
      for (var seed = 0; seed < 300; seed++) {
        final random = Random(seed);
        final docs = List<TimetableSyncDocument>.filled(
          3,
          const TimetableSyncDocument(),
        );
        var time = 0;
        // The model: course writes (true for add or edit, false for deletion),
        // exam writes by key, and resets.
        final courseWrites = <(int, bool)>[];
        final examWrites = <String, List<_Write>>{};
        final resets = <int>[];

        void edit(
          int device,
          List<TimetableClass> after, {
          bool known = false,
        }) {
          final doc = docs[device];
          final before = doc.materializeClasses();
          time++;
          final next = doc.recordChanges(
            before: before,
            after: after,
            beforeNames: const {},
            afterNames: const {},
            beforePeriods: const {},
            afterPeriods: const {},
            changedAt: DateTime.utc(2026, 10, 1).add(Duration(seconds: time)),
            deviceId: 'd$device',
          );
          docs[device] = next;
          final reason = 'seed $seed step $time';
          expect(
            _json(next.materializeClasses()),
            _json(after),
            reason: reason,
          );
          for (final course in after) {
            expect(
              canonicalSyncJson(
                next.examsOf(course).map((k, v) => MapEntry(k, v.toJson())),
              ),
              canonicalSyncJson(
                course.exams.map((k, v) => MapEntry(k, v.toJson())),
              ),
              reason: reason,
            );
          }
          expect(
            TimetableSyncDocument.fromJson(next.toJson()).sameAs(next),
            isTrue,
            reason: reason,
          );
        }

        for (var step = 0; step < 40; step++) {
          final device = random.nextInt(3);
          if (random.nextInt(3) == 0) {
            final other = (device + 1 + random.nextInt(2)) % 3;
            docs[device] = docs[device].merge(docs[other]);
            continue;
          }
          final local = docs[device].materializeClasses();
          if (local.isEmpty) {
            final doc = docs[device];
            final known =
                doc.courses.containsKey('manual/course') ||
                doc.examResets.containsKey('manual/course') ||
                doc.courseExams.keys.any((k) => k.contains('"manual/course"'));
            edit(device, [_course('자료구조', random.nextBool())]);
            courseWrites.add((time, true));
            if (known) resets.add(time);
            continue;
          }
          final course = local.single;
          switch (random.nextInt(6)) {
            case 0 || 1:
              final key = _keys[random.nextInt(_keys.length)];
              final exam = ClassExam(
                date: '2026-12-${10 + random.nextInt(10)}',
                startMinute: 540,
                endMinute: 600,
                classroom: 'R${random.nextInt(100)}',
              );
              edit(device, [course.withExam(key, exam)]);
              (examWrites[key] ??= []).add(_Write(time, exam.toJson()));
            case 2:
              if (course.exams.isEmpty) continue;
              final key = course.exams.keys.elementAt(
                random.nextInt(course.exams.length),
              );
              edit(device, [course.withExam(key, null)]);
              (examWrites[key] ??= []).add(_Write(time, null));
            case 3:
              edit(device, []);
              courseWrites.add((time, false));
              resets.add(time);
            case 4:
              edit(device, [
                _with(course, {'title': '이름${random.nextInt(9)}'}),
              ]);
              courseWrites.add((time, true));
            default:
              final moved = course.meetings.first.weekday == 1;
              edit(device, [
                _with(course, {
                  'meetings': [
                    for (final m in _course('', moved).meetings) m.toJson(),
                  ],
                }),
              ]);
              courseWrites.add((time, true));
          }
        }

        // Every device merges every other, twice over.
        for (var round = 0; round < 2; round++) {
          for (var a = 0; a < 3; a++) {
            for (var b = 0; b < 3; b++) {
              if (a != b) docs[a] = docs[a].merge(docs[b]);
            }
          }
        }
        final reason = 'seed $seed';
        for (final doc in docs.skip(1)) {
          expect(doc.sameAs(docs.first), isTrue, reason: reason);
        }
        final classes = docs.first.materializeClasses();
        final alive = courseWrites.isNotEmpty && courseWrites.last.$2;
        expect(classes.length, alive ? 1 : 0, reason: reason);
        if (!alive) continue;
        final lastReset = resets.isEmpty ? -1 : resets.last;
        final expected = <String, Object?>{
          for (final entry in examWrites.entries)
            if (entry.value.last.value != null &&
                entry.value.last.time > lastReset)
              entry.key: entry.value.last.value,
        };
        expect(
          canonicalSyncJson(
            classes.single.exams.map((k, v) => MapEntry(k, v.toJson())),
          ),
          canonicalSyncJson(expected),
          reason: reason,
        );
      }
    },
  );
}
