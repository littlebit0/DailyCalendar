import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('catalog.json lists exactly the course files in the folder', () {
    final listed =
        (jsonDecode(File('assets/timetable/catalog.json').readAsStringSync())
                as List)
            .cast<String>();
    final files = [
      for (final file in Directory(
        'assets/timetable',
      ).listSync().whereType<File>())
        if (file.path.endsWith('-2026-2.json')) file.path.replaceAll('\\', '/'),
    ];

    expect(listed.toSet(), hasLength(listed.length));
    expect(listed, unorderedEquals(files));
    // A deleted course file and its list entry would otherwise vanish together.
    expect(files, hasLength(145));
  });

  test('2026-2 periods equal the dates taken from the school calendars', () {
    final periods = _json('assets/timetable/term-periods.json');
    final actual = {
      for (final school in [
        periods,
        ...(periods['additionalUniversities'] as List)
            .cast<Map<String, dynamic>>(),
      ])
        for (final term
            in (school['terms'] as List).cast<Map<String, dynamic>>())
          if (term['year'] == 2026 && term['semester'] == '2')
            school['university'] as String: '${term['start']}~${term['end']}',
    };
    final schools =
        _json('test/fixtures/timetable_term_dates_2026_2.json')['schools']
            as Map<String, dynamic>;

    expect(actual, {
      for (final MapEntry(:key, :value) in schools.entries)
        key: '${value['start']}~${value['end']}',
    });
    for (final MapEntry(:key, :value) in schools.entries) {
      expect(value['startEvent'], isNotEmpty, reason: key);
      expect(value['endEvent'], isNotEmpty, reason: key);
      expect(value['endRule'], isIn(['lastDay', 'dayBefore']), reason: key);
      expect(value['sourceUrl'], startsWith('https://'), reason: key);
      expect(value['calendarFiles'], isNotEmpty, reason: key);
      for (final name in value['calendarFiles'] as List) {
        expect(
          File('test/fixtures/academic/$name').existsSync(),
          isTrue,
          reason: '$key $name',
        );
      }
    }
  });
}
