import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../support/source_fixture.dart';

/// 배포 시간표의 학점·이수구분·학과·기간을 학교 원문과 비교한다(#1559).
/// 원문을 읽는 규칙과 비교한 강좌 수는 `timetable_source_fields.json`에 있다.
typedef Json = Map<String, dynamic>;

const _fields = ['credits', 'classification', 'department'];

// 공주대 원문에서 윗줄과 같다는 표시.
const _ditto = {'', '〃', '″'};

final _fixture =
    jsonDecode(
          File('test/fixtures/timetable_source_fields.json').readAsStringSync(),
        )
        as Json;
final _assets = _fixture['assets'] as Json;
final _schools = _fixture['schools'] as Json;

String _school(String asset) =>
    _schools.containsKey(asset) ? asset : asset.split('-').first;

Json _load(String asset) =>
    jsonDecode(File('assets/timetable/$asset-2026-2.json').readAsStringSync())
        as Json;

/// `a.b[].c`, `a[0]`, `a.*`로 적은 자리의 값.
Iterable<Object?> _at(Object? node, String path) {
  var nodes = <Object?>[node];
  for (final step in RegExp(r'\[(\d*)\]|[^.\[\]]+').allMatches(path)) {
    final index = step[1];
    nodes = [
      for (final value in nodes)
        if (index == '' && value is List)
          ...value
        else if (index != null && index != '' && value is List)
          ...value.skip(int.parse(index)).take(1)
        else if (step[0] == '*' && value is Map)
          ...value.values
        else if (index == null && value is Map)
          value[step[0]],
    ];
  }
  return nodes.nonNulls;
}

Object? _normal(String field, Object? value) =>
    field == 'credits' ? num.tryParse('$value'.trim()) : '$value'.trim();

Set<Object> _source(String field, List<dynamic> rules, Iterable<Object?> rows) {
  final values = <Object?>[];
  for (final rule in rules.cast<Json>()) {
    final pattern = rule['pattern'] == null
        ? null
        : RegExp(rule['pattern'] as String);
    final split = rule['split'] as String?;
    for (final row in rows) {
      for (final value in _at(row, rule['path'] as String)) {
        final Iterable<Object?> texts = pattern == null
            ? [value]
            : pattern.allMatches('$value').map((m) => m[1]);
        for (final text in texts) {
          values.add(text);
          if (split != null) values.addAll('$text'.split(split));
        }
      }
    }
  }
  return {
    for (final value in values) ?_normal(field, value),
  }.difference(_ditto);
}

Set<Object> _shipped(String field, List<dynamic> rules, Json course) {
  Iterable<Object?> own(String single, String byDepartment) => [
    course[single],
    ...?(course[byDepartment] as Map?)?.values,
  ];
  final split = (rules.first as Json)['split'] as String?;
  final values = switch (field) {
    'credits' => own('credits', 'departmentCredits'),
    'classification' => own('classification', 'departmentClassifications'),
    _ => (course['departments'] as List).take(1),
  }.nonNulls;
  return {
    for (final value in values)
      for (final part in split == null ? [value] : '$value'.split(split))
        ?_normal(field, part),
  }.difference({''});
}

/// 학교별 원문 묶음의 행. 강좌번호와 분반으로 찾는다.
final _archives = <String, Map<String, List<Object?>>>{};
Map<String, List<Object?>> _archive(String school, Json archive) =>
    _archives.putIfAbsent(school, () {
      final file = fixtureFile(archive['file'] as String);
      final rows = <String, List<Object?>>{};
      for (final row in _at(
        jsonDecode(file.readAsStringSync()),
        archive['rows'] as String,
      )) {
        rows.putIfAbsent('${(row as Map)[archive['key']]}', () => []).add(row);
      }
      return rows;
    });

