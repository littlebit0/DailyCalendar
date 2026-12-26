import '../../features/events/domain/calendar_event.dart';

/// 브리핑 시각 기준으로 아직 남아 있는 일정만, 종일 우선·시작 순으로 고른다.
///
/// 완료·삭제 일정과 브리핑 시각 이전에 끝난 일정은 뺀다. 브리핑 시각에 정확히
/// 끝나는 일정도 뺀다. 시작과 끝이 같은 일정(마감 등)은 브리핑 시각보다 이를 때만
/// 뺀다.
List<CalendarEvent> remainingBriefingEvents(
  Iterable<CalendarEvent> events,
  DateTime briefingAt,
) {
  return events.where((event) {
    if (event.isDeleted || event.completed) return false;
    if (event.allDay) return true;
    if (!event.endAt.isAfter(event.startAt)) {
      return !event.endAt.isBefore(briefingAt);
    }
    return event.endAt.isAfter(briefingAt);
  }).toList()..sort((a, b) {
    if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
    return a.startAt.compareTo(b.startAt);
  });
}

/// 시간 일정의 `시작~끝` 표기. 시각은 [clock]으로 쓰고, 브리핑 날짜가 아닌 시각에는
/// `M/d`를 붙인다.
String briefingTimeRange(
  CalendarEvent event,
  DateTime briefingDay, {
  required String Function(DateTime value) clock,
}) {
  final start = _clock(event.startAt, briefingDay, clock);
  if (!event.endAt.isAfter(event.startAt)) return start;
  return '$start~${_clock(event.endAt, briefingDay, clock)}';
}

String _clock(
  DateTime time,
  DateTime day,
  String Function(DateTime value) clock,
) {
  final sameDay =
      time.year == day.year && time.month == day.month && time.day == day.day;
  return sameDay ? clock(time) : '${time.month}/${time.day} ${clock(time)}';
}
