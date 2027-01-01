import 'dart:io';

import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/features/calendar/widgets/calendar_top_screen.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/friends/application/friends_service.dart';
import 'package:daily/features/friends/application/received_service.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:daily/features/friends/domain/friend_calendar.dart';
import 'package:daily/features/friends/domain/sharing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/fake_friend_server.dart';

Map<String, Object?> _item(String title, {String day = '2027-01-05'}) => {
  'id': title,
  'startDate': day,
  'endDate': '${day.substring(0, 8)}06',
  'title': title,
};

FriendCalendar _calendar(List<Map<String, Object?>> items) =>
    FriendCalendar(uid: 'kim', nickname: '민지', tag: '1', items: items);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('service', () {
    late EventCommandHarness events;
    late FakeFriendServer server;
    late FriendsService friends;
    late ReceivedService received;
    late File file;

    ReceivedService open() =>
        ReceivedService(friends: friends, file: () async => file);
    Map<String, Set<String>> shown() => {
      for (final calendar in received.calendars.value)
        calendar.nickname: {
          for (final item in calendar.items) item['title']! as String,
        },
    };

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      events = await EventCommandHarness.create();
      await events.settings.saveGoogleAccount(
        const GoogleAccount(email: 'a@example.com'),
      );
      server = FakeFriendServer();
      server.shared['kim'] = (tag: '1', items: [_item('회의')]);
      server.shared['lee'] = (tag: '1', items: [_item('운동')]);
      friends = FriendsService(
        api: FriendsApi(
          Uri.parse('https://friends.test'),
          httpClient: server.client,
        ),
        settings: events.settings,
        googleAuth: FakeGoogleAuth('a@example.com'),
        appleSignIn: AppleSignInService(
          settingsRepository: events.settings,
          targetPlatform: TargetPlatform.android,
        ),
      );
      final directory = await Directory.systemTemp.createTemp('received');
      addTearDown(() => directory.delete(recursive: true));
      file = File('${directory.path}/friends.json');
      received = open();
      addTearDown(() => received.dispose());
      await friends.signIn(FriendSignIn.google);
      await received.sync();
    });

    test('only what changed is fetched again', () async {
      expect(shown(), {
        'kim 이름': {'회의'},
        'lee 이름': {'운동'},
      });
      server.requests.clear();
      await received.sync();
      expect(server.requests, ['GET /v1/shared']);

      server.requests.clear();
      server.shared['kim'] = (tag: '2', items: [_item('회의'), _item('점심')]);
      server.shared.remove('lee');
      await received.sync();
      expect(server.requests, ['GET /v1/shared', 'GET /v1/shared/kim']);
      expect(shown(), {
        'kim 이름': {'회의', '점심'},
      });
    });

    test('the last known events are there without the server', () async {
      server.offline = true;
      received.dispose();
      received = open();
      await received.sync();
      expect(shown().keys, {'kim 이름', 'lee 이름'});
      // Nobody shares any more; the file must not bring them back.
      server
        ..offline = false
        ..shared.clear();
      await received.sync();
      server.offline = true;
      received.dispose();
      received = open();
      await received.sync();
      expect(shown(), isEmpty);
    });

    test('logging out removes them from the device', () async {
      expect(await file.exists(), isTrue);
      await friends.signOut();
      expect(shown(), isEmpty);
      await received.sync();
      expect(await file.exists(), isFalse);
    });

    test('a session that another request finds ended removes them', () async {
      server.sessions.clear();
      await expectLater(friends.load(), throwsA(isA<FriendsException>()));
      expect(shown(), isEmpty);
      await received.sync();
      expect(await file.exists(), isFalse);
    });

    test('a logout while they are fetched drops the answer', () async {
      server.shared['kim'] = (tag: '2', items: [_item('점심')]);
      server.beforeShared = () async {
        server.beforeShared = null;
        await friends.signOut();
        await friends.signIn(FriendSignIn.google);
        server.offline = true;
      };
      await received.sync();
      expect(await friends.signedIn(), isTrue);
      expect(shown(), isEmpty);
      expect(await file.exists(), isFalse);
    });

    test('a removed friend is gone without another answer', () async {
      server.afterRemove = () => server.offline = true;
      await friends.removeFriend(const Person(uid: 'lee', nickname: 'lee 이름'));
      expect(shown().keys, {'kim 이름'});
      await received.sync();
      expect(await file.readAsString(), isNot(contains('운동')));
      received.dispose();
      received = open();
      await received.sync();
      expect(shown().keys, {'kim 이름'});
    });

    test('an answer from before a removal does not bring it back', () async {
      server.shared['lee'] = (tag: '2', items: [_item('수영')]);
      server.beforeShared = () async {
        server.beforeShared = null;
        await friends.removeFriend(
          const Person(uid: 'lee', nickname: 'lee 이름'),
        );
        server.offline = true;
      };
      await received.sync();
      expect(shown().keys, {'kim 이름'});
      expect(await file.readAsString(), isNot(contains('lee')));
    });

    test('a file that could not be written is written later', () async {
      final blocker = Directory('${file.path}.part');
      await blocker.create();
      server.shared.remove('lee');
      await received.sync();
      expect(shown().keys, {'kim 이름'});
      expect(await file.readAsString(), contains('운동'));

      await blocker.delete();
      await received.sync();
      expect(await file.readAsString(), isNot(contains('운동')));
    });

    test('a session the server ended removes them too', () async {
      server.sessions.clear();
      await received.sync();
      expect(shown(), isEmpty);
      expect(await file.exists(), isFalse);
    });
  });

  group('calendar', () {
    test('an event cannot be changed and is named after the friend', () {
      final events = _calendar([
        {..._item('회의'), 'location': '회의실'},
        _item('바쁜 날')..remove('title'),
        {..._item('제목 없음'), 'title': ''},
        {'id': 'broken'},
      ]).events;
      final shown = [
        for (final event in events)
          ...event.inRange(
            DateTime(2027, 1, 5),
            DateTime(2027, 1, 6),
            busy: '바쁨',
          ),
      ];
      expect(
        [for (final event in shown) event.title],
        ['민지 · 회의', '민지 · 바쁨', '민지'],
      );
      final event = shown.first;
      expect(event.startAt, DateTime(2027, 1, 5));
      expect(event.endAt, DateTime(2027, 1, 6));
      expect(event.category.label, '민지');
      expect(event.location, '회의실');
      expect(calendarEventCanMove(event), isFalse);
      expect(isShareable(event), isFalse);
      expect(todayCardSummary(shown, DateTime(2027, 1, 5, 9)), (
        next: null,
        done: 0,
        total: 0,
      ));
    });

    test('what the sharing side sends is read back', () {
      final start = DateTime(2027, 1, 4, 10, 30);
      final event = CalendarEvent(
        id: 'a',
        title: '수업',
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: 1,
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.weekly,
          byDay: const ['MO', 'WE'],
          until: DateTime(2027, 1, 13),
          excludedDates: [DateTime(2027, 1, 6)],
        ),
        createdAt: start,
        updatedAt: start,
      );
      final content = sharedContent(
        event,
        const ShareRule(detail: true),
        timeZone: null,
      );
      final shown = _calendar([
        {'id': 'x', ...content},
      ]).events.single.inRange(start, DateTime(2027, 2), busy: '');
      expect(
        [for (final event in shown) event.startAt],
        [start, DateTime(2027, 1, 11, 10, 30), DateTime(2027, 1, 13, 10, 30)],
      );
    });

    test('an occurrence keeps its real length when the clock changes', () {
      List<CalendarEvent> shown(String start, String end) =>
          _calendar([
                {
                  'id': 'x',
                  'startAt': start,
                  'endAt': end,
                  'timeZone': 'America/New_York',
                  'recurrence': {'frequency': 'weekly', 'interval': 1},
                },
              ]).events.single
              .inRange(DateTime(2027, 3, 6), DateTime(2027, 3, 23), busy: '')
              .toList();
      // 01:30 to 03:30, and from 01:30 across the change on 2027-03-14.
      for (final (start, end, hours) in [
        ('2027-03-07T06:30:00.000Z', '2027-03-07T08:30:00.000Z', 2),
        ('2027-03-14T06:30:00.000Z', '2027-03-14T07:30:00.000Z', 1),
      ]) {
        final events = shown(start, end);
        expect(events.length, greaterThan(1));
        for (final event in events) {
          expect(event.duration, Duration(hours: hours));
        }
      }
    });

    // Run with TZ=America/New_York to see 02:30 skipped on the device.
    test('a time that this device skips stays on the clock of the friend', () {
      for (final frequency in ['daily', 'weekly']) {
        final shown =
            _calendar([
              {
                'id': 'x',
                'startAt': '2027-03-06T17:30:00.000Z',
                'endAt': '2027-03-06T18:30:00.000Z',
                'timeZone': 'Asia/Seoul',
                'recurrence': {'frequency': frequency, 'interval': 1},
              },
            ]).events.single.inRange(
              DateTime(2027, 3, 12),
              DateTime(2027, 3, 23),
              busy: '',
            );
        expect(
          shown.map((event) => event.startAt.toUtc()),
          containsAll([
            DateTime.utc(2027, 3, 13, 17, 30),
            DateTime.utc(2027, 3, 20, 17, 30),
          ]),
          reason: frequency,
        );
      }
    });

    // 09:00 in New York, whose clock changes on 2027-03-14; the 2nd Tuesday
    // keeps its weekday there even where it is already Wednesday.
    for (final (name, rule, expected) in [
      (
        'weekly',
        {'frequency': 'weekly', 'interval': 1},
        [DateTime.utc(2027, 3, 9, 14), DateTime.utc(2027, 3, 16, 13)],
      ),
      (
        'monthly by weekday',
        {'frequency': 'monthly', 'interval': 1, 'details': '{"byDay":["2TU"]}'},
        [DateTime.utc(2027, 3, 9, 14), DateTime.utc(2027, 4, 13, 13)],
      ),
    ]) {
      test('$name repeats follow the clock of the friend', () {
        final event = _calendar([
          {
            'id': 'x',
            'startAt': '2027-02-09T14:00:00.000Z',
            'endAt': '2027-02-09T15:00:00.000Z',
            'timeZone': 'America/New_York',
            'recurrence': rule,
          },
        ]).events.single;
        final shown = event
            .inRange(DateTime(2027, 3, 8), DateTime(2027, 4, 20), busy: '')
            .toList();
        expect(
          shown.map((event) => event.startAt.toUtc()),
          containsAll(expected),
        );
        expect(shown.first.startAt.toUtc(), expected.first);
        expect(shown.first.startAt.isUtc, isFalse);
        expect(shown.first.duration, const Duration(hours: 1));
        // The day of an occurrence shows it, and the days beside it do not.
        final day = shown.last.startAt;
        List<CalendarEvent> on(int offset) => event
            .inRange(
              DateTime(day.year, day.month, day.day + offset),
              DateTime(day.year, day.month, day.day + offset + 1),
              busy: '',
            )
            .toList();
        expect([on(-1).length, on(0).length, on(1).length], [0, 1, 0]);
      });
    }
  });
}
