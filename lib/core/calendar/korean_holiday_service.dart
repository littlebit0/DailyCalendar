import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_category.dart';
import 'calendar_event_movement.dart';
import 'korean_lunar_calendar.dart';

class KoreanHoliday {
  const KoreanHoliday({required this.date, required this.title});

  final DateTime date;
  final String title;
}

class KoreanHolidayService {
  KoreanHolidayService({KoreanLunarCalendar? lunarCalendar})
    : _lunarCalendar = lunarCalendar ?? const KoreanLunarCalendar();

  final KoreanLunarCalendar _lunarCalendar;

  // 관공서의 공휴일에 관한 규정 제3조 대체공휴일 시행일: 설·추석·어린이날 대통령령 제24828호(2013. 11. 5.), 국경일 제31930호(2021. 8. 4.), 부처님 오신 날·기독탄신일 제33448호(2023. 5. 4.).
  static final _lunarAndChildrenSubstituteSince = DateTime(2013, 11, 5);
  static final _nationalDaySubstituteSince = DateTime(2021, 8, 4);
  static final _buddhaAndChristmasSubstituteSince = DateTime(2023, 5, 4);

  static const christmasTitle = '성탄절';
  static const _legacyChristmasTitle = '기독탄신일';

  /// Maps a holiday event id saved before 12-25 was renamed (기독탄신일 to
  /// 성탄절) to the id generated now, so stored orders keep matching.
  static String currentEventId(String id) =>
      id.startsWith('kr-holiday-') && id.contains(_legacyChristmasTitle)
      ? id.replaceAll(_legacyChristmasTitle, christmasTitle)
      : id;

  List<KoreanHoliday> holidaysInRange(DateTime start, DateTime end) {
    final startYear = start.year - 1;
    final endYear = end.year + 1;
    final holidays = <KoreanHoliday>[];
    for (var year = startYear; year <= endYear; year++) {
      holidays.addAll(_holidaysForYear(year));
    }
    return holidays
        .where(
          (holiday) =>
              !holiday.date.isBefore(_dayStart(start)) &&
              holiday.date.isBefore(_dayStart(end)),
        )
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
  }

  List<CalendarEvent> holidayEventsInRange(
    DateTime start,
    DateTime end, {
    EventCategory category = EventCategory.holiday,
  }) {
    return holidaysInRange(start, end)
        .map(
          (holiday) => CalendarEvent(
            id: 'kr-holiday-${holiday.date.year}-${holiday.date.month}-${holiday.date.day}-${holiday.title}',
            title: holiday.title,
            startAt: holiday.date,
            endAt: shiftCalendarDateByDays(holiday.date, 1),
            allDay: true,
            category: category,
            colorValue: category.colorValue,
            createdAt: holiday.date,
            updatedAt: holiday.date,
            syncStatus: 'synced',
            readOnly: true,
            systemEvent: true,
            holiday: true,
          ),
        )
        .toList();
  }

  /// The holidays of each year asked for. A calendar asks for every day it
  /// draws (#1871). Not dates: those move when the time zone changes.
  final _publicHolidays = <int, Set<(int, int, int)>>{};

  bool isPublicHoliday(DateTime date) => (_publicHolidays[date.year] ??= {
    for (final KoreanHoliday(:date) in _holidaysForYear(date.year))
      (date.year, date.month, date.day),
  }).contains((date.year, date.month, date.day));

