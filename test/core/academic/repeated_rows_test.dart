import 'dart:convert';
import 'dart:io';

import 'package:daily/core/academic/academic_source.dart';
import 'package:daily/core/academic/ajou_academic_source.dart';
import 'package:daily/core/academic/deu_academic_source.dart';
import 'package:daily/core/academic/gnu_academic_source.dart';
import 'package:daily/core/academic/hanbat_academic_source.dart';
import 'package:daily/core/academic/jbnu_academic_source.dart';
import 'package:daily/core/academic/jeju_academic_source.dart';
import 'package:daily/core/academic/kmu_academic_source.dart';
import 'package:daily/core/academic/knu_academic_source.dart';
import 'package:daily/core/academic/kookmin_academic_source.dart';
import 'package:daily/core/academic/seoultech_academic_source.dart';
import 'package:daily/core/academic/skku_academic_source.dart';
import 'package:daily/core/academic/snu_academic_source.dart';
import 'package:daily/core/academic/ssu_academic_source.dart';
import 'package:daily/core/academic/ulsan_academic_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;

String fixture(String name) =>
    File('test/fixtures/academic/$name').readAsStringSync();

/// Publishes the first row matching [selector], and holding an element that
/// matches [containing], twice in a row.
String repeatRow(String body, String selector, {String containing = '*'}) {
  final document = html.parse(body);
  final row = document
      .querySelectorAll(selector)
      .firstWhere(
        (row) =>
            RegExp(r'\d').hasMatch(row.text) &&
            (containing == '*' || row.querySelector(containing) != null),
      );
  row.parent!.insertBefore(row.clone(true), row);
  return document.outerHtml;
}

/// SKKU sends its months as JSON inside a textarea.
String repeatSkkuRow(String body) {
  final document = html.parse(body);
  final area = document.querySelector('textarea[name=articleText]')!;
  final months = jsonDecode(area.text) as Map<String, dynamic>;
  final march = (months['bachelor_3'] as List).single as Map<String, dynamic>;
  final count = march['size'] as int;
  for (final field in ['con', 'sd', 'ed']) {
    march['${field}_3_$count'] = march['${field}_3_${count - 1}'];
  }
  march['size'] = count + 1;
  area.text = jsonEncode(months);
  return document.outerHtml;
}

void main() {
  AcademicEvent event(String id, String title, int day) => AcademicEvent(
    sourceId: id,
    title: title,
    start: DateTime(2026, 3, day),
    end: DateTime(2026, 3, day + 1),
    url: 'https://example.com',
  );

  test('only the same title and period is one event, keeping the first ID', () {
    final rows = withoutRepeatedRows([
      event('a:0', '수강신청', 2),
      event('a:1', '수강신청', 2),
      event('a:2', '수강신청', 9),
      event('b:0', '개강', 2),
    ]);
    expect(rows.map((e) => e.sourceId), ['a:0', 'a:2', 'b:0']);
  });

  test('GNU and Hanbat 2025 keep one of the row the school posted twice', () {
    final gnu = GnuAcademicSource.parse(
      fixture('gnu-2025.json'),
      2025,
    ).where((e) => e.title == '1학기 복학신청(수업일수 1/4선)');
    expect(gnu.map((e) => e.sourceId), ['8872']);
    final hanbat = HanbatAcademicSource.parse(
      fixture('hanbat-2025.json'),
      2025,
    ).where((e) => e.title == '제2학기 수강신청 확인 및 온라인 수강정정 기간');
    expect(hanbat.map((e) => e.sourceId), ['6956']);
  });

  final schools =
      <
        String,
        (String, String Function(String), List<AcademicEvent> Function(String))
      >{
        'ajou': (
          'ajou-2026.html',
          (b) =>
              repeatRow(b, '.b-cal-wrap', containing: '.b-cal-undergrad > li'),
          (b) => AjouAcademicSource.parse(b, 2026),
        ),
        'jeju': (
          'jeju-2026.html',
          (b) => repeatRow(b, 'li', containing: 'strong'),
          (b) => JejuAcademicSource.parse(b, 2026),
        ),
        'kmu': (
          'kmu-2026.html',
          (b) => repeatRow(b, '#schedule_month tbody[class^=ul_] > tr'),
          (b) => KmuAcademicSource.parse(b, 2026),
        ),
        'knu': (
          'knu-2026.html',
          (b) => repeatRow(b, '#calendar dl li'),
          (b) => KnuAcademicSource.parse(b, 2026),
        ),
        'kookmin': (
          'kookmin-2026.html',
          (b) => repeatRow(b, '#monthTable tr'),
          (b) => KookminAcademicSource.parse(b, 2026),
        ),
        'snu': (
          'snu-2026.html',
          (b) => repeatRow(b, 'section.calendar .work'),
          (b) => SnuAcademicSource.parse(b, 2026),
        ),
        'ssu': (
          'ssu-2026.html',
          (b) => repeatRow(b, '#calendar ul.tb > li'),
          (b) => SsuAcademicSource.parse(b, 2026),
        ),
        'ulsan': (
          'ulsan-2026.html',
          (b) => repeatRow(b, '.sch-monlist-wr .daily-li'),
          (b) => UlsanAcademicSource.parse(b, 2026),
        ),
        'seoultech': (
          'seoultech-2026-1.html',
          (b) => repeatRow(b, '.wrap_plugin_schedule table.schedule tbody tr'),
          (b) => SeoultechAcademicSource.parse(b, 2026, 1),
        ),
        'jbnu': (
          'jbnu-2026-1.html',
          (b) => repeatRow(b, 'dl.academic > div'),
          (b) => JbnuAcademicSource.parse(b, 2026, 1),
        ),
        'deu': (
          'deu-2026.html',
          (b) => repeatRow(b, 'table.tbl-basic-dleft tbody tr'),
          (b) => DeuAcademicSource.parse(b, 2026),
        ),
        'skku': (
          'skku-2026.html',
          repeatSkkuRow,
          (b) => SkkuAcademicSource.parse(b, 2026),
        ),
      };
  for (final MapEntry(key: school, value: (name, repeat, parse))
      in schools.entries) {
    test('$school imports a row published twice once', () {
      final body = fixture(name);
      final original = parse(body);
      final repeated = repeat(body);
      expect(repeated.length, greaterThan(body.length ~/ 2));
      String row(AcademicEvent e) => '${e.title}|${e.start}|${e.end}';
      expect(parse(repeated).map(row), original.map(row));
      // Every ID that was not after the repeated title is unchanged.
      expect(parse(repeated).first.sourceId, original.first.sourceId);
    });
  }
}
