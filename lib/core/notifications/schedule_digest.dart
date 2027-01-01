import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../features/events/domain/calendar_event.dart';
import '../settings/settings_repository.dart';
import 'morning_briefing_body.dart';

/// What is sent for one briefing, and the hash its sentence is stored under.
class DigestRequest {
  DigestRequest._(this.body, this.date, this.titles)
    : hash = sha256.convert(utf8.encode(body)).toString();

  final String body;
  final String date;
  final Set<String> titles;
  final String hash;
}

const _maxItems = 50;
const _maxTitleLength = 300;

/// The request for the briefing about [day] that arrives at [deliverAt] (that
/// morning, or the evening before when [tomorrow]).
///
/// [dayEvents] are the events of [day]; [earlierEvents] those of the 7 days
/// before it, of which only deadlines not completed are sent. Null when the day
/// has no event, or when the server cannot take every one of them.
DigestRequest? buildDigestRequest({
  required DateTime day,
  required DateTime deliverAt,
  required bool tomorrow,
  required String locale,
  required bool hour24,
  required Iterable<CalendarEvent> dayEvents,
  required Iterable<CalendarEvent> earlierEvents,
  required String Function(CalendarEvent event) titleOf,
}) {
  final nextDay = DateTime(day.year, day.month, day.day + 1);
  final weekAgo = DateTime(day.year, day.month, day.day - 7);
  String title(CalendarEvent event) => _oneLine(titleOf(event));

  final events = remainingBriefingEvents(dayEvents, tomorrow ? day : deliverAt);
  if (events.isEmpty) return null;
  final timed = events.where((e) => !e.allDay && !_isDeadline(e)).toList();
  final allDay = [
    for (final event in events)
      if (event.allDay) (event: event, last: _lastDay(event)),
  ];
  bool multiDay(({CalendarEvent event, DateTime last}) e) =>
      e.last.isAfter(_dateOnly(e.event.startAt));

  final items = <Map<String, Object>>[
    for (final event in timed)
      {
        'kind': 'timed',
        'title': title(event),
        'start': event.startAt.isBefore(day) ? '00:00' : _time(event.startAt),
        'end': _end(event, day, nextDay),
        if (_overlaps(event, timed).map(title).toSet().toList()
            case final titles when titles.isNotEmpty)
          'overlaps': titles,
      },
    for (final e in allDay)
      if (!multiDay(e)) {'kind': 'allDay', 'title': title(e.event)},
    for (final e in allDay)
      if (multiDay(e))
        {
          'kind': 'period',
          'title': title(e.event),
          'from': _date(e.event.startAt),
          'to': _date(e.last),
          // In UTC a day is always 24 hours.
          'daysLeft': _utcDay(e.last).difference(_utcDay(day)).inDays,
        },
    for (final event in events)
      if (_isDeadline(event))
        {'kind': 'due', 'title': title(event), 'at': _time(event.startAt)},
  ];
  final overdue = [
    // A deadline earlier on the briefing's own day has passed as well.
    for (final event in [...earlierEvents, ...dayEvents])
      if (_isDeadline(event) &&
          !event.isDeleted &&
          !event.completed &&
          !event.startAt.isBefore(weekAgo) &&
          event.startAt.isBefore(deliverAt))
        event,
  ]..sort((a, b) => b.startAt.compareTo(a.startAt));
  if (items.length > _maxItems) return null;
  items.addAll([
    for (final event in overdue.take(_maxItems - items.length))
      {'kind': 'overdue', 'title': title(event), 'date': _date(event.startAt)},
  ]);
  final titles = {for (final item in items) item['title']! as String};
  if (titles.any((t) => t.isEmpty || t.length > _maxTitleLength)) return null;

  final date = _date(day);
  return DigestRequest._(
    jsonEncode({
      'when': tomorrow ? 'tomorrow' : 'today',
      'date': date,
      'locale': locale,
      'hour24': hour24,
      'items': items,
    }),
    date,
    titles,
  );
}

