import 'dart:convert';
import 'dart:io';
import 'package:daily/core/academic/academic_source.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/academic/ewha_academic_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String fixture(int year) =>
    File('test/fixtures/academic/ewha-$year.html').readAsStringSync();

EwhaAcademicSource source(List<String> requested) => EwhaAcademicSource(
  client: MockClient((r) async {
    expect(r.url.path, '/ewha/bachelor/calendar2026.do');
    expect(r.url.queryParameters['mode'], 'user_list');
    final year = r.url.queryParameters['year']!;
    requested.add(year);
    return http.Response.bytes(
      File('test/fixtures/academic/ewha-$year.html').readAsBytesSync(),
      200,
      headers: {'content-type': 'text/html;charset=utf-8'},
    );
  }),
);

void main() {
  test('EWHA official annual native date ranges', () {
    final rows = EwhaAcademicSource.parse(fixture(2026), 2026);
    expect(rows.length, greaterThan(40));
    expect(
      rows.any((e) => e.title == '2학기 종강' && e.start == DateTime(2026, 12, 21)),
      true,
    );
    expect(
      rows.any(
        (e) =>
            e.title == '2학기 교과목 수강철회' &&
            e.start == DateTime(2026, 9, 28) &&
            e.end == DateTime(2026, 10, 3),
      ),
      isTrue,
    );
    expect(
      rows.any(
        (e) => e.title == '2027학년도 입학식' && e.start == DateTime(2027, 2, 26),
      ),
      isTrue,
    );
  });

  test('every published EWHA row is imported for each page', () {
    for (final year in [2024, 2025, 2026]) {
      final rows = html
          .parse(fixture(year))
          .querySelectorAll('.b-cal-list-box li')
          .length;
      expect(rows, greaterThan(50));
      expect(EwhaAcademicSource.parse(fixture(year), year), hasLength(rows));
    }
  });

  test(
    'EWHA calendar year merges January from the previous academic year',
    () async {
      for (final (year, count) in [(2025, 54), (2026, 52)]) {
        final requested = <String>[];
        final ewha = source(requested);
        final events = await ewha.fetch(year);
        ewha.close();
        expect(requested, ['${year - 1}', '$year']);
        expect(events, hasLength(count));
        expect(
          events.every(
            (e) =>
                e.start.isBefore(DateTime(year + 1)) &&
                e.end.isAfter(DateTime(year)),
          ),
          isTrue,
        );
      }
      final requested = <String>[];
      final ewha = source(requested);
      final events = await ewha.fetch(2025);
      ewha.close();
      // Published only on the 2024 page.
      expect(
        events.any(
          (e) =>
              e.title == '설날 연휴 (공휴일)' &&
              e.start == DateTime(2025, 1, 28) &&
              e.end == DateTime(2025, 1, 31),
        ),
        isTrue,
      );
    },
  );

  test(
    'EWHA months on the requested year page replace the previous page',
    () async {
      // The 2025 page still lists February 2026 as first announced; the 2026
      // page moves 졸업예배 and drops 학위수여식 for the same month.
      final current = fixture(2026);
      final february = current.indexOf(RegExp(r'<p>\s*2월\s*</p>'));
      expect(february, greaterThan(0));
      final corrected = current
          .replaceFirst('<p>22(일)', '<p>21(토)', february)
          .replaceFirst('<li>2025학년도 전기 학위수여식</li>', '', february);
      expect(corrected, isNot(current));
      final ewha = EwhaAcademicSource(
        client: MockClient((r) async {
          final year = r.url.queryParameters['year']!;
          return http.Response.bytes(
            utf8.encode(year == '2026' ? corrected : fixture(int.parse(year))),
            200,
            headers: {'content-type': 'text/html;charset=utf-8'},
          );
        }),
      );
      final events = await ewha.fetch(2026);
      ewha.close();
      expect(
        events
            .where((e) => e.title == '졸업예배' && e.start.month == 2)
            .map((e) => e.start),
        [DateTime(2026, 2, 21)],
      );
      expect(events.where((e) => e.title == '2025학년도 전기 학위수여식'), isEmpty);
      expect(
        EwhaAcademicSource.parse(fixture(2025), 2025).where(
          (e) =>
              e.title == '2025학년도 전기 학위수여식' ||
              (e.title == '졸업예배' && e.start == DateTime(2026, 2, 22)),
        ),
        hasLength(2),
      );
    },
  );

  test(
    'EWHA month emptied on the requested year page is not refilled',
    () async {
      // The 2026 page keeps its January heading but removes every row; the
      // 2025 page's 2026년 1월 rows must not come back.
      final current = fixture(2026);
      final january = current.indexOf(RegExp(r'<p>\s*1월\s*</p>'));
      final february = current.indexOf(RegExp(r'<p>\s*2월\s*</p>'));
      expect(january, greaterThan(0));
      expect(february, greaterThan(january));
      final emptied =
          current.substring(0, january) +
          current
              .substring(january, february)
              .replaceAll(RegExp(r'<li>[^<]*</li>'), '') +
          current.substring(february);
      expect(
        EwhaAcademicSource.parseMonths(emptied, 2026)[DateTime(2026, 1)],
        isEmpty,
      );
      bool newYear(AcademicEvent e) =>
          e.title == '신정 (공휴일)' && e.start == DateTime(2026, 1, 1);
      expect(EwhaAcademicSource.parse(fixture(2025), 2025).any(newYear), true);
      final ewha = EwhaAcademicSource(
        client: MockClient((r) async {
          final year = r.url.queryParameters['year']!;
          return http.Response.bytes(
            utf8.encode(year == '2026' ? emptied : fixture(int.parse(year))),
            200,
            headers: {'content-type': 'text/html;charset=utf-8'},
          );
        }),
      );
      final events = await ewha.fetch(2026);
      ewha.close();
      expect(events.any(newYear), isFalse);
      expect(
        events.where(
          (e) => e.title == '겨울 계절학기 종료' && e.start == DateTime(2026, 1, 16),
        ),
        isEmpty,
      );
    },
  );

  test('EWHA keeps the previous start/last/title source IDs', () {
    final rows = EwhaAcademicSource.parse(fixture(2026), 2026);
    final end = rows.firstWhere((e) => e.title == '2학기 종강');
    expect(end.sourceId, '2026-12-21/2026-12-21/2학기 종강');
    expect(
      end.url,
      'https://www.ewha.ac.kr/ewha/bachelor/calendar2026.do?mode=user_list&year=2026',
    );
  });

  test('EWHA rejects a page whose year banner is not the requested year', () {
    final body = fixture(2026);
    expect(EwhaAcademicSource.parse(body, 2026), isNotEmpty);
    expect(
      () => EwhaAcademicSource.parse(body, 2025),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => EwhaAcademicSource.parse(
        body.replaceAll('<span>2026</span>', ''),
        2026,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => EwhaAcademicSource.parse(
        body.replaceFirst(
          '<span>2026</span>',
          '<span>2026</span><span>2027</span>',
        ),
        2026,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'EWHA rejects malformed dates, empty pages and failed responses',
    () async {
      expect(
        () => EwhaAcademicSource.parse(
          fixture(2026).replaceFirst('16(금)', '32(금)'),
          2026,
        ),
        throwsFormatException,
      );
      // Same shape as the published but not yet filled 2027 page.
      final empty = fixture(
        2026,
      ).replaceAll(RegExp(r'<p>\s*(?:\d{4}년\s*)?\d{1,2}월\s*</p>'), '');
      expect(
        () => EwhaAcademicSource.parse(empty, 2026),
        throwsFormatException,
      );
      final failing = EwhaAcademicSource(
        client: MockClient((_) async => http.Response('', 503)),
      );
      await expectLater(failing.fetch(2026), throwsFormatException);
      failing.close();
    },
  );

  test(
    'EWHA keeps prior-year January while the next year is unpublished',
    () async {
      // Live 2027 page recorded on 2026-11-19, before 2027 was published.
      final unpublished = File(
        'test/fixtures/academic/ewha-2027-unpublished.html',
      ).readAsStringSync();
      expect(
        EwhaAcademicSource.parseMonths(
          unpublished,
          2027,
          allowUnpublished: true,
        ),
        isEmpty,
      );
      expect(
        () => EwhaAcademicSource.parseMonths(unpublished, 2027),
        throwsFormatException,
      );
      // The notice never stands in for another year's page.
      expect(
        () => EwhaAcademicSource.parseMonths(
          unpublished,
          2026,
          allowUnpublished: true,
        ),
        throwsFormatException,
      );
      Future<List<AcademicEvent>> fetch(Map<String, String> pages, int year) {
        final source = EwhaAcademicSource(
          client: MockClient((r) async {
            return http.Response.bytes(
              utf8.encode(pages[r.url.queryParameters['year']]!),
              200,
            );
          }),
        );
        addTearDown(source.close);
        return source.fetch(year);
      }

      final events = await fetch({
        '2026': fixture(2026),
        '2027': unpublished,
      }, 2027);
      expect(events, isNotEmpty);
      expect(events.every((e) => e.start.isBefore(DateTime(2027, 3))), isTrue);
      expect(
        events.any(
          (e) => e.title == '2027학년도 입학식' && e.start == DateTime(2027, 2, 26),
        ),
        isTrue,
      );
      // An unpublished prior academic year is still a failure.
      await expectLater(
        fetch({'2027': unpublished}, 2028),
        throwsFormatException,
      );
    },
  );

  test('EWHA profile resolves to its registered calendar', () {
    for (final id in [
      'institution:academyinfo:0000163',
      'academyinfo:0000163',
    ]) {
      expect(
        AcademicProfile(
          universityId: id,
          universityName: '이화여자대학교',
          schoolKind: 'fourYear',
        ).academicSourceId,
        'ewha',
      );
    }
  });

  group('EWHA winter periods', () {
    String withPeriod(int year, String month, String period) {
      final body = fixture(year);
      final heading = RegExp('<p>\\s*$month\\s*</p>').firstMatch(body)!;
      final row = '<div><p>$period</p><ul><li>겨울 계절학기</li></ul></div>';
      return body.replaceRange(heading.end, heading.end, row);
    }

    AcademicEvent winter(List<AcademicEvent> rows) =>
        rows.singleWhere((e) => e.title == '겨울 계절학기');

    test('December to January is one event and keeps the other rows', () {
      final rows = EwhaAcademicSource.parse(
        withPeriod(2026, '12월', '28(월) ~ 1.18(월)'),
        2026,
      );
      expect(
        rows,
        hasLength(EwhaAcademicSource.parse(fixture(2026), 2026).length + 1),
      );
      expect(winter(rows).start, DateTime(2026, 12, 28));
      expect(winter(rows).end, DateTime(2027, 1, 19));
    });

    test('a period listed under January began the year before', () {
      final event = winter(
        EwhaAcademicSource.parse(
          withPeriod(2026, '2027년\\s*1월', '12.28(월) ~ 18(월)'),
          2026,
        ),
      );
      expect(event.start, DateTime(2026, 12, 28));
      expect(event.end, DateTime(2027, 1, 19));
    });

    test('the next year imports the period from the previous page', () async {
      final source = EwhaAcademicSource(
        client: MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(
              request.url.queryParameters['year'] == '2025'
                  ? withPeriod(2025, '12월', '29(월) ~ 1.16(금)')
                  : fixture(2026),
            ),
            200,
          ),
        ),
      );
      final event = winter(await source.fetch(2026));
      source.close();
      expect(event.start, DateTime(2025, 12, 29));
      expect(event.end, DateTime(2026, 1, 17));
    });

    test('a period reversed within one month still fails', () {
      expect(
        () => EwhaAcademicSource.parse(
          withPeriod(2026, '12월', '28(월) ~ 18(금)'),
          2026,
        ),
        throwsFormatException,
      );
    });
  });
}