  List<KoreanHoliday> _holidaysForYear(int year) {
    final byDate = <DateTime, List<String>>{};
    final substituteGroups = <List<DateTime>>[];
    final singleSubstituteDates = <DateTime>{};

    void add(DateTime date, String title) {
      final day = _dayStart(date);
      byDate.putIfAbsent(day, () => <String>[]).add(title);
    }

    void addFixed(
      int month,
      int day,
      String title, {
      DateTime? substituteSince,
    }) {
      final date = DateTime(year, month, day);
      add(date, title);
      if (substituteSince != null && !date.isBefore(substituteSince)) {
        singleSubstituteDates.add(date);
      }
    }

    addFixed(1, 1, '신정');
    addFixed(3, 1, '삼일절', substituteSince: _nationalDaySubstituteSince);
    if (year >= 2027) {
      addFixed(5, 1, '노동절', substituteSince: DateTime(2026, 5, 1));
    }
    addFixed(5, 5, '어린이날', substituteSince: _lunarAndChildrenSubstituteSince);
    addFixed(6, 6, '현충일');
    if (year >= 2026) {
      addFixed(7, 17, '제헌절', substituteSince: DateTime(2026, 5, 11));
    }
    addFixed(8, 15, '광복절', substituteSince: _nationalDaySubstituteSince);
    addFixed(10, 3, '개천절', substituteSince: _nationalDaySubstituteSince);
    addFixed(10, 9, '한글날', substituteSince: _nationalDaySubstituteSince);
    addFixed(
      12,
      25,
      christmasTitle,
      substituteSince: _buddhaAndChristmasSubstituteSince,
    );

    final lunarNewYear = _lunarCalendar.toSolar(year: year, month: 1, day: 1);
    if (lunarNewYear != null) {
      final group = [
        shiftCalendarDateByDays(lunarNewYear, -1),
        lunarNewYear,
        shiftCalendarDateByDays(lunarNewYear, 1),
      ];
      add(group[0], '설날 연휴');
      add(group[1], '설날');
      add(group[2], '설날 연휴');
      substituteGroups.add(group);
    }

    final buddhaBirthday = _lunarCalendar.toSolar(year: year, month: 4, day: 8);
    if (buddhaBirthday != null) {
      add(buddhaBirthday, '부처님 오신 날');
      if (!buddhaBirthday.isBefore(_buddhaAndChristmasSubstituteSince)) {
        singleSubstituteDates.add(buddhaBirthday);
      }
    }

    final chuseok = _lunarCalendar.toSolar(year: year, month: 8, day: 15);
    if (chuseok != null) {
      final group = [
        shiftCalendarDateByDays(chuseok, -1),
        chuseok,
        shiftCalendarDateByDays(chuseok, 1),
      ];
      add(group[0], '추석 연휴');
      add(group[1], '추석');
      add(group[2], '추석 연휴');
      substituteGroups.add(group);
    }

    final occupied = byDate.keys.toSet();
    for (final date in singleSubstituteDates) {
      final day = _dayStart(date);
      final overlapsOtherHoliday = (byDate[day]?.length ?? 0) > 1;
      if (_isWeekend(day) || overlapsOtherHoliday) {
        final substitute = _nextAvailableBusinessDay(
          shiftCalendarDateByDays(day, 1),
          occupied,
        );
        add(substitute, '대체공휴일');
        occupied.add(substitute);
      }
    }

    for (final group in substituteGroups) {
      if (group.first.isBefore(_lunarAndChildrenSubstituteSince)) {
        continue;
      }
      final needsSubstitute =
          group.any((date) => date.weekday == DateTime.sunday) ||
          group.any((date) => (byDate[_dayStart(date)]?.length ?? 0) > 1);
      if (needsSubstitute) {
        final substitute = _nextAvailableBusinessDay(
          shiftCalendarDateByDays(group.last, 1),
          occupied,
        );
        add(substitute, '대체공휴일');
        occupied.add(substitute);
      }
    }

    return byDate.entries
        .map(
          (entry) => KoreanHoliday(
            date: entry.key,
            title: entry.value.toSet().join(' · '),
          ),
        )
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
  }

  DateTime _nextAvailableBusinessDay(DateTime start, Set<DateTime> occupied) {
    var candidate = _dayStart(start);
    while (_isWeekend(candidate) || occupied.contains(candidate)) {
      candidate = shiftCalendarDateByDays(candidate, 1);
    }
    return candidate;
  }

  bool _isWeekend(DateTime date) {
    return date.weekday == DateTime.saturday || date.weekday == DateTime.sunday;
  }

  DateTime _dayStart(DateTime value) {
    return DateTime(value.year, value.month, value.day);
  }
}
