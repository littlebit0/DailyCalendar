import 'dart:async';
import 'dart:convert';

import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/notifications/recoverable_notification_service.dart';
import 'package:daily/core/notifications/schedule_digest.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('daily/native_notifications');
const _debounce = Duration(milliseconds: 20);

CalendarEvent _event(
  String title,
  DateTime start,
  DateTime end, {
  String? id,
  bool allDay = false,
  bool completed = false,
  RecurrenceRule recurrence = const RecurrenceRule(),
}) => CalendarEvent(
  id: id ?? title,
  title: title,
  memo: '비밀 메모',
  location: '비밀 장소',
  startAt: start,
  endAt: end,
  allDay: allDay,
  completed: completed,
  recurrence: recurrence,
  category: EventCategory.basic,
  colorValue: EventCategory.basic.colorValue,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  deviceId: 'test',
);

/// The real event database, reminder services and OS queue double, with a
/// digest server that answers what [answer] returns.
class _App {
  _App._(this.settings);

  final SettingsRepository settings;
  final database = AppDatabase.forTesting(NativeDatabase.memory());
  late final repository = DriftEventRepository(database);
  late final RecoverableNotificationService service;
  late final ScheduleDigestService digest;
  final requests = <Map<String, Object?>>[];
  final pending = <int, Map<Object?, Object?>>{};
  var now = DateTime(2026, 10, 19, 7);
  Map<String, String>? headers = {'Authorization': 'Bearer test'};
  var paid = true;

  /// Names everything unless a test replaces it.
  FutureOr<http.Response> Function(Map<String, Object?> body) answer = (body) =>
      _ok('AI: ${_titles(body).join(', ')}');

  static Future<_App> create({
    bool consent = true,
    bool evening = false,
    int? limit,
    Map<String, Object> stored = const {},
  }) async {
    SharedPreferences.setMockInitialValues({
      'language': 'korean',
      'aiDigestEnabled': consent,
      'eveningBriefingEnabled': evening,
      ...stored,
    });
    late final _App app;
    app = _App._(
      SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
        digestAvailable: true,
        now: () => app.now,
      ),
    );
    app.digest = ScheduleDigestService(
      settings: app.settings,
      endpoint: 'http://digest.test/',
      authorizationHeaders: () async => app.headers,
      allowed: () => app.paid,
      onReady: () async {
        if (app.settings.load().anyBriefingEnabled) await app.briefing();
      },
      debounce: _debounce,
      now: () => app.now,
      httpClient: MockClient((request) async {
        expect(request.url.toString(), 'http://digest.test/v1/digest');
        expect(request.headers['Authorization'], 'Bearer test');
        final body = jsonDecode(request.body) as Map<String, Object?>;
        app.requests.add(body);
        return app.answer(body);
      }),
    );
    app.service = RecoverableNotificationService(
      LocalNotificationService(
        settingsRepository: app.settings,
        eventRepository: app.repository,
        digest: app.digest,
        pendingRequestLimit: limit,
        now: () => app.now,
      ),
      app.settings,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          final args = call.arguments as Map?;
          if (call.method == 'schedule') app.pending[args!['id'] as int] = args;
          if (call.method.startsWith('cancel')) app.pending.remove(args?['id']);
          return call.method == 'initialize' ? true : null;
        });
    addTearDown(() async {
      app.digest.dispose();
      await app.database.close();
    });
    return app;
  }

  Future<void> briefing() {
    final current = settings.load();
    return service.scheduleMorningBriefing(
      hour: current.morningBriefingHour,
      minute: current.morningBriefingMinute,
    );
  }

  /// Until the digest had time to answer and be applied.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 250));

  String? body(DateTime at) => pending.values
      .where((r) => r['scheduledAtMillis'] == at.millisecondsSinceEpoch)
      // The fixed text says which day it is about on its first line.
      .map((r) => (r['body'] as String).split('\n').last)
      .singleOrNull;
}

http.Response _ok(String text) =>
    http.Response.bytes(utf8.encode(jsonEncode({'text': text})), 200);

Iterable<String> _titles(Map<String, Object?> body) =>
    (body['items']! as List).map((item) => (item as Map)['title'] as String);

