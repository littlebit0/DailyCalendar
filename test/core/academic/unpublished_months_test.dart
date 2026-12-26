import 'dart:convert';
import 'dart:io';

import 'package:daily/core/academic/academic_source.dart';
import 'package:daily/core/academic/dongguk_academic_source.dart';
import 'package:daily/core/academic/hansung_academic_source.dart';
import 'package:daily/core/academic/korea_academic_source.dart';
import 'package:daily/core/academic/pknu_academic_source.dart';
import 'package:daily/core/academic/uos_academic_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The published 2026 calendars with some months emptied, as schools answer
/// before they publish those months (#1470).
String _fixture(String name) =>
    File('test/fixtures/academic/$name').readAsStringSync();

http.Response _response(String body) => http.Response(
  body,
  200,
  headers: {'content-type': 'text/html;charset=utf-8'},
);

Future<List<AcademicEvent>> _fetch(AcademicSource source) async {
  try {
    return await source.fetch(2026);
  } finally {
    source.close();
  }
}

Future<List<AcademicEvent>> _korea(bool sejong, Set<int> empty) => _fetch(
  KoreaAcademicSource(
    sejong: sejong,
    client: MockClient((request) async {
      final query = Uri.splitQueryString(request.body);
      final document = html.parse(
        _fixture(
          'korea-${sejong ? 'sejong-' : ''}${query['year']}-'
          '${query['month']!.padLeft(2, '0')}.html',
        ),
      );
      if (query['year'] == '2026' &&
          empty.contains(int.parse(query['month']!))) {
        for (final row in document.querySelectorAll('.sche-comt tbody tr')) {
          row.remove();
        }
      }
      return _response(document.outerHtml);
    }),
  ),
);

/// Months in [spanning] keep only rows that started in an earlier month.
Future<List<AcademicEvent>> _pknu(
  Set<int> empty, {
  Set<int> spanning = const {},
}) => _fetch(
  PknuAcademicSource(
    client: MockClient((request) async {
      if (request.url.host == 'stat.pknu.ac.kr') {
        return _response(_fixture('pknu-stat-2026.html'));
      }
      final query = Uri.splitQueryString(request.body);
      final month = int.parse(query['month']!);
      final data =
          jsonDecode(_fixture('pknu-${query['year']}-${query['month']}.json'))
              as Map<String, dynamic>;
      if (query['year'] == '2026') {
        if (empty.contains(month)) data['list'] = <Object>[];
        if (spanning.contains(month)) {
          data['list'] = [
            {
              'steId': 'IEav5ISH',
              'stat': 'Y',
              'schSeq': 999001,
              'schNm': '시험용 휴·복학 기간',
              'strDt': '20260202',
              'endDt': '20260430',
            },
          ];
        }
      }
      return _response(jsonEncode(data));
    }),
  ),
);

String _hansungYear({bool december = true, bool other = true}) {
  final document = html.parse(_fixture('hansung-2026.html'));
  for (final section in document.querySelectorAll('.box-sch')) {
    final isDecember = section.querySelector('.num p')!.text.trim() == '12월';
    if (isDecember ? december : other) continue;
    for (final row in section.querySelectorAll('.desc dl')) {
      row.remove();
    }
  }
  return document.outerHtml;
}

String _hansungDecember({bool empty = false}) {
  final document = html.parse(_fixture('hansung-2026-12.html'));
  if (empty) {
    for (final row in document.querySelectorAll('.sche-comt tbody tr')) {
      row.remove();
    }
  }
  return document.outerHtml;
}

/// [empty] months say they have no records; [missing] ones have no row at all.
String _uos({Set<int> empty = const {}, Set<int> missing = const {}}) {
  final document = html.parse(_fixture('uos-2026.html'));
  for (final month in {...empty, ...missing}) {
    final id = 'm2026${'$month'.padLeft(2, '0')}';
    final rows = document
        .querySelectorAll('tr[id]')
        .where((row) => row.id.startsWith('${id}c'))
        .toList();
    if (empty.contains(month)) {
      rows.first.parent!.insertBefore(
        html.parseFragment(
          '<tr id="$id"><th>2026년</th><td colspan="2">자료가 없습니다.</td></tr>',
          container: 'tbody',
        ),
        rows.first,
      );
    }
    for (final row in rows) {
      row.remove();
    }
  }
  return document.outerHtml;
}

void main() {
  final late = {for (var month = 3; month <= 12; month++) month};
  final all = {1, 2, ...late};

  void onlyWinter(List<AcademicEvent> events) {
    expect(events, isNotEmpty);
    expect(events.any((e) => e.start.year == 2026), isTrue);
    expect(events.every((e) => e.start.isBefore(DateTime(2026, 3))), isTrue);
  }

  for (final sejong in [false, true]) {
    test('KU ${sejong ? 'Sejong' : 'Seoul'} keeps published months', () async {
      await Future.wait([
        _korea(sejong, late).then(onlyWinter),
        for (final broken in [
          {5},
          {2, ...late}.difference({9}),
          all,
        ])
          expectLater(_korea(sejong, broken), throwsFormatException),
      ]);
    });
  }

  test('PKNU keeps published months, also before a spanning period', () async {
    await Future.wait([
      _pknu(late).then(onlyWinter),
      _pknu(late.difference({4}), spanning: {4}).then((events) {
        onlyWinter(events);
        expect(events.where((e) => e.sourceId == '999001'), hasLength(1));
      }),
      for (final broken in [
        {5},
        late.difference({9}),
        all,
      ])
        expectLater(_pknu(broken), throwsFormatException),
    ]);
  });

  test('Hansung accepts an empty December only when both pages agree', () {
    List<AcademicEvent> parse(String year, String december) =>
        HansungAcademicSource.parse(year, 2026, decemberBody: december);

    final events = parse(
      _hansungYear(december: false),
      _hansungDecember(empty: true),
    );
    expect(events, isNotEmpty);
    expect(events.every((e) => e.start.isBefore(DateTime(2026, 12))), isTrue);

    for (final (year, december) in [
      (_hansungYear(), _hansungDecember(empty: true)),
      (_hansungYear(december: false), _hansungDecember()),
      (
        _hansungYear(december: false, other: false),
        _hansungDecember(empty: true),
      ),
      (
        _hansungYear(december: false),
        _hansungDecember(empty: true).replaceAll('12월 학사일정', '11월 학사일정'),
      ),
    ]) {
      expect(() => parse(year, december), throwsFormatException);
    }
  });

  test('UOS keeps published months when the later ones say so', () {
    onlyWinter(UosAcademicSource.parse(_uos(empty: late), 2026));
    for (final broken in [
      _uos(missing: late),
      _uos(empty: late.difference({12}), missing: {12}),
      _uos(empty: {5}),
      _uos(empty: all),
    ]) {
      expect(
        () => UosAcademicSource.parse(broken, 2026),
        throwsFormatException,
      );
    }
  });

  test('Dongguk WISE omits unpublished months, so they stay an error', () {
    final document = html.parse(_fixture('dongguk-wise-2026.html'));
    for (final row in document.querySelectorAll(
      '.schedule table.tbl tbody > tr',
    )) {
      final month = int.parse(row.querySelector('th p')!.text.trim());
      if (month > 2) row.remove();
    }
    expect(
      () => DonggukAcademicSource.parse(document.outerHtml, 2026, wise: true),
      throwsFormatException,
    );
  });
}
