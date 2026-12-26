import 'dart:convert';
import 'dart:io';

import 'package:daily/core/academic/academic_source.dart';
import 'package:daily/core/academic/geochang_academic_source.dart';
import 'package:daily/core/academic/hoseo_academic_source.dart';
import 'package:daily/core/academic/konkuk_academic_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String fixture(String name) =>
    File('test/fixtures/academic/$name').readAsStringSync();

http.Response ok(String body) => http.Response(
  body,
  200,
  headers: {'content-type': 'text/html; charset=utf-8'},
);

final down = http.Response('', 503);

void main() {
  /// Fetches 2026 with every request of [broken] failing.
  Future<(Set<String>, bool)> fetch(
    SupplementedAcademicSource Function(http.Client) create,
    http.Response Function(http.Request) respond,
    bool Function(http.Request) broken,
  ) async {
    final source = create(
      MockClient((r) async => broken(r) ? down : respond(r)),
    );
    addTearDown(source.close);
    final events = await source.fetch(2026);
    return ({for (final e in events) e.sourceId}, source.supplementMissing);
  }

  void school(
    String name,
    SupplementedAcademicSource Function(http.Client) create,
    http.Response Function(http.Request) respond, {
    required Map<String, bool Function(http.Request)> supplements,
    required Map<String, bool Function(http.Request)> required,
    required int added,
  }) {
    for (final MapEntry(key: label, value: broken) in supplements.entries) {
      test('$name keeps its calendar without the $label', () async {
        final (all, missing) = await fetch(create, respond, (_) => false);
        expect(missing, isFalse);
        final (rest, partial) = await fetch(create, respond, broken);
        expect(partial, isTrue);
        expect(rest.difference(all), isEmpty);
        expect(rest, hasLength(all.length - added));
      });
    }
    for (final MapEntry(key: label, value: broken) in required.entries) {
      test('$name fails without the $label', () async {
        await expectLater(
          fetch(create, respond, broken),
          throwsFormatException,
        );
      });
    }
  }

  bool annual(http.Request r) =>
      r.url.queryParameters['action'] == 'MAPP_2405312496';
  school(
    'Hoseo',
    (client) => HoseoAcademicSource(client: client),
    (r) => r.url.path == '/Search/Board.mbz'
        ? ok('<div id="body"><article><ul></ul></article></div>')
        : r.url.path.endsWith('.pdf')
        ? http.Response.bytes(
            File(
              'test/fixtures/academic/hoseo-2025-calendar.pdf',
            ).readAsBytesSync(),
            200,
          )
        : ok(fixture(annual(r) ? 'hoseo-2026.html' : 'hoseo-guide-page.html')),
    supplements: {
      'previous guide page': (r) =>
          r.url.queryParameters['action'] == 'MAPP_2302212208',
      'previous guide PDF': (r) => r.url.path.endsWith('.pdf'),
    },
    required: {
      'annual calendar': annual,
      'revision notices': (r) => r.url.path == '/Search/Board.mbz',
    },
    added: 1,
  );
  // A revision may correct dates, so it must not be skipped.
  school(
    'Hoseo with a revision',
    (client) => HoseoAcademicSource(client: client),
    (r) => ok(
      fixture(
        r.url.path == '/Search/Board.mbz'
            ? 'hoseo-revisions.html'
            : 'hoseo-guide-page.html',
      ),
    ),
    supplements: {},
    required: {'revised PDF': (r) => r.url.path == '/File/Download.do'},
    added: 0,
  );

  school(
    'Geochang',
    (client) => GeochangAcademicSource(client: client),
    (r) => ok(
      fixture(switch (r.url.path) {
        '/CW0301/101014.asp' => 'geochang-2026.html',
        '/' => 'geochang-home-links.html',
        '/2026A.asp' => 'geochang-2026-${r.url.queryParameters['hday']}.html',
        _ =>
          r.method == 'POST'
              ? 'geochang-winter-search.html'
              : 'geochang-2025-winter.html',
      }),
    ),
    supplements: {
      'notice search': (r) => r.method == 'POST',
      'notice body': (r) => r.url.queryParameters['bno'] != null,
    },
    required: {
      'annual calendar': (r) => r.url.path == '/CW0301/101014.asp',
      'January page': (r) => r.url.path == '/2026A.asp',
    },
    added: 1,
  );

  bool notices(http.Request r) => r.url.path == '/ajax/FR_SVC/BBSViewList2.do';
  Map<String, String> form(http.Request r) => Uri.splitQueryString(r.body);
  bool archived(http.Request r) => r.url.host == 'formativeart.kku.ac.kr';
  school(
    'Konkuk GLOCAL',
    (client) => KonkukAcademicSource.glocal(client: client),
    (r) => ok(
      fixture(
        !notices(r)
            ? 'konkuk-glocal-${form(r)['SCH_YEAR']}.json'
            : archived(r)
            ? 'konkuk-glocal-winter-notices.json'
            : form(r)['SEARCH'] == '동계'
            ? 'konkuk-glocal-current-winter-notices.json'
            : 'konkuk-glocal-summer-notices.json',
      ),
    ),
    supplements: {
      'archived winter notice': archived,
      'summer notice': (r) => notices(r) && form(r)['SEARCH'] == '하계방학',
    },
    required: {'annual calendar': (r) => !notices(r)},
    added: 1,
  );

  test('a missing previous GLOCAL winter notice is reported', () async {
    final empty = jsonEncode({
      'data': {'list': <Object>[]},
    });
    final source = KonkukAcademicSource.glocal(
      client: MockClient(
        (r) async => ok(
          notices(r)
              ? empty
              : fixture('konkuk-glocal-${form(r)['SCH_YEAR']}.json'),
        ),
      ),
    );
    expect(await source.fetch(2026), isNotEmpty);
    expect(source.supplementMissing, isTrue);
    source.close();
  });
}