/// Whether [text] names every one of [titles].
///
/// The longest go first and are taken out, so "과제" is not found inside
/// "과제 발표".
@visibleForTesting
bool digestNamesAll(String text, Set<String> titles) {
  var rest = _oneLine(text);
  final longestFirst = titles.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final title in longestFirst) {
    if (!rest.contains(title)) return false;
    rest = rest.replaceAll(title, '\n');
  }
  return true;
}

bool _isDeadline(CalendarEvent event) =>
    !event.allDay && !event.endAt.isAfter(event.startAt);

Iterable<CalendarEvent> _overlaps(
  CalendarEvent event,
  List<CalendarEvent> timed,
) => timed.where(
  (other) =>
      !identical(other, event) &&
      other.startAt.isBefore(event.endAt) &&
      event.startAt.isBefore(other.endAt),
);

/// A night that ends the next day keeps its real end; anything longer fills
/// the day.
String _end(CalendarEvent event, DateTime day, DateTime nextDay) {
  final end = event.endAt;
  if (end.isBefore(nextDay)) return _time(end);
  final overnight =
      end.isAfter(nextDay) &&
      !event.startAt.isBefore(day) &&
      end.difference(event.startAt) < const Duration(days: 1);
  return overnight ? _time(end) : '24:00';
}

/// All-day events end at the midnight after their last day.
DateTime _lastDay(CalendarEvent event) {
  final end = event.normalizeAllDayBounds().endAt;
  return DateTime(end.year, end.month, end.day - 1);
}

DateTime _dateOnly(DateTime at) => DateTime(at.year, at.month, at.day);

DateTime _utcDay(DateTime at) => DateTime.utc(at.year, at.month, at.day);

String _two(int value) => value.toString().padLeft(2, '0');

String _time(DateTime at) => '${_two(at.hour)}:${_two(at.minute)}';

String _date(DateTime at) =>
    '${at.year.toString().padLeft(4, '0')}-${_two(at.month)}-${_two(at.day)}';

String _oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Gets briefing sentences from the digest server and keeps them on this
/// device under the hash of what was sent.
///
/// Nothing waits for it: briefings are scheduled with the sentence stored for
/// exactly their content, or with the fixed text. [onReady] asks for them to be
/// scheduled again, so a late answer for content that changed is never used.
class ScheduleDigestService {
  ScheduleDigestService({
    required SettingsRepository settings,
    required Future<Map<String, String>?> Function() authorizationHeaders,
    required Future<void> Function() onReady,
    bool Function()? allowed,
    String endpoint = configuredEndpoint,
    http.Client? httpClient,
    @visibleForTesting DateTime Function()? now,
    @visibleForTesting this.debounce = const Duration(seconds: 5),
  }) : _settings = settings,
       _authorizationHeaders = authorizationHeaders,
       _onReady = onReady,
       _allowed = allowed,
       _uri = Uri.parse('${endpoint.replaceAll(RegExp(r'/+$'), '')}/v1/digest'),
       _http = httpClient ?? http.Client(),
       _now = now ?? DateTime.now;

  /// Empty while the feature is off in this build.
  static const configuredEndpoint = String.fromEnvironment(
    'DAILY_DIGEST_ENDPOINT',
  );

  static const dailyLimit = 20;
  static const retryDelay = Duration(minutes: 10);

  // The server may try Gemini twice.
  static const _timeout = Duration(seconds: 60);

  /// Edits made in a row are asked about once.
  final Duration debounce;

  final SettingsRepository _settings;
  final Future<Map<String, String>?> Function() _authorizationHeaders;
  final Future<void> Function() _onReady;

  /// False while the account has not paid for the AI text.
  final bool Function()? _allowed;
  final Uri _uri;
  final http.Client _http;
  final DateTime Function() _now;

  /// The timer must not run in the caller's zone, which can hold a reminder
  /// reconciliation and its old snapshot.
  final Zone _zone = Zone.current;

  Map<String, DigestRequest> _wanted = {};
  Timer? _timer;
  var _running = false;
  var _disposed = false;
  DateTime? _retryAt;

