import 'dart:convert';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'academic_source.dart';

/// Seoul and WISE publish separate calendars, with explicit dates in every row.
class DonggukAcademicSource implements AcademicSource {
  DonggukAcademicSource({this.wise = false, http.Client? client})
    : _client = client ?? http.Client();
  DonggukAcademicSource.wiseCampus({http.Client? client})
    : this(wise: true, client: client);

  final bool wise;
  final http.Client _client;

  @override
  String get id => wise ? 'dongguk-wise' : 'dongguk-seoul';
  @override
  String get name => wise ? '동국대학교 WISE캠퍼스' : '동국대학교 서울캠퍼스';
  @override
  Uri get website => Uri.https(
    wise ? 'wise.dongguk.ac.kr' : 'www.dongguk.edu',
    '/schedule/detail',
    {'schedule_info_seq': '22'},
  );

  @override
  Future<List<AcademicEvent>> fetch(int year) async {
    final events = <AcademicEvent>[];
    // Seoul publishes March–February; WISE publishes January–December.
    // Reading the previous page also retains winter periods spanning January.
    for (final pageYear in [year - 1, year]) {
      if (pageYear == year) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      final response = await _client
          .get(
            website.replace(
              queryParameters: {
                'schedule_info_seq': '22',
                'schedule_start_date': '$pageYear',
              },
            ),
          )
          .timeout(const Duration(seconds: 20));
      checkAcademicResponse(response);
      events.addAll(
        parse(
          utf8.decode(response.bodyBytes),
          pageYear,
          wise: wise,
          allowUnpublished: !wise && pageYear == year,
        ).where(
          (e) =>
              e.start.isBefore(DateTime(year + 1)) &&
              e.end.isAfter(DateTime(year)),
        ),
      );
    }
    // WISE may repeat December's spanning event in January's calendar.
    final unique = <String, AcademicEvent>{};
    for (final event in events) {
      final key = '${event.title}:${event.start}:${event.end}';
      unique[key] = event;
    }
    if (unique.isEmpty) {
      throw const FormatException('Empty Dongguk calendar');
    }
    return unique.values.toList()..sort((a, b) => a.start.compareTo(b.start));
  }

  /// [allowUnpublished] returns no events for a Seoul page that shows only its
  /// "no schedule" notice (observed for 2028 on 2026-12-28).
  static List<AcademicEvent> parse(
    String body,
    int pageYear, {
    bool wise = false,
    bool allowUnpublished = false,
  }) {
    final document = html.parse(body);
    final heading = document
        .querySelector('.cont_tit')
        ?.text
        .replaceAll(RegExp(r'\s+'), '');
    if ((wise
            ? heading != '$pageYear학년도학사일정'
            : !RegExp(r'^\d{4}학년도교내일정$').hasMatch(heading ?? '')) ||
        document
                .querySelector('input[name=schedule_info_seq]')
                ?.attributes['value'] !=
            '22') {
      throw const FormatException('Unexpected Dongguk calendar year');
    }
    final months = <int>{};
    final events = <AcademicEvent>[];
    final occurrences = <String, int>{};
    DateTime date(String value) {
      final match = RegExp(
        r'^\s*(\d{4})\.(\d{2})\.(\d{2})\.\s*$',
      ).firstMatch(value);
      if (match == null) throw const FormatException('Invalid Dongguk date');
      final y = int.parse(match[1]!);
      final m = int.parse(match[2]!);
      final d = int.parse(match[3]!);
      return academicDate(y, m, d);
    }

    final rows = document.querySelectorAll('.schedule table.tbl tbody > tr');
    if (allowUnpublished &&
        rows.length == 1 &&
        rows.single.text.trim() == '등록된 일정이 없습니다.') {
      return const [];
    }
    for (final row in rows) {
      final header = row.querySelector('th');
      final cells = row.querySelectorAll('td');
      if (header == null || cells.length != 2) {
        throw const FormatException('Invalid Dongguk calendar row');
      }
      final m = int.tryParse(header.querySelector('p')?.text.trim() ?? '');
      final y = int.tryParse(header.querySelector('span')?.text.trim() ?? '');
      if (m == null ||
          m < 1 ||
          m > 12 ||
          y == null ||
          y != pageYear + (!wise && m <= 2 ? 1 : 0)) {
        throw const FormatException('Unexpected Dongguk calendar month');
      }
      months.add(m);
      final range = cells[0].text.trim().split('~');
      if (range.length > 2) {
        throw const FormatException('Invalid Dongguk range');
      }
      final start = date(range.first);
      final last = date(range.last);
      if (start.year != y || start.month != m || last.isBefore(start)) {
        throw const FormatException('Unexpected Dongguk period');
      }
      final department = cells[1].querySelector('p')?.text.trim() ?? '';
      final link = cells[1].querySelector('a.schedule_btn')?.attributes['href'];
      for (final extra in cells[1].querySelectorAll('p, a.schedule_btn')) {
        extra.remove();
      }
      final title = cells[1].text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title.isEmpty) throw const FormatException('Missing Dongguk title');
      if (isGraduateOnly(title, department)) continue;
      final key = '$title:${start.toIso8601String()}';
      final occurrence = occurrences.update(
        key,
        (n) => n + 1,
        ifAbsent: () => 0,
      );
      events.add(
        AcademicEvent(
          sourceId: '$key:$occurrence',
          title: title,
          start: start,
          end: DateTime(last.year, last.month, last.day + 1),
          url: link == null
              ? 'https://${wise ? 'wise.dongguk.ac.kr' : 'www.dongguk.edu'}/schedule/detail?schedule_info_seq=22&schedule_start_date=$pageYear'
              : Uri.https(
                  wise ? 'wise.dongguk.ac.kr' : 'www.dongguk.edu',
                  '/',
                ).resolve(link).toString(),
        ),
      );
    }
    // WISE simply omits months it has not published, so a page with fewer
    // months cannot be told from an incomplete one: both stay an error (#1470).
    if (months.length != 12 || events.isEmpty) {
      throw const FormatException('Incomplete Dongguk calendar');
    }
    return events;
  }

  /// Graduate-only entries: the title names the graduate school, or a graduate
  /// office is the sole organiser. Joint offices (`학사지원팀/대학원실`) and
  /// titles that also name undergraduates (`학부·대학원 수강신청`) stay.
  /// The combined bachelor-master application (`학·석사연계과정 신청`) is run by
  /// the graduate office alone, so it is left out by the same rule.
  static bool isGraduateOnly(String title, String department) =>
      (title.contains('대학원') && !title.contains('학부')) ||
      (department.contains('대학원') && !department.contains('/'));

  @override
  void close() => _client.close();
}
