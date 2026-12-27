import 'dart:convert';
import 'dart:io';

import 'package:daily/core/academic/academic_source.dart';
import 'package:daily/core/academic/bu_academic_source.dart';
import 'package:daily/core/academic/dju_academic_source.dart';
import 'package:daily/core/academic/dongguk_academic_source.dart';
import 'package:daily/core/academic/geochang_academic_source.dart';
import 'package:daily/core/academic/hanbat_academic_source.dart';
import 'package:daily/core/academic/hanyang_academic_source.dart';
import 'package:daily/core/academic/hongik_academic_source.dart';
import 'package:daily/core/academic/hoseo_academic_source.dart';
import 'package:daily/core/academic/hufs_academic_source.dart';
import 'package:daily/core/academic/khu_academic_source.dart';
import 'package:daily/core/academic/kmu_academic_source.dart';
import 'package:daily/core/academic/konyang_academic_source.dart';
import 'package:daily/core/academic/mokpo_academic_source.dart';
import 'package:daily/core/academic/pcu_academic_source.dart';
import 'package:daily/core/academic/skku_academic_source.dart';
import 'package:daily/core/academic/snu_academic_source.dart';
import 'package:daily/core/academic/sunmoon_academic_source.dart';
import 'package:daily/core/academic/yu_academic_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String fixture(String name) =>
    File('test/fixtures/academic/$name').readAsStringSync();

/// Moves every year in a response captured for [from] so it reads as 2027.
String as2027(String body, int from) => body.replaceAllMapped(
  RegExp(r'20[1-4]\d'),
  (m) => '${int.parse(m[0]!) - from + 2027}',
);

/// Removes the events, keeping the page's own months.
String withoutRows(String body) =>
    body.replaceAll(RegExp(r'<tr>\s*<td.*?</tr>', dotAll: true), '');

String requestText(http.Request r) =>
    '${Uri.decodeFull(r.url.query)} ${Uri.decodeQueryComponent(r.body)}';

typedef School = ({
  AcademicSource Function(http.Client client) create,

  /// The published 2026 answer, and the school's answer for 2027 while it is
  /// not published: captured on 2026-12-28 for the nearest such year.
  String Function(http.Request request) published,
  String Function(http.Request request) blank,

  /// A broken variant of [blank].
  String Function(String blank) damage,
  int events,
});

String none(http.Request _) => '';
String cut(String body) => body.substring(0, body.length ~/ 2);

