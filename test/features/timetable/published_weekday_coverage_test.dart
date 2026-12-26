import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

const _days = '월화수목금토일';
const _english = {
  'Mon': 1,
  'Tue': 2,
  'Wed': 3,
  'Thu': 4,
  'Fri': 5,
  'Sat': 6,
  'Sun': 7,
};

/// A bracket holding only a room such as `(수0116)` or `[화304]`.
final _room = RegExp(r'[(\[][월화수목금토일][A-Z]?\d{3,}[^)\]:]*[)\]]');
final _dayRun = RegExp(
  r'(?<![가-힣])((?:[월화수목금토일][\s,/·]*)+)'
  r'(?=[\s\[(/):-]*(?:주|야간|아간|야)?\s*(?:\d|[A-ZＡ-Ｚ](?![a-z])|[①-⑳]))',
);
final _loneDay = RegExp(r'(?<![가-힣])[월화수목금토일](?![가-힣])');
final _clock = RegExp(r'([월화수목금토일])\s*[(\[]?(\d{1,2}):(\d\d)\s*[-~∼]');

String _shortDays(String source) =>
    source.replaceAllMapped(RegExp('([$_days])요일'), (m) => m[1]!);

String _plain(String source) => _shortDays(source).replaceAll(_room, '');

Set<int> publishedWeekdays(String source) => {
  for (final m in RegExp(r'(\d)요일').allMatches(source)) int.parse(m[1]!),
  for (final m in RegExp(r'(Mon|Tue|Wed|Thu|Fri|Sat|Sun)\.').allMatches(source))
    _english[m[1]!]!,
  for (final run in _dayRun.allMatches(_plain(source)))
    for (final day in run[1]!.split(''))
      if (_days.contains(day)) _days.indexOf(day) + 1,
};

/// What the source prints but the meetings do not hold, or null.
String? missingFrom(String source, List<Map<String, dynamic>> meetings) {
  final published = publishedWeekdays(source);
  if (published.isEmpty && _loneDay.hasMatch(_plain(source))) {
    return 'weekday without a readable period';
  }
  final held = {for (final m in meetings) m['weekday'] as int};
  final absent = published.difference(held);
  if (absent.isNotEmpty) {
    return absent.map((d) => _days[d - 1]).join();
  }
  for (final m in _clock.allMatches(_shortDays(source))) {
    final weekday = _days.indexOf(m[1]!) + 1;
    final minute = int.parse(m[2]!) * 60 + int.parse(m[3]!);
    if (!meetings.any(
      (x) =>
          x['weekday'] == weekday &&
          (x['startMinute'] as int) <= minute &&
          minute < (x['endMinute'] as int),
    )) {
      return m[0];
    }
  }
  return null;
}

void main() {
  test('published weekdays are read from every notation schools print', () {
    for (final (source, days) in [
      ('월,수 12:00~13:15 [K212]', {1, 3}),
      ('금09:00~11:00(수0116), 금11:00~12:00(수0116)', {5}),
      ('월12,13(목2,3)', {1, 4}),
      ('생활302(화5,6 목9)', {2, 4}),
      ('화[1~2]\n09:30~11:20 목\n[1~2]\n09:30~11:20\n(E동511호)', {2, 4}),
      ('월요일 1030 - 1145, 수요일 1030 - 1145', {1, 3}),
      ('3요일 2교시; 3요일 3교시', {3}),
      ('목 / 주6 7 8', {4}),
      ('Tue.6,7 Thu.6,7', {2, 4}),
      ('', <int>{}),
    ]) {
      expect(publishedWeekdays(source), days, reason: source);
    }
    final monday = [
      {'weekday': 1, 'startMinute': 540, 'endMinute': 615},
    ];
    expect(missingFrom('월09:00-10:15【1】,수09:00-10:15【1】', monday), '수');
    expect(missingFrom('월09:00-10:15【1】,월10:30-11:45【1】', monday), isNotNull);
    expect(missingFrom('월09:00-10:15【1】', monday), isNull);
    expect(missingFrom('월요일 09:00~10:15', monday), isNull);
    expect(missingFrom('월요일 10:30~11:45', monday), isNotNull);
  });

  test(
    'every scheduled course holds each weekday and clock its source prints',
    () {
      final listed =
          (jsonDecode(
                    File(
                      'test/fixtures/timetable_missing_weekday_exceptions.json',
                    ).readAsStringSync(),
                  )
                  as Map<String, dynamic>)
              .map(
                (asset, reasons) => MapEntry(asset, {
                  for (final ids in (reasons as Map<String, dynamic>).values)
                    ...(ids as List).cast<String>(),
                }),
              );
      final found = <String, Set<String>>{};
      final details = <String>[];
      final assets =
          Directory('assets/timetable')
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('-2026-2.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(assets, isNotEmpty);
      for (final file in assets) {
        final name = file.uri.pathSegments.last.replaceFirst(
          '-2026-2.json',
          '',
        );
        final data = jsonDecode(file.readAsStringSync()) as Map;
        for (final course in data['courses'] as List) {
          if ((course['scheduleStatus'] ?? 'scheduled') != 'scheduled') {
            continue;
          }
          final missing = missingFrom(
            course['sourceSchedule'] as String? ?? '',
            (course['schedules'] as List).cast<Map<String, dynamic>>(),
          );
          if (missing == null) continue;
          final id = course['sourceId'] as String;
          (found[name] ??= {}).add(id);
          if (!(listed[name]?.contains(id) ?? false)) {
            details.add('$name $id: $missing');
          }
        }
      }
      expect(details, isEmpty, reason: '원문 요일·시각이 빠진 강좌');
      expect(found, listed, reason: '더는 필요 없는 예외는 목록에서 지운다');
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('filled courses load in the app and keep their limited weeks', () {
    Map<String, List<String>> dates(String asset, Set<String> ids) => {
      for (final c in UniversityDataset.fromJson(
        jsonDecode(
              File('assets/timetable/$asset-2026-2.json').readAsStringSync(),
            )
            as Map<String, dynamic>,
      ).courses)
        if (ids.contains(c.codeAndSection))
          c.codeAndSection: [for (final m in c.meetings) m.date!],
    };
    final changwon = dates('changwon-unknown', {'NSA0053-00', 'NSA0035-00'});
    // Weeks 1-6 are clinical practice.
    expect(changwon['NSA0053-00']!.first, '2026-10-19');
    // Practice starts in week 11.
    expect(changwon['NSA0035-00']!.last, '2026-11-05');
    final ssu = dates('ssu-main', {'21500785-01', '21500785-12'});
    expect(ssu['21500785-01']!.last, '2026-10-14');
    expect(ssu['21500785-12']!.first, '2026-10-22');
    final sogang = dates('sogang-unknown', {'GIS2001-01', 'EUR3231-01'});
    expect(sogang['GIS2001-01'], containsAll(['2026-09-07', '2026-09-09']));
    expect(sogang['EUR3231-01']!.last, '2026-12-14');
    final skku = dates('skku-humanities', {'GEDW002-03', 'MAE2008-01'});
    expect(skku['GEDW002-03'], isNot(contains('2026-10-14')));
    expect(skku['MAE2008-01'], hasLength(25));
    for (final asset in [
      'khu-seoul',
      'khu-global',
      'korea-seoul',
      'korea-sejong',
      'suwon-unknown',
      'yonsei-mirae',
    ]) {
      expect(dates(asset, const {}), isEmpty);
    }
  });
}
