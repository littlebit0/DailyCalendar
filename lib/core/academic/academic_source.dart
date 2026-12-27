import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

class AcademicEvent {
  const AcademicEvent({
    required this.sourceId,
    required this.title,
    required this.start,
    required this.end,
    required this.url,
  });

  final String sourceId;
  final String title;
  final DateTime start;
  final DateTime end; // Exclusive, date-only end, as in CalendarEvent.
  final String url;

  String dailyId(String universityId) {
    final hash = sha256
        .convert(utf8.encode('daily-academic-v1:$universityId:$sourceId'))
        .toString();
    return '${hash.substring(0, 8)}-${hash.substring(8, 12)}-'
        '${hash.substring(12, 16)}-${hash.substring(16, 20)}-${hash.substring(20, 32)}';
  }

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'title': title,
    'start': start.toIso8601String(),
    'end': end.toIso8601String(),
    'url': url,
  };

  factory AcademicEvent.fromJson(Map<String, dynamic> json) => AcademicEvent(
    sourceId: json['sourceId'] as String,
    title: json['title'] as String,
    start: DateTime.parse(json['start'] as String),
    end: DateTime.parse(json['end'] as String),
    url: json['url'] as String,
  );
}

/// A published calendar day. DateTime rolls 2월 30일 over to 3월 2일, so a day
/// that does not exist is rejected instead of moved.
DateTime academicDate(int year, int month, int day) {
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    throw const FormatException('Invalid academic date');
  }
  return date;
}

abstract interface class AcademicSource {
  String get id;
  String get name;
  Uri get website;
  Future<List<AcademicEvent>> fetch(int year);
  void close();
}

/// Adds [event] to rows identified by start date and title only. When an
/// earlier row differs just in its last day, that row moves to an ID that also
/// names its last day; [event] keeps the plain ID, as in earlier releases where
/// the later row won. Verbatim repeats stay one event.
void addByStartAndTitle(
  Map<String, AcademicEvent> events,
  AcademicEvent event,
) {
  String withEnd(DateTime end) => '${event.sourceId}:${end.toIso8601String()}';
  final prior = events[event.sourceId];
  if (prior != null && prior.end != event.end) {
    final id = withEnd(prior.end);
    events[id] = AcademicEvent(
      sourceId: id,
      title: prior.title,
      start: prior.start,
      end: prior.end,
      url: prior.url,
    );
  }
  events.remove(withEnd(event.end));
  events[event.sourceId] = event;
}

/// Events of [year] from two yearly pages that may both list its January and
/// February. The [previous] page supplies those only while [current] does not,
/// so rows the school reworded in the new page are not kept twice.
List<AcademicEvent> joinAcademicPages(
  List<AcademicEvent> previous,
  List<AcademicEvent> current,
  int year,
) {
  final first = DateTime(year);
  final listsWinter = current.any(
    (e) => !e.start.isBefore(first) && e.start.isBefore(DateTime(year, 3)),
  );
  final events = {
    for (final e in previous)
      if (!listsWinter || e.start.isBefore(first)) e.sourceId: e,
    for (final e in current) e.sourceId: e,
  };
  return [
    for (final e in events.values)
      if (e.start.isBefore(DateTime(year + 1)) && e.end.isAfter(first)) e,
  ]..sort((a, b) => a.start.compareTo(b.start));
}

/// One published date range; [last] is the inclusive final day.
typedef AcademicCalendarRecord = ({
  String title,
  DateTime start,
  DateTime last,
});

/// Calendar year of a period's first day when only months are published under
/// a heading for [headingMonth] of [year]: a winter period listed under January
/// ("12.22 ~ 1.12") began in the year before.
int academicRangeStartYear(
  int year,
  int headingMonth,
  int startMonth,
  int lastMonth,
) => startMonth > headingMonth && lastMonth < startMonth ? year - 1 : year;

/// Calendar year of a period's last day when only its month is published:
/// a last month earlier than the start month is in the following year.
int academicRangeEndYear(DateTime start, int lastMonth) =>
    lastMonth < start.month ? start.year + 1 : start.year;

