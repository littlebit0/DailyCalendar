import 'package:daily/core/calendar/korean_holiday_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// #1354: CI also runs this file in Australia/Sydney, where daylight saving
/// starts on the first Sunday of October and that day has 23 hours.
void main() {
  final service = KoreanHolidayService();

  List<String> titled(int year, String title) => [
    for (final holiday in service.holidaysInRange(
      DateTime(year),
      DateTime(year + 1),
    ))
      if (holiday.title.contains(title))
        '${holiday.date.month}-${holiday.date.day}',
  ];

  test('2025 Chuseok keeps its dates and its substitute holiday', () {
    expect(titled(2025, '추석'), ['10-5', '10-6', '10-7']);
    expect(titled(2025, '대체공휴일'), contains('10-8'));
  });

  test('every holiday is one calendar day from midnight to midnight', () {
    for (final event in service.holidayEventsInRange(
      DateTime(2013),
      DateTime(2036),
    )) {
      final day = event.startAt;
      expect(day, DateTime(day.year, day.month, day.day), reason: event.id);
      expect(
        event.endAt,
        DateTime(day.year, day.month, day.day + 1),
        reason: event.id,
      );
    }
  });

  test('2027 National Foundation Day ends at midnight', () {
    final events = service.holidayEventsInRange(
      DateTime(2027, 10, 3),
      DateTime(2027, 10, 4),
    );
    expect(events.single.endAt, DateTime(2027, 10, 4));
  });

  test('a day is a public holiday exactly when the year lists it', () {
    final service = KoreanHolidayService();
    for (final year in [2025, 2026, 2027, 2025]) {
      final listed = {
        for (final holiday in service.holidaysInRange(
          DateTime(year),
          DateTime(year + 1),
        ))
          holiday.date,
      };
      for (
        var day = DateTime(year);
        day.year == year;
        day = DateTime(day.year, day.month, day.day + 1)
      ) {
        expect(
          service.isPublicHoliday(day.add(const Duration(hours: 9))),
          listed.contains(day),
          reason: '$day',
        );
      }
    }
  });
}
