import 'dart:convert';
import 'package:http/http.dart' as http;
import 'academic_source.dart';

/// University-wide calendar shared by the Seoul and Sejong campuses.
class HongikAcademicSource implements AcademicSource {
  HongikAcademicSource({http.Client? client})
    : _client = client ?? http.Client();
  final http.Client _client;
  static const _page =
      'https://www.hongik.ac.kr/kr/education/academic-schedule.do';
  @override
  String get id => 'hongik';
  @override
  String get name => '홍익대학교';
  @override
  Uri get website => Uri.parse(_page);
  @override
  Future<List<AcademicEvent>> fetch(int year) async {
    final pages = <List<AcademicEvent>>[];
    // Each feed runs to February of the next year; ranges that begin in
    // December and continue into [year] appear only in the previous feed.
    for (final selected in [year - 1, year]) {
      if (selected == year) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      final response = await _client
          .post(
            Uri.https('www.hongik.ac.kr', '/sso/APICipher.jsp'),
            body: {
              'data': jsonEncode({
                'url': '/schedule/get_schedule.php',
                'url2': '&GUBUN=',
                'url3': '0',
                'url4': '&YEAR=',
                'url5': '$selected',
              }),
            },
            headers: {
              'User-Agent': 'Mozilla/5.0 (compatible; DailyCalendar/1.0)',
            },
          )
          .timeout(const Duration(seconds: 25));
      checkAcademicResponse(response);
      pages.add(
        parse(
          utf8.decode(response.bodyBytes),
          selected,
          allowUnpublished: selected == year,
        ),
      );
    }
    final events = joinAcademicPages(pages.first, pages.last, year);
    if (events.isEmpty) {
      throw const FormatException('No published Hongik calendar');
    }
    return events;
  }

  /// Every row of the [year] feed, which spans into next year.
  /// [allowUnpublished] returns no events when the server answers with the
  /// year before instead (observed for 2027 on 2026-12-28).
  static List<AcademicEvent> parse(
    String body,
    int year, {
    bool allowUnpublished = false,
  }) {
    final data = jsonDecode(body);
    if (data is! Map || data['result'] != 'Y' || data['data'] is! List) {
      throw const FormatException('Invalid Hongik calendar');
    }
    final rows = data['data'] as List;
    if (allowUnpublished &&
        rows.isNotEmpty &&
        rows.every((row) => row is Map && row['YEAR'] == '${year - 1}')) {
      return const [];
    }
    final events = <String, AcademicEvent>{};
    for (final row in rows) {
      if (row is! Map ||
          row['YEAR'] != '$year' ||
          row['TITLE'] is! String ||
          row['START'] is! String ||
          row['END'] is! String) {
        throw const FormatException('Invalid Hongik record');
      }
      final start = row['START'] as String, end = row['END'] as String;
      // Month-only notices name no day, so they span the whole month instead of
      // pretending to happen on day 1.
      final first = _date(start), last = _date(end, lastDayOfMonth: true);
      if (last.isBefore(first)) {
        throw const FormatException('Invalid Hongik range');
      }
      final title = Uri.decodeComponent(
        (row['TITLE'] as String).replaceAll('+', ' '),
      ).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title.isEmpty) throw const FormatException('Empty Hongik title');
      final sourceId =
          '${first.toIso8601String().substring(0, 10)}/'
          '${last.toIso8601String().substring(0, 10)}/$title';
      events[sourceId] = AcademicEvent(
        sourceId: sourceId,
        title: title,
        start: first,
        end: DateTime(last.year, last.month, last.day + 1),
        url: _page,
      );
    }
    if (events.isEmpty) {
      throw const FormatException('No published Hongik calendar');
    }
    return events.values.toList()..sort((a, b) => a.start.compareTo(b.start));
  }

  static DateTime _date(String value, {bool lastDayOfMonth = false}) {
    final m = RegExp(r'^(\d{4})-(\d{2})(?:-(\d{2}))?$').firstMatch(value);
    if (m == null) throw const FormatException('Invalid Hongik date');
    final y = int.parse(m[1]!), mo = int.parse(m[2]!);
    final d = m[3] != null
        ? int.parse(m[3]!)
        : (lastDayOfMonth ? DateTime(y, mo + 1, 0).day : 1);
    return academicDate(y, mo, d);
  }

  @override
  void close() => _client.close();
}