void main() {
  test('every course file is in the table with its course count', () {
    final files = {
      for (final file in Directory('assets/timetable').listSync())
        if (file.path.endsWith('-2026-2.json'))
          file.uri.pathSegments.last.replaceFirst('-2026-2.json', ''),
    };
    expect(files, _assets.keys.toSet());
    for (final asset in _assets.keys) {
      final data = _load(asset);
      expect(
        data['courses'],
        hasLength((_assets[asset] as Json)['courses'] as int),
        reason: asset,
      );
      expect(data['sourceUrl'], startsWith('http'), reason: asset);
    }
  });

  for (final school in _schools.keys) {
    test('$school credits, classifications and departments equal the source '
        'rows', () {
      final rules = _schools[school] as Json;
      final archive = rules['archive'] as Json?;
      for (final asset in _assets.keys.where((a) => _school(a) == school)) {
        final expected = _assets[asset] as Json;
        final compared = {for (final field in _fields) field: 0};
        final wrong = <String>[];
        for (final course in (_load(asset)['courses'] as List).cast<Json>()) {
          final rows = archive == null
              ? [course]
              : _archive(school, archive)[(archive['course'] as String)
                        .replaceFirst('{courseCode}', '${course['courseCode']}')
                        .replaceFirst('{section}', '${course['section']}')] ??
                    const [];
          for (final field in _fields) {
            final fieldRules = rules[field] as List?;
            if (fieldRules == null) continue;
            final source = _source(field, fieldRules, rows);
            final shipped = _shipped(field, fieldRules, course);
            if (source.isEmpty || shipped.isEmpty) continue;
            compared[field] = compared[field]! + 1;
            if (!source.containsAll(shipped)) {
              wrong.add('${course['sourceId']} $field: $shipped / $source');
            }
          }
        }
        expect(wrong, isEmpty, reason: wrong.take(10).join('\n'));
        expect(compared, {
          for (final field in _fields) field: expected[field] ?? 0,
        }, reason: asset);
      }
    });
  }

  test('weekly courses run for the whole default term unless listed', () {
    final file =
        jsonDecode(
              File('assets/timetable/term-periods.json').readAsStringSync(),
            )
            as Json;
    final terms = <String, (Object?, Object?)>{
      for (final e in (_fixture['schoolTerms'] as Json).entries)
        e.key: (e.value['start'], e.value['end']),
      for (final school in [file, ...file['additionalUniversities'] as List])
        for (final term in (school as Json)['terms'] as List)
          if (term['year'] == 2026 && term['semester'] == '2')
            school['university'] as String: (term['start'], term['end']),
    };
    final exceptions = _fixture['weeklyPeriodExceptions'] as Json;
    var checked = 0;
    for (final asset in _assets.keys) {
      final other = <(Object?, Object?), int>{};
      for (final course in (_load(asset)['courses'] as List).cast<Json>()) {
        final period = course['period'] as Json?;
        final meetings = course['schedules'] as List;
        if (period == null ||
            meetings.isEmpty ||
            meetings.any((m) => (m as Map)['date'] != null)) {
          continue;
        }
        checked++;
        final dates = (period['startDate'], period['endDate']);
        if (dates != terms[asset.split('-').first]) {
          other[dates] = (other[dates] ?? 0) + 1;
        }
      }
      expect(other, {
        for (final e in (exceptions[asset] as List? ?? const []).cast<Json>())
          (e['start'], e['end']): e['courses'],
      }, reason: asset);
    }
    expect(checked, greaterThan(16000));
  });

  test('dated courses of three schools meet until the last class day', () {
    for (final MapEntry(key: school, value: rule)
        in (_fixture['lastClassDays'] as Json).entries) {
      final end = DateTime.parse('${rule['lastClassDay']}T00:00:00Z');
      final early = <String, Map<String, String>>{};
      var checked = 0;
      for (final asset in _assets.keys.where((a) => _school(a) == school)) {
        for (final course in (_load(asset)['courses'] as List).cast<Json>()) {
          final last = <String, String>{};
          for (final m in (course['schedules'] as List).cast<Json>()) {
            final date = m['date'] as String?;
            if (date == null) continue;
            final day = '${m['weekday']}';
            if (date.compareTo(last[day] ?? '') > 0) last[day] = date;
          }
          if (last.isEmpty) continue;
          checked++;
          // 요일마다 마지막 수업일이 있는 주까지 수업이 있어야 한다.
          final complete = last.values.every((date) {
            final left = end.difference(DateTime.parse('${date}T00:00:00Z'));
            return !left.isNegative && left.inDays < 7;
          });
          if (!complete) early[course['sourceId'] as String] = last;
        }
      }
      expect(checked, greaterThan(100), reason: school);
      expect(early, rule['exceptions'], reason: school);
    }
  });
}
