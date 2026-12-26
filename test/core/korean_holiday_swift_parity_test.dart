import 'dart:io';

import 'package:daily/core/calendar/korean_holiday_service.dart';
import 'package:daily/core/calendar/korean_lunar_calendar.dart';
import 'package:flutter_test/flutter_test.dart';

// #1493: Siri and the iPhone wallpaper calculate the holidays in Swift. Both
// sides are compared with the same list; test_siri_korean_holidays.py is the
// Swift half.
void main() {
  test('the app matches the holiday list shared with Swift', () {
    String date(DateTime value) =>
        '${value.year}-${'${value.month}'.padLeft(2, '0')}-'
        '${'${value.day}'.padLeft(2, '0')}';
    expect(
      [
        for (final holiday in KoreanHolidayService().holidaysInRange(
          DateTime(2000),
          DateTime(2052),
        ))
          '${date(holiday.date)} ${holiday.title}',
      ],
      File(
        'tool/tests/fixtures/korean-holidays-2000-2051.txt',
      ).readAsLinesSync(),
    );
  });

  test('the Swift lunar table is the one of the app', () {
    final source = File('apple_siri/DailySiriIntents.swift').readAsStringSync();
    final table = source
        .split('// BEGIN LUNAR HOLIDAYS')[1]
        .split('// END LUNAR HOLIDAYS')[0]
        .replaceAll(RegExp('//.*'), '');
    int monthDay(int year, int month, int day) {
      final solar = const KoreanLunarCalendar().toSolar(
        year: year,
        month: month,
        day: day,
      )!;
      return solar.month * 100 + solar.day;
    }

    expect(
      [
        for (final match in RegExp(r'\d+').allMatches(table))
          int.parse(match[0]!),
      ],
      [
        for (var year = 1900; year <= 2050; year++) ...[
          monthDay(year, 1, 1),
          monthDay(year, 4, 8),
          monthDay(year, 8, 15),
        ],
      ],
    );
    expect(
      const KoreanLunarCalendar().toSolar(year: 2051, month: 1, day: 1),
      isNull,
    );
  });
}