final schools = <String, School>{
  'hanyang': (
    create: (c) => HanyangAcademicSource(client: c),
    published: (_) => fixture('hanyang-seoul-2026.json'),
    blank: (_) => fixture('hanyang-erica-2027-unpublished.json'),
    damage: (b) => b.replaceFirst(r'{\"month\":2},', ''),
    events: 11,
  ),
  'hanyang-erica': (
    create: (c) => HanyangAcademicSource.erica(client: c),
    published: (_) => fixture('hanyang-erica-2026.json'),
    blank: (_) => fixture('hanyang-erica-2027-unpublished.json'),
    damage: (b) => b.replaceFirst('"status":true', '"status":false'),
    events: 11,
  ),
  'skku': (
    create: (c) => SkkuAcademicSource(client: c),
    published: (_) => fixture('skku-2026.html'),
    // The server shows its latest year instead.
    blank: (_) => as2027(fixture('skku-2027.html'), 2028),
    damage: (b) => b.replaceAll('id="tab_select"', ''),
    events: 10,
  ),
  'hufs': (
    create: (c) => HufsAcademicSource(client: c),
    published: (_) => fixture('hufs-2026.html'),
    blank: (_) => as2027(fixture('hufs-2030-unpublished.html'), 2030),
    damage: (b) => b.replaceFirst('>3월<', '>4월<'),
    events: 11,
  ),
  'kmu': (
    create: (c) => KmuAcademicSource(client: c),
    published: (_) => fixture('kmu-2026.html'),
    blank: (_) => fixture('kmu-2027-unpublished.html'),
    damage: (b) => b.replaceFirst('<b>3월</b>', '<b>4월</b>'),
    events: 8,
  ),
  'konyang': (
    create: (c) => KonyangAcademicSource(client: c),
    published: (_) => fixture('konyang-2026.html'),
    blank: (_) => as2027(fixture('konyang-2028-unpublished.html'), 2028),
    damage: (b) => b.replaceAll('table>', 'div>').replaceAll('tbody', 'div'),
    events: 6,
  ),
  'hanbat': (
    create: (c) => HanbatAcademicSource(client: c),
    published: (_) => fixture('hanbat-2026.json'),
    blank: (r) => r.method == 'GET' ? fixture('hanbat-years.html') : '',
    damage: (b) => b.replaceAll('selectYear', 'year'),
    events: 13,
  ),
  'bu': (
    create: (c) => BuAcademicSource(client: c),
    published: (_) => fixture('bu-2026.json'),
    blank: (_) => '{}',
    damage: (_) => '[]',
    events: 20,
  ),
  'dju': (
    create: (c) => DjuAcademicSource(client: c),
    published: (_) => fixture('dju-2026.html'),
    // The school enters public holidays years ahead; this is a year without.
    blank: (_) => withoutRows(as2027(fixture('dju-2028-holidays.html'), 2028)),
    damage: (b) => b.replaceFirst('2027년 3월', '2027년 4월'),
    events: 15,
  ),
  'dongguk-seoul': (
    create: (c) => DonggukAcademicSource(client: c),
    published: (_) => fixture('dongguk-seoul-2026.html'),
    blank: (_) => fixture('dongguk-seoul-2028-unpublished.html'),
    damage: (b) => b.replaceFirst('등록된 일정이 없습니다.', '오류가 발생했습니다.'),
    events: 10,
  ),
  'mokpo': (
    create: (c) => MokpoAcademicSource(client: c),
    published: (_) => fixture('mokpo-2026-2.html'),
    blank: (r) => as2027(
      fixture(
        'mokpo-2028-${r.body.contains('preHalf') ? 1 : 2}-unpublished.html',
      ),
      2028,
    ),
    damage: (b) => b.replaceFirst('scheList', 'list'),
    events: 10,
  ),
  'sunmoon': (
    create: (c) => SunmoonAcademicSource(client: c),
    published: (_) => fixture('sunmoon-2026.html'),
    blank: (_) =>
        withoutRows(as2027(fixture('sunmoon-2028-holidays.html'), 2028)),
    damage: (b) => b.replaceFirst('2027년 3월 학사일정을', '2027년 4월 학사일정을'),
    events: 17,
  ),
  'yu': (
    create: (c) => YuAcademicSource(client: c),
    published: (_) => fixture('yu-2026.html'),
    blank: (_) => as2027(fixture('yu-2030-unpublished.html'), 2030),
    damage: (b) => b.replaceFirst('[]', '{}'),
    events: 7,
  ),
  'hongik': (
    create: (c) => HongikAcademicSource(client: c),
    published: (_) => fixture('hongik-2026.json'),
    // The server answers with its latest year.
    blank: (_) => fixture('hongik-2026.json'),
    damage: (_) => '{"result":"Y","data":[]}',
    events: 14,
  ),
  'pcu': (
    create: (c) => PcuAcademicSource(client: c),
    published: (_) => fixture('pcu-2026-march.html'),
    blank: (_) => as2027(fixture('pcu-2028-unpublished.html'), 2028),
    damage: (b) => b.replaceFirst('3월', '4월'),
    events: 14,
  ),
};

/// Answers 2027 requests with [next] and earlier ones with [previous].
MockClient server(
  String Function(http.Request) previous,
  String Function(http.Request) next,
) => MockClient((r) async {
  // Hanbat's year list is a page of its own, read only for 2027.
  final isNext =
      RegExp(
        r'(Year|year|YEAR=.*|From|date)\D*2027',
      ).hasMatch(requestText(r)) ||
      r.url.path.endsWith('scheduleList.do');
  return http.Response.bytes(utf8.encode((isNext ? next : previous)(r)), 200);
});