  bool get enabled =>
      !_disposed &&
      _settings.load().aiDigestEnabled &&
      _allowed?.call() != false;

  /// The sentence stored for [request], if there is a usable one.
  String? textFor(DigestRequest request) {
    final text = _texts(_state())[request.hash]?['text'];
    return text is String && text.isNotEmpty ? text : null;
  }

  /// Replaces what is still to be fetched by [requests], soonest first.
  void request(List<DigestRequest> requests) {
    _timer?.cancel();
    final known = _texts(_state());
    _wanted = {
      for (final request in requests)
        if (!known.containsKey(request.hash)) request.hash: request,
    };
    if (_wanted.isEmpty || !enabled) return;
    _timer = _zone.run(() => Timer(debounce, _run));
  }

  Future<void> _run() async {
    // The running loop goes on with the new list.
    if (_running) return;
    _running = true;
    var ready = false;
    try {
      while (_wanted.isNotEmpty && _timer?.isActive != true && _mayCall()) {
        final request = _wanted.remove(_wanted.keys.first)!;
        // Asked for again while the same content was being fetched.
        if (_texts(_state()).containsKey(request.hash)) continue;
        ready = await _fetch(request) || ready;
      }
    } on Object catch (error) {
      // Offline, signed out or refused: the fixed text stays, and a later
      // schedule asks again.
      _retryAt = _now().add(retryDelay);
      debugPrint('Schedule digest failed: ${error.runtimeType}');
    } finally {
      _running = false;
    }
    if (!ready || !enabled) return;
    try {
      await _onReady();
    } on Object catch (error) {
      debugPrint('Schedule digest not applied: ${error.runtimeType}');
    }
  }

  bool _mayCall() =>
      enabled &&
      _retryAt?.isAfter(_now()) != true &&
      _callsToday(_state()) < dailyLimit;

  Future<bool> _fetch(DigestRequest request) async {
    final headers = await _authorizationHeaders();
    final authorization =
        headers?['Authorization'] ?? headers?['authorization'];
    if (authorization == null) throw StateError('signed out');
    // Turned off while the sign-in was read.
    if (!enabled) return false;
    final counted = _state();
    await _save({
      ...counted,
      'day': _date(_now()),
      'calls': _callsToday(counted) + 1,
    });
    final response = await _http
        .post(
          _uri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': authorization,
          },
          body: request.body,
        )
        .timeout(_timeout);
    var text = '';
    // The same content is refused again, so 400 is remembered like a bad text.
    if (response.statusCode != 400) {
      if (response.statusCode != 200) {
        throw http.ClientException('HTTP ${response.statusCode}');
      }
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      text = (body['text'] as String).trim();
      if (!digestNamesAll(text, request.titles)) text = '';
    }
    // Turned off or signed out meanwhile: keep nothing.
    if (!enabled) return false;
    final state = _state();
    final yesterday = _date(_now().subtract(const Duration(days: 1)));
    await _save({
      ...state,
      'texts': {
        for (final MapEntry(:key, :value) in _texts(state).entries)
          if ((value['date'] as String).compareTo(yesterday) >= 0) key: value,
        request.hash: {'date': request.date, 'text': text},
      },
    });
    return text.isNotEmpty;
  }

  int _callsToday(Map<String, Object?> state) =>
      state['day'] == _date(_now()) ? state['calls'] as int? ?? 0 : 0;

  Map<String, Map<String, Object?>> _texts(Map<String, Object?> state) => {
    for (final MapEntry(:key, :value)
        in (state['texts'] as Map? ?? const {}).entries)
      key as String: Map<String, Object?>.from(value as Map),
  };

  Map<String, Object?> _state() {
    try {
      return Map<String, Object?>.from(
        jsonDecode(_settings.digestState ?? '{}') as Map,
      );
    } on Object {
      return {};
    }
  }

  Future<void> _save(Map<String, Object?> state) =>
      _settings.saveDigestState(jsonEncode(state));

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _http.close();
  }
}
