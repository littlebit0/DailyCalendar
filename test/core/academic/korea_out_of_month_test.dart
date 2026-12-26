import 'dart:io';

import 'package:daily/core/academic/academic_source.dart';
import 'package:daily/core/academic/korea_academic_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// KU's published 2026 months, with rows added under the given months (#1509).
Future<List<AcademicEvent>> _fetch(
  Map<int, List<String>> added, {
  bool sejong = false,
  List<String> lastDecember = const [],
}) async {
  final source = KoreaAcademicSource(
    sejong: sejong,
    client: MockClient((request) async {
      final query = Uri.splitQueryString(request.body);
      final month = query['month']!.padLeft(2, '0');
      var body = File(
        'test/fixtures/academic/korea-${sejong ? 'sejong-' : ''}'
        '${query['year']}-$month.html',
      ).readAsStringSync();
      final dates = query['year'] == '2026'
          ? added[int.parse(month)] ?? const <String>[]
          : lastDecember;
      for (final date in dates) {
        final end = body.lastIndexOf('</tbody>');
        body = body.replaceRange(
          end,
          end,
          '<tr><th>$date</th><td>시험용 일정</td></tr>',
        );
      }
      return http.Response(
        body,
        200,
        headers: {'content-type': 'text/html;charset=utf-8'},
      );
    }),
  );
  try {
    return await source.fetch(2026);
  } finally {
    source.close();
  }
}

void main() {
  final unexpected = throwsA(
    isA<FormatException>().having(
      (e) => e.message,
      'message',
      'Unexpected KU period',
    ),
  );
  List<AcademicEvent> added(List<AcademicEvent> events) =>
      events.where((e) => e.title == '시험용 일정').toList();

  Future<void> fails(Map<int, List<String>> rows, bool sejong) =>
      expectLater(_fetch(rows, sejong: sejong), unexpected);

  for (final sejong in [false, true]) {
    final campus = sejong ? 'Sejong' : 'Seoul';

    // One fetch waits three seconds between months, so cases run together.
    test('$campus takes a row of another month once, from its own', () async {
      final published = (await _fetch({}, sejong: sejong)).length;
      await Future.wait([
        for (final (row, start, end) in [
          ('10.01', DateTime(2026, 10), DateTime(2026, 10, 2)),
          ('10.01 ~ 10.31', DateTime(2026, 10), DateTime(2026, 11)),
          ('12.01', DateTime(2026, 12), DateTime(2026, 12, 2)),
        ])
          () async {
            final events = await _fetch({
              start.month: [row],
              11: [row.replaceAll(' ', '\n\t')],
            }, sejong: sejong);
            expect(events, hasLength(published + 1), reason: row);
            expect(added(events).single.start, start);
            expect(added(events).single.end, end);
          }(),
        () async {
          final events = await _fetch({
            10: ['10.01 ~ 11.01'],
            11: ['10.01 ~ 11.01'],
          }, sejong: sejong);
          expect(events, hasLength(published + 1));
          expect(added(events).single.end, DateTime(2026, 11, 2));
        }(),
      ]);
    });

    test('$campus rejects a row its own month lacks, or reversed', () async {
      await Future.wait([
        for (final row in ['10.01', '10.01 ~ 10.31', '12.01'])
          fails({
            11: [row],
          }, sejong),
        fails({
          11: ['11.20 ~ 11.10', '11.20 ~ 11.10'],
        }, sejong),
      ]);
    });

    test('$campus checks a December row against its own year', () async {
      await Future.wait([
        // Listed only by the preceding December: 2026's own row is missing.
        expectLater(
          _fetch(
            {
              11: ['12.19'],
            },
            sejong: sejong,
            lastDecember: ['12.19'],
          ),
          unexpected,
        ),
        // January's table shows last December's row, which that table lists.
        () async {
          final events = await _fetch(
            {
              1: ['12.19'],
            },
            sejong: sejong,
            lastDecember: ['12.19'],
          );
          expect(added(events), isEmpty);
        }(),
        // January's table shows it, but only this December lists it.
        fails({
          1: ['12.19'],
          12: ['12.19'],
        }, sejong),
      ]);
    });
  }
}
