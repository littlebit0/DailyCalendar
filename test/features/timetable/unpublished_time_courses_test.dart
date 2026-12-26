import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

/// `sourceId`: why a course without a published time must stay unaddable.
const _exceptions = <String, String>{};

void main() {
  test(
    'every course published without a weekday and time can be added',
    () {
      final held = <String>[];
      var unscheduled = 0;
      final files = Directory('assets/timetable')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('-2026-2.json'));
      for (final file in files) {
        final data = UniversityDataset.fromJson(
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
        );
        for (final c in data.courses) {
          if (c.sourceSchedule.trim().isNotEmpty) continue;
          if (c.scheduleStatus == 'unscheduled') {
            unscheduled++;
            // No weekday or clock is invented for it.
            expect(c.meetings, isEmpty, reason: c.sourceId);
            expect(c.canAddToTimetable, isTrue, reason: c.sourceId);
          } else if (!c.canAddToTimetable) {
            held.add(c.sourceId);
          }
        }
      }
      expect(unscheduled, greaterThan(865));
      expect(held, unorderedEquals(_exceptions.keys));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