void main() {
  for (final MapEntry(key: id, value: school) in schools.entries) {
    group(id, () {
      Future<List<AcademicEvent>> fetch(
        String Function(http.Request) previous,
        String Function(http.Request) next,
      ) async {
        final source = school.create(server(previous, next));
        try {
          return await source.fetch(2027);
        } finally {
          source.close();
        }
      }

      test('keeps January and February while 2027 is unpublished', () async {
        final events = await fetch(school.published, school.blank);
        expect(events, hasLength(school.events));
        expect(
          events.every(
            (e) =>
                e.start.isBefore(DateTime(2027, 3, 2)) &&
                e.end.isAfter(DateTime(2027)),
          ),
          isTrue,
        );
        expect(events.map((e) => e.sourceId).toSet(), hasLength(events.length));
      });

      test('still fails on a damaged or blank answer', () async {
        await expectLater(
          fetch(school.published, (r) => school.damage(school.blank(r))),
          throwsFormatException,
        );
        // Hongik's blank answer is the previous year itself.
        if (id != 'hongik') {
          await expectLater(
            fetch(school.blank, school.blank),
            throwsFormatException,
          );
        }
        await expectLater(
          fetch(school.published, (_) => '<html></html>'),
          throwsFormatException,
        );
      });
    });
  }

  Future<List<AcademicEvent>> run(
    AcademicSource Function(http.Client) create,
    http.Response? Function(http.Request) answer,
  ) async {
    final source = create(
      MockClient((r) async => answer(r) ?? http.Response('', 503)),
    );
    try {
      return await source.fetch(2027);
    } finally {
      source.close();
    }
  }

  http.Response page(String body) =>
      http.Response.bytes(utf8.encode(body), 200);

  test('snu stops at the year whose next-year link is empty', () async {
    http.Response? answer(http.Request r, String body) =>
        r.url.queryParameters['year'] == '2026' ? page(body) : null;
    final body = fixture('snu-2026.html');
    final events = await run(
      (c) => SnuAcademicSource(client: c),
      (r) => answer(r, body),
    );
    expect(events, hasLength(13));
    expect(events.every((e) => e.start.isBefore(DateTime(2027, 3))), isTrue);
    // With a link, or without the menu, the next year is requested and fails.
    for (final changed in [
      body.replaceFirst(
        '<div class="nextyear"></div>',
        '<div class="nextyear"><a href="?year=2027">2027학년도</a></div>',
      ),
      body.replaceFirst('<div class="nextyear"></div>', ''),
    ]) {
      await expectLater(
        run((c) => SnuAcademicSource(client: c), (r) => answer(r, changed)),
        throwsFormatException,
      );
    }
  });

  test('khu reads only 2026 while its menu ends there', () async {
    final body = fixture('khu-2026.html');
    final events = await run(
      (c) => KhuAcademicSource(client: c),
      (_) => page(body),
    );
    expect(events, hasLength(14));
    expect(events.every((e) => e.start.isBefore(DateTime(2027, 3))), isTrue);
    // A 2027 entry that cannot be followed, or a lost menu, is not a blank year.
    for (final changed in [
      body.replaceFirst('2025학년도 학사일정', '2027년 학사일정'),
      body.replaceAll('2026학년도 학사일정', '학사일정'),
    ]) {
      await expectLater(
        run((c) => KhuAcademicSource(client: c), (_) => page(changed)),
        throwsFormatException,
      );
    }
  });

  test('hoseo reads the revised 2026 calendar into 2027', () async {
    final annual = fixture('hoseo-2026.html');
    http.Response? answer(http.Request r, String annual, String revisions) =>
        r.url.path == '/Search/Board.mbz'
        ? page(revisions)
        : r.url.path == '/File/Download.do'
        ? http.Response.bytes(
            File(
              'test/fixtures/academic/hoseo-2026-revised.pdf',
            ).readAsBytesSync(),
            200,
          )
        : r.url.queryParameters['action'] == 'MAPP_2405312496'
        ? page(annual)
        : null;
    Future<List<AcademicEvent>> fetch(String annual, String revisions) => run(
      (c) => HoseoAcademicSource(client: c),
      (r) => answer(r, annual, revisions),
    );
    const noRevision = '<div id="body"><article><ul></ul></article></div>';
    DateTime registration(List<AcademicEvent> events) =>
        events.firstWhere((e) => e.title == '1학기 수강신청 기간').start;

    final revised = await fetch(annual, fixture('hoseo-revisions.html'));
    expect(revised, hasLength(11));
    expect(registration(revised), DateTime(2027, 2, 11));
    // Without a revision the annual page itself is used.
    expect(
      registration(await fetch(annual, noRevision)),
      DateTime(2027, 2, 15),
    );
    await expectLater(
      fetch(annual.replaceAll('2026학년도 학사일정', '학사일정'), noRevision),
      throwsFormatException,
    );
    await expectLater(
      fetch(annual.replaceFirst('box-month', 'month'), noRevision),
      throwsFormatException,
    );
  });

  test('geochang keeps the winter of the 2026 page', () async {
    final body = fixture('geochang-2026.html');
    Future<List<AcademicEvent>> fetch(String body) =>
        run((c) => GeochangAcademicSource(client: c), (_) => page(body));
    final events = await fetch(body);
    expect(events, hasLength(10));
    expect(events.every((e) => e.start.isBefore(DateTime(2027, 3))), isTrue);
    await expectLater(
      fetch(body.replaceAll('2026년', '')),
      throwsFormatException,
    );
    await expectLater(
      fetch(body.replaceFirst('tbl_st', 'table')),
      throwsFormatException,
    );
  });

  test('skku reads January and February listed as their own months', () {
    final events = SkkuAcademicSource.parse(fixture('skku-2027.html'), 2027);
    expect(events, hasLength(78));
    expect(events.where((e) => e.start.year == 2028), hasLength(10));
  });

  test('pcu reads pages that start in March', () {
    final events = PcuAcademicSource.parse(
      fixture('pcu-2026-march.html'),
      2026,
    );
    expect(events.where((e) => e.start.year == 2027), hasLength(13));
    expect(events.any((e) => e.start.isBefore(DateTime(2026, 3))), isFalse);
  });

  test('mokpo accepts a year with only its first semester', () async {
    Future<List<AcademicEvent>> fetch(int published) => run(
      (c) => MokpoAcademicSource(client: c),
      (r) {
        final semester = r.body.contains('preHalf') ? 1 : 2;
        if (r.body.contains('year=2026')) {
          return page(fixture('mokpo-2026-2.html'));
        }
        return page(
          semester == published
              ? as2027(fixture('mokpo-2026-$semester.html'), 2026)
              : as2027(fixture('mokpo-2028-$semester-unpublished.html'), 2028),
        );
      },
    );
    expect((await fetch(1)).length, greaterThan(10));
    await expectLater(fetch(2), throwsFormatException);
  });

  test('a new page listing its own winter replaces the previous one', () {
    AcademicEvent event(String title, DateTime start, DateTime end) =>
        AcademicEvent(
          sourceId: title,
          title: title,
          start: start,
          end: end,
          url: '',
        );
    final previous = [
      event('session', DateTime(2026, 12, 22), DateTime(2027, 1, 9)),
      event('old wording', DateTime(2027, 2, 1), DateTime(2027, 2, 2)),
    ];
    final winter = event(
      'new wording',
      DateTime(2027, 2, 1),
      DateTime(2027, 2, 2),
    );
    final spring = event('term', DateTime(2027, 3, 2), DateTime(2027, 3, 3));
    List<String> titles(List<AcademicEvent> current) => [
      for (final e in joinAcademicPages(previous, current, 2027)) e.title,
    ];
    expect(titles([winter, spring]), ['session', 'new wording', 'term']);
    expect(titles([spring]), ['session', 'old wording', 'term']);
  });
}