DateTime _at(int day, [int hour = 0, int minute = 0]) =>
    DateTime(2026, 10, day, hour, minute);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await initializeDateFormatting('ko');
  });
  tearDownAll(() => debugDefaultTargetPlatformOverride = null);

  List<Object?> items(
    List<CalendarEvent> day, {
    List<CalendarEvent> earlier = const [],
    bool tomorrow = false,
    DateTime? deliverAt,
  }) {
    final request = buildDigestRequest(
      day: _at(20),
      deliverAt: deliverAt ?? (tomorrow ? _at(19, 21) : _at(20, 8)),
      tomorrow: tomorrow,
      locale: 'ko',
      hour24: true,
      dayEvents: day,
      earlierEvents: earlier,
      titleOf: (event) => event.title,
    );
    if (request == null) return const [];
    expect(request.body, isNot(contains('비밀')));
    final body = jsonDecode(request.body) as Map;
    expect(body['when'], tomorrow ? 'tomorrow' : 'today');
    expect(body['date'], '2026-10-20');
    return body['items'] as List;
  }

  group('items', () {
    test('every kind, in the agreed order, with overlaps and days left', () {
      expect(
        items(
          [
            _event('평가', _at(10), _at(31), allDay: true),
            _event('보고서', _at(20, 23, 59), _at(20, 23, 59)),
            _event('약속', _at(20, 18), _at(20, 20)),
            _event('생일', _at(20), _at(21), allDay: true),
            _event('수업', _at(20, 13), _at(20, 17)),
            _event('면담', _at(20, 16), _at(20, 18)),
          ],
          earlier: [
            _event('과제', _at(17, 12), _at(17, 12)),
            _event('낸 과제', _at(17, 12), _at(17, 12), completed: true),
            _event('끝난 수업', _at(17, 9), _at(17, 10)),
            _event('오래된 과제', _at(12, 12), _at(12, 12)),
          ],
        ),
        [
          {
            'kind': 'timed',
            'title': '수업',
            'start': '13:00',
            'end': '17:00',
            'overlaps': ['면담'],
          },
          {
            'kind': 'timed',
            'title': '면담',
            'start': '16:00',
            'end': '18:00',
            'overlaps': ['수업'],
          },
          {'kind': 'timed', 'title': '약속', 'start': '18:00', 'end': '20:00'},
          {'kind': 'allDay', 'title': '생일'},
          {
            'kind': 'period',
            'title': '평가',
            'from': '2026-10-10',
            'to': '2026-10-30',
            'daysLeft': 10,
          },
          {'kind': 'due', 'title': '보고서', 'at': '23:59'},
          {'kind': 'overdue', 'title': '과제', 'date': '2026-10-17'},
        ],
      );
    });

    test('the last day of a period has 0 days left', () {
      final period = items([_event('축제', _at(18), _at(21), allDay: true)]);
      expect((period.single! as Map)['daysLeft'], 0);
    });

    test('nights and longer events stay within the day', () {
      List<String> span(DateTime start, DateTime end) {
        final item =
            items([_event('밤', start, end)], tomorrow: true).single! as Map;
        return [item['start'] as String, item['end'] as String];
      }

      expect(span(_at(20, 22), _at(21)), ['22:00', '24:00']);
      expect(span(_at(20, 22), _at(21, 2)), ['22:00', '02:00']);
      expect(span(_at(19, 22), _at(20, 2)), ['00:00', '02:00']);
      expect(span(_at(20, 9), _at(22, 18)), ['09:00', '24:00']);
      // Ended exactly at this midnight: it belongs to the day before.
      expect(
        items([_event('어제', _at(19, 22), _at(20))], tomorrow: true),
        isEmpty,
      );
    });

    test(
      'a deadline still open when the evening text comes is not overdue',
      () {
        final earlier = [
          _event('밤 마감', _at(19, 23, 59), _at(19, 23, 59)),
          _event('낮 마감', _at(19, 12), _at(19, 12)),
        ];
        final result = items(
          [_event('수업', _at(20, 9), _at(20, 10))],
          earlier: earlier,
          tomorrow: true,
        );
        expect(result.map((i) => (i! as Map)['title']), ['수업', '낮 마감']);
      },
    );

    test('nothing is asked without events, for a blank title or over 50', () {
      final late = [_event('과제', _at(17, 12), _at(17, 12))];
      expect(items([], earlier: late), isEmpty);
      expect(items([_event(' ', _at(20), _at(21), allDay: true)]), isEmpty);
      List<CalendarEvent> many(int count) => [
        for (var i = 0; i < count; i++)
          _event('일정 $i', _at(20, 9), _at(20, 10)),
      ];
      expect(items(many(51)), isEmpty);
      expect(items(many(50), earlier: late), hasLength(50));
    });
  });

  test('every title must be named, also one inside another', () {
    expect(digestNamesAll('과제 발표와 과제가 있어요.', {'과제', '과제 발표'}), isTrue);
    expect(digestNamesAll('과제 발표가 있어요.', {'과제', '과제 발표'}), isFalse);
    expect(digestNamesAll('긴\n제목이 있어요.', {'긴 제목'}), isTrue);
  });

  test('the fixed text comes first, then the answer replaces it', () async {
    final app = await _App.create(evening: true);
    await app.repository.save(
      _event(
        '수업',
        _at(12, 13),
        _at(12, 17),
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      ),
    );
    await app.briefing();
    expect(app.pending, hasLength(28));
    expect(app.body(_at(19, 8)), '13:00~17:00 수업');
    expect(app.body(_at(19, 21)), '13:00~17:00 수업');
    expect(app.requests, isEmpty);

    await app.settle();
    expect(app.pending, hasLength(28));
    expect(app.body(_at(21, 8)), 'AI: 수업');
    expect(app.body(_at(21, 21)), 'AI: 수업');
    // Only the first 3 days of each, soonest first.
    expect(app.body(_at(22, 8)), '13:00~17:00 수업');
    expect(app.requests.map((r) => '${r['when']} ${r['date']}'), [
      'today 2026-10-19',
      'tomorrow 2026-10-20',
      'today 2026-10-20',
      'tomorrow 2026-10-21',
      'today 2026-10-21',
      'tomorrow 2026-10-22',
    ]);

    // The same content is not asked again, also after a restart.
    await app.briefing();
    await app.settle();
    expect(app.requests, hasLength(6));
    expect(app.body(_at(19, 8)), 'AI: 수업');
  });

  test('Android can open the whole answer', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    addTearDown(
      () => debugDefaultTargetPlatformOverride = TargetPlatform.macOS,
    );
    // The plugin refuses times before the real clock.
    final app = await _App.create()
      ..now = DateTime(2100, 10, 19, 7);
    final sent = <Map<Object?, Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dexterous.com/flutter/local_notifications'),
          (call) async {
            if (call.method == 'zonedSchedule') sent.add(call.arguments as Map);
            return call.method == 'pendingNotificationRequests' ? [] : true;
          },
        );
    await app.repository.save(
      _event('수업', DateTime(2100, 10, 19, 13), DateTime(2100, 10, 19, 14)),
    );
    await app.briefing();
    await app.settle();
    final args = sent.lastWhere((args) => args['body'] == 'AI: 수업');
    final style = (args['platformSpecifics'] as Map)['styleInformation'] as Map;
    final message = (style['messages'] as List).single as Map;
    expect(message['text'], 'AI: 수업');
    expect((message['person'] as Map)['name'], 'Daily 비서');
    expect(args['title'], 'Daily 비서');
  });

  test('without events the server is not asked', () async {
    final app = await _App.create(evening: true);
    await app.briefing();
    await app.settle();
    expect(app.requests, isEmpty);
    expect(app.body(_at(19, 8)), '오늘 등록된 일정이 없어요.');
    expect(app.body(_at(19, 21)), '내일 등록된 일정이 없어요.');
  });

  test('edits in a row are asked about once', () async {
    final app = await _App.create();
    for (final title in ['하나', '둘', '셋']) {
      await app.repository.save(
        _event(title, _at(19, 13), _at(19, 14), id: 'same'),
      );
      await app.briefing();
    }
    await app.settle();
    expect(app.requests.map(_titles), [
      ['셋'],
    ]);
  });

  test(
    'a late answer does not replace the briefing of changed events',
    () async {
      final app = await _App.create();
      final late = Completer<http.Response>();
      app.answer = (body) =>
          _titles(body).first == '전' ? late.future : _ok('AI: 후');
      await app.repository.save(_event('전', _at(19, 13), _at(19, 14), id: 'e'));
      await app.briefing();
      await app.settle();
      expect(app.requests, hasLength(1));

      await app.repository.save(_event('후', _at(19, 13), _at(19, 14), id: 'e'));
      // Saving does not wait for the open request.
      await app.briefing().timeout(const Duration(seconds: 1));
      expect(app.body(_at(19, 8)), '13:00~14:00 후');
      late.complete(_ok('AI: 전'));
      await app.settle();
      expect(app.body(_at(19, 8)), 'AI: 후');
    },
  );

  test('content being fetched is not asked about twice', () async {
    final app = await _App.create();
    final open = Completer<http.Response>();
    app.answer = (_) => open.future;
    await app.repository.save(_event('수업', _at(19, 13), _at(19, 14)));
    await app.briefing();
    await app.settle();
    // Scheduled again, as after a memo edit, and past the debounce.
    await app.briefing();
    await app.settle();
    open.complete(_ok('AI: 수업'));
    await app.settle();
    expect(app.requests, hasLength(1));
    expect(app.body(_at(19, 8)), 'AI: 수업');
  });

  test('the text is asked for again in the chosen clock', () async {
    final app = await _App.create();
    app.answer = (body) =>
        _ok(body['hour24'] == true ? '13:00 수업' : '오후 1시 수업');
    await app.repository.save(_event('수업', _at(19, 13), _at(19, 14)));
    await app.briefing();
    await app.settle();
    expect(app.body(_at(19, 8)), '13:00 수업');
    await app.settings.save(app.settings.load().copyWith(use24HourTime: false));
    await app.briefing();
    await app.settle();
    expect(app.body(_at(19, 8)), '오후 1시 수업');
    expect(app.requests, hasLength(2));
  });

  test('a text without every title is dropped and not asked again', () async {
    final app = await _App.create();
    app.answer = (_) => _ok('일정이 있어요.');
    await app.repository.save(_event('수업', _at(19, 13), _at(19, 14)));
    for (var i = 0; i < 2; i++) {
      await app.briefing();
      await app.settle();
    }
    expect(app.body(_at(19, 8)), '13:00~14:00 수업');
    expect(app.requests, hasLength(1));
  });

  test(
    'a failure keeps the fixed text and waits before asking again',
    () async {
      final app = await _App.create();
      app.answer = (_) => http.Response('{}', 502);
      await app.repository.save(_event('수업', _at(19, 13), _at(19, 14)));
      await app.repository.save(_event('시험', _at(20, 13), _at(20, 14)));
      for (var i = 0; i < 2; i++) {
        await app.briefing();
        await app.settle();
      }
      expect(app.requests, hasLength(1));
      expect(app.body(_at(19, 8)), '13:00~14:00 수업');
      app
        ..answer = ((body) => _ok('AI: ${_titles(body).join()}'))
        ..now = app.now.add(ScheduleDigestService.retryDelay);
      await app.briefing();
      await app.settle();
      expect(app.body(_at(19, 8)), 'AI: 수업');
    },
  );

  test('signed out, nothing is sent', () async {
    final app = await _App.create();
    app.headers = null;
    await app.repository.save(_event('수업', _at(19, 13), _at(19, 14)));
    await app.briefing();
    await app.settle();
    expect(app.requests, isEmpty);
    expect(app.body(_at(19, 8)), '13:00~14:00 수업');
  });

  test(
    'nothing is sent before consent, or stored after it is withdrawn',
    () async {
      final app = await _App.create(consent: false);
      await app.repository.save(_event('수업', _at(19, 13), _at(19, 14)));
      await app.briefing();
      await app.settle();
      expect(app.requests, isEmpty);

      await app.settings.save(
        app.settings.load().copyWith(aiDigestEnabled: true),
      );
      app.answer = (body) async {
        await app.settings.resetAll();
        return _ok('AI: 수업');
      };
      await app.briefing();
      await app.settle();
      expect(app.requests, hasLength(1));
      expect(app.settings.digestState, isNull);
    },
  );

  test('cancelled briefings are not asked about any more', () async {
    final app = await _App.create();
    for (final day in [19, 20]) {
      await app.repository.save(_event('수업 $day', _at(day, 13), _at(day, 14)));
    }
    await app.briefing();
    await app.service.cancelMorningBriefing();
    await app.settle();
    expect(app.requests, isEmpty);

    // Also those behind a request that is already open.
    final open = Completer<http.Response>();
    app.answer = (_) => open.future;
    await app.briefing();
    await app.settle();
    await app.settings.save(
      app.settings.load().copyWith(morningBriefingEnabled: false),
    );
    await app.service.cancelMorningBriefing();
    open.complete(_ok('AI: 수업 19'));
    await app.settle();
    expect(app.requests, hasLength(1));
  });

  test('at most 20 calls a day', () async {
    final app = await _App.create(
      stored: {
        'scheduleDigest.v1': jsonEncode({'day': '2026-10-19', 'calls': 19}),
      },
    );
    for (final day in [19, 20, 21]) {
      await app.repository.save(_event('수업 $day', _at(day, 13), _at(day, 14)));
    }
    await app.briefing();
    await app.settle();
    expect(app.requests, hasLength(1));

    app.now = _at(20, 7);
    await app.briefing();
    await app.settle();
    expect(app.requests, hasLength(3));
  });

  test('both briefings share the pending limit and are cancelled', () async {
    final app = await _App.create(evening: true, limit: 10);
    await app.briefing();
    expect(app.pending, hasLength(10));
    expect(app.body(_at(23, 21)), isNotNull);
    expect(app.body(_at(24, 8)), isNull);

    await app.settings.save(
      app.settings.load().copyWith(morningBriefingEnabled: false),
    );
    await app.briefing();
    expect(
      app.pending.values.map((r) => (r['payload'] as String).split(':').first),
      everyElement('evening_briefing'),
    );
    await app.service.cancelMorningBriefing();
    expect(app.pending, isEmpty);
  });

  test('what arrived is kept, only what is still to come changes', () async {
    final app = await _App.create();
    app.answer = (_) => http.Response('', 500);
    final inbox = app.settings.briefingInbox;
    await app.repository.save(_event('전', _at(19, 13), _at(19, 14), id: 'e'));
    await app.briefing();
    expect(inbox.received, isEmpty);
    expect(inbox.next, _at(19, 8));

    app.now = _at(19, 9);
    await app.repository.save(_event('후', _at(20, 13), _at(20, 14), id: 'e'));
    await app.briefing();
    expect(inbox.received.map((m) => m.text), ['오늘의 일정\n13:00~14:00 전']);
    expect(inbox.next, _at(20, 8));

    await app.service.cancelMorningBriefing();
    expect(inbox.received, hasLength(1));
    expect(inbox.next, isNull);
  });

  test('a briefing cancelled for the pending limit does not arrive', () async {
    final app = await _App.create(limit: 10);
    await app.briefing();
    // Nearer reminders take the place of the later briefings.
    for (var day = 20; day < 25; day++) {
      final event = _event(
        '회의 $day',
        _at(day, 13),
        _at(day, 14),
      ).copyWith(reminderMinutesBeforeList: [10]);
      await app.repository.save(event);
      await app.service.scheduleEventReminder(event);
    }
    final left = app.pending.values
        .where((r) => (r['payload'] as String).contains('briefing'))
        .length;
    expect(left, lessThan(10));
    app.now = _at(31, 9);
    expect(app.settings.briefingInbox.received, hasLength(left));
  });

  test('a tapped notification names its message', () async {
    final app = await _App.create();
    await app.briefing();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var payload =
        app.pending.values.firstWhere(
              (r) =>
                  r['scheduledAtMillis'] == _at(19, 8).millisecondsSinceEpoch,
            )['payload']
            as String;
    messenger.setMockMethodCallHandler(
      _channel,
      (call) async => call.method == 'takeTapped' ? payload : null,
    );
    Future<void> tap() => messenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(const MethodCall('tapped')),
      (_) {},
    );
    await tap();
    expect(app.settings.briefingInbox.tapped.value?.at, _at(19, 8));

    app.settings.briefingInbox.tapped.value = null;
    payload = 'event:123';
    await tap();
    expect(app.settings.briefingInbox.tapped.value, isNull);
  });

  test('a build without a server has neither, whatever is stored', () async {
    SharedPreferences.setMockInitialValues({
      'eveningBriefingEnabled': true,
      'aiDigestEnabled': true,
    });
    expect(ScheduleDigestService.configuredEndpoint, isEmpty);
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    expect(settings.load().eveningBriefingEnabled, isFalse);
    expect(settings.load().aiDigestEnabled, isFalse);
  });

  test('the choices of this device are not in the synced settings', () async {
    final app = await _App.create();
    await app.settings.save(
      app.settings.load().copyWith(
        eveningBriefingEnabled: true,
        eveningBriefingHour: 22,
        themeMode: AppThemeMode.dark,
      ),
    );
    final fields = app.settings.settingsSyncDocument().fields.keys;
    expect(fields, contains('themeMode'));
    expect(fields.where((f) => f.contains(RegExp('evening|Digest'))), isEmpty);
  });

  test('without a pass the fixed text comes back', () async {
    final app = await _App.create();
    final at = DateTime(2026, 10, 19, 8);
    await app.repository.save(
      _event('회의', DateTime(2026, 10, 19, 10), DateTime(2026, 10, 19, 11)),
    );
    await app.briefing();
    await app.settle();
    expect(app.body(at), startsWith('AI: '));
    final asked = app.requests.length;
    app.paid = false;
    await app.briefing();
    await app.settle();
    expect(app.body(at), allOf(contains('회의'), isNot(startsWith('AI: '))));
    expect(app.requests, hasLength(asked));
  });
}
