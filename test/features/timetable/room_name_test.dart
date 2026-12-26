import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no shipped course has a room made of symbols or ending in a colon '
      '(#1571)', () {
    final wrong = <String>[];
    var rooms = 0;
    for (final file
        in Directory('assets/timetable').listSync().whereType<File>().where(
          (file) => RegExp(r'-\d{4}-[^/\\]+\.json$').hasMatch(file.path),
        )) {
      final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      for (final course in data['courses'] as List) {
        for (final meeting in course['schedules'] as List) {
          final room = (meeting['classroom'] as String? ?? '').trim();
          if (room.isEmpty) continue;
          rooms += 1;
          if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(room) ||
              room.endsWith(':')) {
            wrong.add('${course['sourceId']} "$room"');
          }
        }
      }
    }
    expect(rooms, greaterThan(100000));
    expect(wrong, isEmpty);
  });

  test('a bare colon saved before #1571 is not shown and stays stored', () {
    ClassMeeting meeting(String room) => ClassMeeting(
      id: 'm',
      weekday: 6,
      startMinute: 540,
      endMinute: 720,
      classroom: room,
    );
    expect(meeting(':').roomLabel, '');
    expect(meeting(' : ').roomLabel, '');
    expect(meeting(':').toJson()['classroom'], ':');
    expect(meeting('전주:공과대학 6호관').roomLabel, '전주:공과대학 6호관');
  });
}
