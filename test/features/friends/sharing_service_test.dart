import 'dart:convert';

import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/calendar/detached_occurrence_id.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/time/device_time_zone.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/friends/application/friends_service.dart';
import 'package:daily/features/friends/application/sharing_service.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:daily/features/friends/domain/sharing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/fake_friend_server.dart';

const _work = EventCategory(id: 'custom_1', label: '회사', colorValue: 1);
const _detail = ShareRule(detail: true, memo: true, url: true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late EventCommandHarness events;
  late FakeFriendServer server;
  late FriendsService friends;
  late ValueNotifier<GoogleDriveSyncStatus> drive;
  late SharingService sharing;
  final today = DateTime.now();
  final start = DateTime(today.year, today.month, today.day + 1, 10);

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    events = await EventCommandHarness.create();
    await events.settings.saveGoogleAccount(
      const GoogleAccount(email: 'a@example.com'),
    );
    server = FakeFriendServer()..friends.add('kim');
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
    await friends.signIn(FriendSignIn.google);
    drive = ValueNotifier(GoogleDriveSyncStatus(lastSyncedAt: today));
    sharing = SharingService(
      friends: friends,
      events: events.repository,
      settings: events.settings,
      driveStatus: drive,
    );
    addTearDown(sharing.dispose);
  });

  Future<void> add(
    String id, {
    EventCategory category = _work,
    DateTime? at,
    RecurrenceRule recurrence = const RecurrenceRule(),
    String? memo,
  }) => events.commands.save(
    harnessEvent(
      id,
      at ?? start,
      recurrence: recurrence,
    ).copyWith(category: category, memo: memo),
  );

  /// Saves and waits for the upload that follows.
  Future<ShareGrant> share(
    ShareSettings Function(ShareGrant grant) change,
  ) async {
    final grant = await sharing.save(await sharing.grantFor('kim'), change);
    await sharing.sync();
    return grant;
  }

  ShareSettings category(ShareGrant grant, [ShareRule rule = _detail]) => grant
      .settings
      .copyWith(categories: {grant.categoryKey(_work.id)}, rule: rule);

  Map<String, Map<String, Object?>> uploaded() => server.items['kim'] ?? {};
  Set<Object?> titles() => {
    for (final item in uploaded().values) (item['content']! as Map)['title'],
  };
  int uploads() => server.requests
      .where((request) => request == 'POST /v1/grants/kim/items')
      .length;

  test('nothing is shared with a new friend', () async {
    await add('a');
    await sharing.sync();
    expect(server.requests.last, 'GET /v1/grants');
    expect(server.items, isEmpty);
  });

  test('a category shares its events and what is added later', () async {
    await add('a');
    await add('other', category: EventCategory.basic);
    await share(category);
    expect(titles(), {'a'});
    await add('b');
    await sharing.sync();
    expect(titles(), {'a', 'b'});
    await events.commands.delete('a');
    await sharing.sync();
    expect(titles(), {'b'});
    // Without a change nothing but the grants is asked for.
    server.requests.clear();
    await sharing.sync();
    expect(server.requests, ['GET /v1/grants']);
  });

  test('hidden beats single, and single beats the category', () async {
    for (final id in ['hidden', 'busy', 'plain']) {
      await add(id, memo: 'memo');
    }
    await add('single', category: EventCategory.basic, memo: 'memo');
    await share(
      (grant) => category(grant)
          .withEvent(grant.eventKey('hidden'), rule: _detail)
          .withEvent(grant.eventKey('hidden'), hide: true)
          .withEvent(grant.eventKey('busy'), rule: const ShareRule())
          .withEvent(
            grant.eventKey('single'),
            rule: const ShareRule(detail: true),
          ),
    );
    expect(uploaded(), hasLength(3));
    expect(titles(), {null, 'plain', 'single'});
    expect(
      [
        for (final item in uploaded().values)
          if ((item['content']! as Map).containsKey('memo'))
            (item['content']! as Map)['title'],
      ],
      ['plain'],
    );
  });

  test('what is not shown never leaves the device', () async {
    await add('secret-id', memo: 'secret-memo');
    await events.commands.setCompleted(
      (await events.repository.findById('secret-id'))!,
      true,
    );
    await share((grant) => category(grant, const ShareRule()));
    expect(uploaded(), hasLength(1));
    final sent = jsonEncode(server.bodies);
    for (final hidden in [
      'secret',
      _work.id,
      _work.label,
      'completed',
      'reminder',
      'deviceId',
    ]) {
      expect(sent, isNot(contains(hidden)), reason: hidden);
    }
    expect((uploaded().values.single['content']! as Map).keys, {
      'startAt',
      'endAt',
    });
  });

  test('school, holiday and long past events are not shared', () async {
    await add('lms:1');
    await add('holiday', category: EventCategory.holiday);
    await add('old', at: DateTime(today.year, today.month, today.day - 40));
    await add(
      'ended',
      at: DateTime(today.year, today.month, today.day - 60),
      recurrence: const RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        count: 5,
      ),
    );
    await add('recent', at: DateTime(today.year, today.month, today.day - 20));
    await add(
      'going on',
      at: DateTime(today.year - 1, today.month, 1),
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
    );
    final grant = await share(category);
    await share(
      (grant) => ShareSettings(
        categories: {
          ...grant.settings.categories,
          grant.categoryKey(EventCategory.holiday.id),
        },
        rule: _detail,
        included: {grant.eventKey('lms:1'): _detail},
      ),
    );
    expect(titles(), {'recent', 'going on'});
    expect(uploaded().keys, contains(grant.eventKey('recent')));
  });

  test('a day split off a series keeps the setting of the series', () async {
    const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
    await add('hidden', recurrence: weekly);
    await add('single', category: EventCategory.basic, recurrence: weekly);
    final day = DateTime(start.year, start.month, start.day + 7, 10);
    final later = DateTime(start.year, start.month, start.day + 14, 10);
    for (final id in ['hidden', 'single']) {
      await events.commands.setCompleted(
        await events.occurrence(id, day),
        true,
      );
      await events.commands.moveRecurringOccurrence(
        occurrence: await events.occurrence(id, later),
        targetStart: later.add(const Duration(hours: 2)),
        scope: RecurringMoveScope.future,
      );
    }
    final grant = await share(
      (grant) => category(grant)
          .withEvent(grant.eventKey('hidden'), hide: true)
          .withEvent(grant.eventKey('single'), rule: _detail),
    );
    expect(titles(), {'single'});
    // The series before, the completed day and the moved series.
    expect(uploaded(), hasLength(3));
    expect(
      uploaded().values.where(
        (i) => (i['of'] as List?)?.last == grant.eventKey('single'),
      ),
      hasLength(2),
    );
  });

  test(
    'a day that came back and was split off again is still hidden',
    () async {
      const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
      await add('series', recurrence: weekly);
      final day = DateTime(start.year, start.month, start.day + 7, 10);
      for (var i = 0; i < 4; i++) {
        await events.repository.save(
          harnessEvent(
            detachedOccurrenceId('series', day, number: i + 1),
            day,
          ).copyWith(category: _work),
        );
      }
      await events.exclude('series', day);
      final grant = await share(category);
      expect(uploaded(), hasLength(5));
      // Sent with the category too, so that hiding needs no other upload.
      expect(
        uploaded().values.where(
          (i) => listEquals(i['of'] as List?, [grant.eventKey('series')]),
        ),
        hasLength(4),
      );
      await share(
        (grant) =>
            category(grant).withEvent(grant.eventKey('series'), hide: true),
      );
      expect(uploaded(), isEmpty);
    },
  );

  test('a day completed by an older version in another time zone is shared '
      'with its series', () async {
    const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
    await add('series', recurrence: weekly);
    // 10:00 here was 13:00 there.
    final there = DateTime(start.year, start.month, start.day + 7, 13);
    final day = DateTime(start.year, start.month, start.day + 7, 10);
    await events.repository.save(
      harnessEvent(
        legacyCompletionId('series', there),
        day,
      ).copyWith(category: _work, completed: true),
    );
    await events.exclude('series', day);
    await share(
      (grant) =>
          grant.settings.withEvent(grant.eventKey('series'), rule: _detail),
    );
    expect(uploaded(), hasLength(2));
  });

  test(
    'an event with too many excluded dates is left out and reported',
    () async {
      Future<void> save(int days) => events.repository.save(
        harnessEvent(
          'series',
          start,
          recurrence: RecurrenceRule(
            frequency: RecurrenceFrequency.daily,
            excludedDates: [
              for (var i = 1; i <= days; i++)
                DateTime(start.year, start.month, start.day + i),
            ],
          ),
        ).copyWith(category: _work, updatedAt: DateTime.now()),
      );
      // Only the limit is tested here, not finding what was split off.
      ShareState state(CalendarEvent event) => ShareState(
        ShareResolver(
          ShareGrant(
            uid: 'kim',
            salt: 'a',
            settings: category(const ShareGrant(uid: 'kim', salt: 'a')),
          ),
          const {},
          [event],
        ),
        [event],
        const [],
        now: today,
        timeZone: null,
      );
      await save(2500);
      final event = (await events.repository.findById('series'))!;
      final sent = state(event).items.values.single.content;
      expect((sent['recurrence']! as Map)['excluded'], hasLength(2500));
      final over = state(
        event.copyWith(
          recurrence: event.recurrence.copyWith(
            excludedDates: [
              for (var i = 1; i <= 20001; i++)
                DateTime(start.year, start.month, start.day + i),
            ],
          ),
        ),
      );
      expect(over.items, isEmpty);
      expect(over.incomplete, isTrue);
    },
  );

  test('an older or unknown event here is left as the server has it', () async {
    await add('a');
    final grant = await share(category);
    final key = grant.eventKey('a');
    final newer = {
      ...uploaded()[key]!,
      'hash': '0' * 32,
      'time': DateTime.now()
          .add(const Duration(days: 1))
          .microsecondsSinceEpoch,
    };
    uploaded()[key] = newer;
    uploaded()['f' * 32] = {'id': 'f' * 32, 'time': 1, 'hash': '1' * 32};
    server.grants['kim']!['rev'] = 99;
    await sharing.sync();
    expect(uploaded()[key], newer);
    expect(uploaded(), contains('f' * 32));
  });

  test('nothing is uploaded before Drive was read', () async {
    await add('a');
    await share(category);
    server.items.clear();
    server.grants['kim']!['rev'] = 99;
    for (final status in [
      const GoogleDriveSyncStatus(),
      GoogleDriveSyncStatus(lastSyncedAt: today, syncing: true),
    ]) {
      drive.value = status;
      await sharing.sync();
      expect(server.items, isEmpty);
    }
    drive.value = GoogleDriveSyncStatus(lastSyncedAt: today);
    await sharing.sync();
    expect(titles(), {'a'});
  });

  test('a change saved over another device keeps both', () async {
    final seen = await sharing.grantFor('kim');
    await share((grant) => category(grant));
    final saved = await sharing.save(
      seen,
      (grant) => grant.settings.withEvent(grant.eventKey('a'), hide: true),
    );
    expect(saved.settings.categories, hasLength(1));
    expect(saved.settings.hidden, {saved.eventKey('a')});
    expect(saved.salt, isNot(seen.salt));
  });

  test('a failure is kept until a pass succeeds', () async {
    await add('a');
    server.offline = false;
    final grant = await sharing.grantFor('kim');
    await sharing.save(grant, category);
    await sharing.sync();
    await add('b');
    server.failure = (409, 'share_full');
    await sharing.sync();
    expect(sharing.failure.value, isA<FriendsException>());
    server.failure = null;
    await sharing.sync();
    expect(sharing.failure.value, isNull);
    expect(titles(), {'a', 'b'});
  });

  test('many events go up in parts', () async {
    for (var i = 0; i < 450; i++) {
      await events.repository.save(
        harnessEvent('e$i', start).copyWith(category: _work),
      );
    }
    await share(category);
    expect(uploaded(), hasLength(450));
    expect(uploads(), 2);
  });

  test('a repeating event carries its rule and time zone', () {
    final event = harnessEvent(
      'a',
      DateTime(2026, 3, 2, 9),
      recurrence: RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        interval: 2,
        until: DateTime(2026, 12, 31),
        byDay: const ['MO'],
        rawRule: 'X-SECRET',
        excludedDates: [DateTime(2026, 3, 16)],
      ),
    );
    final content = sharedContent(
      event,
      const ShareRule(),
      timeZone: 'Asia/Seoul',
    );
    expect(content['timeZone'], 'Asia/Seoul');
    expect(content['recurrence'], {
      'frequency': 'weekly',
      'interval': 2,
      'until': '2026-12-31',
      'excluded': ['2026-03-16'],
      'details': '{"byDay":["MO"]}',
    });
    final allDay = CalendarEvent(
      id: 'b',
      title: 'b',
      startAt: DateTime(2026, 3, 2),
      endAt: DateTime(2026, 3, 4),
      allDay: true,
      category: _work,
      colorValue: 1,
      createdAt: today,
      updatedAt: today,
    );
    expect(sharedContent(allDay, const ShareRule(), timeZone: 'Asia/Seoul'), {
      'startDate': '2026-03-02',
      'endDate': '2026-03-04',
    });
  });

  test('a split day stays hidden after the series is moved', () async {
    const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
    await add('series', recurrence: weekly);
    await add('single', category: EventCategory.basic, recurrence: weekly);
    final day = DateTime(start.year, start.month, start.day + 7, 10);
    for (final id in ['series', 'single']) {
      await events.commands.setCompleted(
        await events.occurrence(id, day),
        true,
      );
    }
    ShareSettings settings(ShareGrant grant) => category(grant)
        .withEvent(grant.eventKey('series'), hide: true)
        .withEvent(grant.eventKey('single'), rule: _detail);
    await share(settings);
    expect(uploaded(), hasLength(2));
    final next = DateTime(start.year, start.month, start.day + 14, 10);
    for (final id in ['series', 'single']) {
      await events.commands.moveRecurringSeries(
        occurrence: await events.occurrence(id, next),
        targetStart: DateTime(next.year, next.month, next.day + 1, 11),
      );
    }
    await sharing.sync();
    expect(titles(), {'single'});
    expect(uploaded(), hasLength(2));

    // On a device that only knows the moved series nothing hidden shows up.
    await events.settings.saveSplitParents(const {});
    await add('plain');
    await sharing.sync();
    expect(titles(), {'single', 'plain'});
    // Hiding an event that does not repeat says nothing about split days.
    await share(
      (grant) => ShareSettings(
        categories: {grant.categoryKey(_work.id)},
        rule: _detail,
        hidden: {grant.eventKey('plain')},
      ),
    );
    expect(titles(), {'series'});
    expect(uploaded(), hasLength(2));
  });

  test(
    'a newer change that the friend does not see keeps out older ones',
    () async {
      await add('a');
      final grant = await share((grant) => category(grant, const ShareRule()));
      final key = grant.eventKey('a');
      final before = uploaded()[key]!;
      final event = (await events.repository.findById('a'))!;
      await events.commands.save(event.copyWith(memo: 'private'));
      await sharing.sync();
      expect(uploaded()[key]!['hash'], before['hash']);
      expect(uploaded()[key]!['time'], greaterThan(before['time']! as int));
    },
  );

  test('changes a microsecond apart keep their order', () async {
    await add('a');
    await share(category);
    final event = (await events.repository.findById('a'))!;
    ShareState state(String title, int later) => ShareState(
      ShareResolver(ShareGrant.fromJson(server.grants['kim']), const {}, [
        event,
      ]),
      [
        event.copyWith(
          title: title,
          updatedAt: event.updatedAt.add(Duration(microseconds: later)),
        ),
      ],
      const [],
      now: today,
      timeZone: null,
    );
    final newer = state('new', 2).items.map(
      (key, item) => MapEntry(key, (time: item.time, hash: item.hash)),
    );
    expect(state('old', 1).putOver(newer), isEmpty);
    expect(state('newest', 3).putOver(newer), hasLength(1));
  });

  test('a deletion is told even when the event was never uploaded', () async {
    await add('a');
    await events.commands.delete('a');
    final grant = await share(category);
    expect(server.gone.keys, [grant.eventKey('a')]);
    final before = uploads();
    await add('b');
    await sharing.sync();
    // The new event only, not the deletion again.
    expect(uploads(), before + 1);
    expect(server.bodies.last, containsPair('remove', isEmpty));
  });

  test('a move out of what is shared is told even when the event was never '
      'uploaded', () async {
    await add('a');
    // Unchanged since it was made: no device has another version.
    await events.repository.save(harnessEvent('new', start));
    final event = (await events.repository.findById('a'))!;
    await events.commands.save(event.copyWith(category: EventCategory.basic));
    final moved = (await events.repository.findById('a'))!;
    final grant = await share(category);
    // Kept out is every version before the move, and the move itself is not.
    expect(server.gone, {
      grant.eventKey('a'): moved.updatedAt.microsecondsSinceEpoch - 1,
    });
    await add('b');
    await sharing.sync();
    expect(server.bodies.last, containsPair('remove', isEmpty));
  });

  test('the device time zone is found by its clock changes', () {
    tz_data.initializeTimeZones();
    for (final (name, same) in [
      ('America/New_York', 'America/New_York'),
      ('Asia/Seoul', 'Asia/Tokyo'),
      ('Australia/Lord_Howe', 'Australia/Lord_Howe'),
    ]) {
      final zone = tz.getLocation(name);
      Duration offset(tz.Location zone, DateTime at) =>
          zone.timeZone(at.millisecondsSinceEpoch).offset;
      final found = tz.getLocation(
        deviceTimeZoneName(offsetAt: (at) => offset(zone, at))!,
      );
      for (var day = 0; day < 1000; day += 5) {
        final at = DateTime.now().add(Duration(days: day));
        expect(offset(found, at), offset(tz.getLocation(same), at));
      }
    }
    // The same clock from now on, but not when the event began.
    final almaty = tz.getLocation('Asia/Almaty');
    Duration at(tz.Location zone, DateTime utc) =>
        zone.timeZone(utc.millisecondsSinceEpoch).offset;
    final began = DateTime.utc(2023, 5, 1, 3);
    final found = deviceTimeZoneName(
      starts: [began],
      offsetAt: (utc) => at(almaty, utc),
      now: DateTime.utc(2026, 12, 28),
    )!;
    expect(at(tz.getLocation(found), began), const Duration(hours: 6));
    // Havana and Detroit change clocks on the same day, an hour apart.
    final havana = tz.getLocation('America/Havana');
    final cuban = deviceTimeZoneName(
      starts: [DateTime.utc(2026, 12, 28, 6, 30)],
      offsetAt: (utc) => at(havana, utc),
      now: DateTime.utc(2026, 12, 28),
    )!;
    expect(
      at(tz.getLocation(cuban), DateTime.utc(2027, 3, 14, 5, 30)),
      at(havana, DateTime.utc(2027, 3, 14, 5, 30)),
    );
    expect(
      deviceTimeZoneName(offsetAt: (_) => const Duration(minutes: 7)),
      isNull,
    );
  });
}
