import 'dart:io';

import 'package:daily/core/academic/academic_source.dart';
import 'package:daily/core/academic/kunsan_academic_source.dart';
import 'package:daily/core/academic/kwangwoon_academic_source.dart';
import 'package:daily/core/academic/mokpo_academic_source.dart';
import 'package:daily/core/academic/namhae_academic_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

String fixture(String name) =>
    File('test/fixtures/academic/$name').readAsStringSync();

/// Publishes the row holding [title] once more right after itself, with
/// [date] replaced when given.
String repeatRow(
  String body,
  String selector,
  String title, {
  String? date,
  String? dateSelector,
}) {
  final document = html.parse(body);
  final row = document
      .querySelectorAll(selector)
      .firstWhere((row) => row.text.contains(title));
  final copy = row.clone(true);
  if (date != null) copy.querySelector(dateSelector!)!.text = date;
  row.parent!.insertBefore(copy, row.nextElementSibling);
  // Tables group a month with a rowspan on its first row.
  for (Element? r = row; r != null; r = r.previousElementSibling) {
    final span = r.children.first.attributes['rowspan'];
    if (span == null) continue;
    r.children.first.attributes['rowspan'] = '${int.parse(span) + 1}';
    break;
  }
  return document.outerHtml;
}

void main() {
  void expectSameEvents(List<AcademicEvent> rows, List<AcademicEvent> before) {
    expect(rows.map((e) => e.toJson()), before.map((e) => e.toJson()));
  }

  test('Kwangwoon imports a verbatim repeat once and rejects a conflict', () {
    final body = fixture('kwangwoon-2026.html');
    final before = KwangwoonAcademicSource.parse(body, 2026);
    final event = before.firstWhere((e) => e.start.month == 3);
    String repeat([String? date]) => repeatRow(
      body,
      '.schedule-this-year .list li',
      event.title,
      date: date,
      dateSelector: 'strong',
    );
    expectSameEvents(KwangwoonAcademicSource.parse(repeat(), 2026), before);
    final day =
        '${'${event.start.month}'.padLeft(2, '0')}.'
        '${'${event.start.day}'.padLeft(2, '0')}(월)';
    expect(
      () => KwangwoonAcademicSource.parse(repeat('$day~12.31(목)'), 2026),
      throwsFormatException,
    );
  });

  test('Mokpo imports a verbatim repeat once and rejects a conflict', () {
    final body = fixture('mokpo-2026-1.html');
    final before = MokpoAcademicSource.parse(body, 2026, 1);
    final event = before.first;
    String repeat([String? date]) => repeatRow(
      body,
      '.yearSchdulWrap .scheList li',
      event.title,
      date: date,
      dateSelector: 'dt',
    );
    expectSameEvents(MokpoAcademicSource.parse(repeat(), 2026, 1), before);
    final day =
        '${'${event.start.month}'.padLeft(2, '0')}.'
        '${'${event.start.day}'.padLeft(2, '0')}.';
    expect(
      () => MokpoAcademicSource.parse(repeat('$day~12.31.'), 2026, 1),
      throwsFormatException,
    );
  });

  test('Kunsan imports a verbatim repeat once and rejects a conflict', () {
    final body = fixture('kunsan-2026.html');
    String repeat([String? date]) => repeatRow(
      body,
      'table.ctable02 tbody > tr',
      '1학기 수강신청 변경',
      date: date,
      dateSelector: 'td',
    );
    expectSameEvents(
      KunsanAcademicSource.parse(repeat(), 2026),
      KunsanAcademicSource.parse(body, 2026),
    );
    expect(
      () => KunsanAcademicSource.parse(repeat('03/03(화) ~ 03/10(화)'), 2026),
      throwsFormatException,
    );
  });

  test('Namhae imports a verbatim repeat once', () {
    final body = fixture('namhae-2026.html');
    expectSameEvents(
      NamhaeAcademicSource.parseAnnual(
        repeatRow(body, 'table.tb_3 tbody > tr', '2026-1학기 수강신청변경'),
        2026,
        'official',
      ),
      NamhaeAcademicSource.parseAnnual(body, 2026, 'official'),
    );
  });
}