/// Whether [row] repeats [prior] exactly. Schools sometimes publish a row
/// twice; another row under the same ID is a conflict, not a repeat.
bool isRepeatedRow(AcademicEvent? prior, AcademicEvent row) {
  if (prior == null) return false;
  if (jsonEncode(prior.toJson()) != jsonEncode(row.toJson())) {
    throw const FormatException('Conflicting published academic event');
  }
  return true;
}

/// Rejects failed or oversized responses before parsing.
void checkAcademicResponse(http.Response response) {
  if (response.statusCode != 200 || response.bodyBytes.length > 8000000) {
    throw const FormatException('Academic source unavailable');
  }
}

/// Keeps the first of the rows a school published twice with the same title
/// and period. Call it after IDs are assigned, so a dropped row still uses up
/// its number and the IDs after it stay as they were.
List<AcademicEvent> withoutRepeatedRows(Iterable<AcademicEvent> events) {
  final published = <(String, DateTime, DateTime)>{};
  return [
    for (final event in events)
      if (published.add((event.title, event.start, event.end))) event,
  ];
}

/// Builds date-only events for [year] with stable title/occurrence IDs.
List<AcademicEvent> academicCalendarEvents(
  List<AcademicCalendarRecord> records,
  int year,
  String url,
) {
  // Fully ordered so occurrence IDs never depend on the feed's row order.
  records.sort((a, b) {
    final start = a.start.compareTo(b.start);
    if (start != 0) return start;
    final title = a.title.compareTo(b.title);
    return title != 0 ? title : a.last.compareTo(b.last);
  });
  final identities = <String, int>{};
  final seen = <String>{};
  final result = <AcademicEvent>[];
  for (final record in records) {
    if (record.last.isBefore(record.start)) {
      throw const FormatException('Invalid academic period');
    }
    final end = DateTime(
      record.last.year,
      record.last.month,
      record.last.day + 1,
    );
    if (!record.start.isBefore(DateTime(year + 1)) ||
        !end.isAfter(DateTime(year))) {
      continue;
    }
    final signature =
        '${record.title}:${record.start.toIso8601String()}:${record.last.toIso8601String()}';
    if (!seen.add(signature)) {
      continue; // Some feeds repeat the same row.
    }
    // Neither public source supplies stable event IDs. Titles, start-year and
    // occurrence order keep date-only corrections on an existing imported event.
    final titleHash = sha256.convert(utf8.encode(record.title)).toString();
    final identity = '${record.start.year}:$titleHash';
    final occurrence = identities.update(
      identity,
      (value) => value + 1,
      ifAbsent: () => 0,
    );
    result.add(
      AcademicEvent(
        sourceId: '$identity:$occurrence',
        title: record.title,
        start: record.start,
        end: end,
        url: url,
      ),
    );
  }
  if (result.isEmpty) {
    throw const FormatException('No published academic calendar');
  }
  return result;
}

/// Schools publish a year from January on, so the [empty] months after the
/// last one in which an event starts are not published yet. An empty month
/// before it, or a year in which nothing starts, is an incomplete response.
void checkUnpublishedMonths(Set<int> empty, int lastStarted) {
  if (lastStarted == 0 || empty.any((month) => month < lastStarted)) {
    throw const FormatException('Incomplete academic calendar year');
  }
}

/// Converts a small HTML fragment to plain text.
String academicHtmlText(String value) => value
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAllMapped(RegExp(r'&#([xX][0-9a-fA-F]+|\d+);'), (match) {
      final encoded = match.group(1)!;
      final code = encoded.toLowerCase().startsWith('x')
          ? int.parse(encoded.substring(1), radix: 16)
          : int.parse(encoded);
      if (code <= 0 || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) {
        throw const FormatException('Invalid HTML character');
      }
      return String.fromCharCode(code);
    })
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&')
    .trim();

/// A school whose calendar is completed from separate notices or guides. When
/// only such a supplement cannot be read, [fetch] returns the calendar itself.
abstract interface class SupplementedAcademicSource implements AcademicSource {
  /// Whether the last [fetch] had to leave a supplement out.
  bool get supplementMissing;
}
