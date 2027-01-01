import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:daily/features/friends/application/friends_service.dart';
import 'package:daily/features/friends/application/sharing_service.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:daily/features/friends/domain/sharing.dart';
import 'package:daily/features/friends/presentation/new_event_sharing.dart';
import 'package:daily/features/friends/presentation/sharing_pages.dart';
import 'package:daily/features/imogi/presentation/imogi_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/fake_friend_server.dart';

void main() {
  late EventCommandHarness events;
  late FakeFriendServer server;
  late FriendsService friends;
  late SharingService sharing;
  final now = DateTime.now();
  final event = harnessEvent(
    'meeting',
    DateTime(now.year, now.month, now.day + 1, 10),
    title: '회의',
  ).copyWith(category: EventCategory.basic, memo: '비밀 메모', location: '3층');

  Future<void> prepare(WidgetTester tester, {bool signIn = true}) async {
    await tester.runAsync(() async {
      FlutterSecureStorage.setMockInitialValues({});
      events = await EventCommandHarness.create();
      await events.settings.saveGoogleAccount(
        const GoogleAccount(email: 'a@example.com'),
      );
      await events.repository.save(event);
      server = FakeFriendServer()
        ..nickname = '하늘'
        ..friends.add('kim');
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
      if (signIn) await friends.signIn(FriendSignIn.google);
    });
    sharing = SharingService(
      friends: friends,
      events: events.repository,
      settings: events.settings,
      driveStatus: ValueNotifier(GoogleDriveSyncStatus(lastSyncedAt: now)),
    );
    addTearDown(sharing.dispose);
  }

  /// The database answers outside the fake clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1200, 3600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(events.settings),
          friendsServiceProvider.overrideWithValue(friends),
          sharingServiceProvider.overrideWithValue(sharing),
          visibleEventRepositoryProvider.overrideWithValue(events.repository),
          eventCommandServiceProvider.overrideWithValue(events.commands),
          alarmServiceProvider.overrideWithValue(
            const UnsupportedAlarmService(),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('ko'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: page,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> tapSwitch(WidgetTester tester, String key) async {
    final finder = find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle(tester);
  }

  ShareSettings settings() =>
      ShareSettings.fromJson(server.grants['kim']!['settings']);
  Map<Object?, Object?> content() =>
      server.items['kim']!.values.single['content']! as Map;

  testWidgets('a category is shared after showing what it holds', (
    tester,
  ) async {
    await prepare(tester);
    await open(
      tester,
      const FriendSharingPage(
        friend: Person(uid: 'kim', nickname: '김'),
      ),
    );
    final row = 'sharing-category-${EventCategory.basic.id}';
    await tapSwitch(tester, row);
    expect(find.text('지금 보일 일정 1개'), findsOneWidget);
    expect(find.text('회의'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await settle(tester);
    expect(server.grants, isEmpty);

    await tapSwitch(tester, row);
    await tap(tester, 'sharing-category-confirm');
    expect(settings().categories, hasLength(1));
    expect(content().keys, {'startAt', 'endAt'});

    await tap(tester, 'sharing-level-detail');
    expect(content()['title'], '회의');
    expect(content()['location'], '3층');
    expect(content(), isNot(contains('memo')));
    await tapSwitch(tester, 'sharing-field-memo');
    expect(content()['memo'], '비밀 메모');

    await tapSwitch(tester, row);
    expect(settings().categories, isEmpty);
  });

  /// Another device changes the settings while a page shows the ones before.
  Future<void> elsewhere(
    WidgetTester tester,
    ShareSettings Function(ShareGrant grant) change,
  ) => tester.runAsync(() async {
    final grant = await sharing.grantFor('kim');
    await friends.saveGrant(grant, change(grant));
  });

  testWidgets('a field changed on another device is kept', (tester) async {
    await prepare(tester);
    await tester.runAsync(
      () async => sharing.save(
        await sharing.grantFor('kim'),
        (grant) => grant.settings.copyWith(
          categories: {grant.categoryKey(EventCategory.basic.id)},
          rule: const ShareRule(detail: true, memo: true),
        ),
      ),
    );
    await open(
      tester,
      const FriendSharingPage(
        friend: Person(uid: 'kim', nickname: '김'),
      ),
    );
    await elsewhere(
      tester,
      (grant) => grant.settings.copyWith(
        rule: grant.settings.rule.copyWith(memo: false),
      ),
    );
    await tapSwitch(tester, 'sharing-field-location');
    expect(settings().rule.location, isFalse);
    expect(settings().rule.memo, isFalse);
  });

  testWidgets(
    'an event hidden on another device is not shared by an old page',
    (tester) async {
      await prepare(tester);
      await open(tester, EventSharingPage(event: event));
      await elsewhere(
        tester,
        (grant) =>
            grant.settings.withEvent(grant.eventKey('meeting'), hide: true),
      );
      await tap(tester, 'sharing-friend-kim');
      await tap(tester, 'sharing-choice-own');
      await tap(tester, 'sharing-choice-save');
      expect(find.textContaining('다른 기기에서 공유 설정을 바꿨어요'), findsOneWidget);
      expect(settings().included, isEmpty);
      expect(settings().hidden, hasLength(1));
    },
  );

  testWidgets('everything is shared at once and stopped', (tester) async {
    await prepare(tester);
    await open(
      tester,
      const FriendSharingPage(
        friend: Person(uid: 'kim', nickname: '김'),
      ),
    );
    final category = find.byKey(
      ValueKey('sharing-category-${EventCategory.basic.id}'),
    );
    await tapSwitch(tester, 'sharing-all');
    expect(find.text('모든 일정을 공유할까요?'), findsOneWidget);
    expect(find.text('회의'), findsOneWidget);
    await tap(tester, 'sharing-category-confirm');
    expect(server.items['kim'], hasLength(1));
    expect(category, findsNothing);

    await tapSwitch(tester, 'sharing-all');
    expect(settings().sharesNothing, isTrue);
    expect(category, findsOneWidget);
  });

  /// The editor for a new event with its sharing, as the calendar opens it.
  Future<NewEventSharing> openEditor(WidgetTester tester) async {
    final adding = (await tester.runAsync(
      () async => NewEventSharing.of(friends, sharing)!,
    ))!;
    addTearDown(adding.dispose);
    await open(
      tester,
      EventEditorDialog(
        initialDate: now,
        sharingField: (category) =>
            NewEventSharingField(sharing: adding, category: category),
      ),
    );
    return adding;
  }

  bool shared(WidgetTester tester) => tester
      .widget<SwitchListTile>(find.byKey(const ValueKey('event-sharing')))
      .value;

  testWidgets('a new event is kept from a friend who sees its category', (
    tester,
  ) async {
    await prepare(tester);
    await tester.runAsync(
      () async => sharing.save(
        await sharing.grantFor('kim'),
        (grant) =>
            grant.settings.copyWith(categories: {grant.allCategoriesKey}),
      ),
    );
    final adding = await openEditor(tester);
    expect(shared(tester), isTrue);
    await tap(tester, 'event-sharing');
    expect(shared(tester), isFalse);

    // Without the friend server nothing is stored, and it says why.
    server.offline = true;
    await tester.runAsync(
      () => expectLater(
        adding.save('new', EventCategory.basic),
        throwsA(isA<FriendsException>()),
      ),
    );
    await settle(tester);
    expect(find.textContaining('친구 서버에 연결하지 못했어요'), findsOneWidget);
    server.offline = false;

    await tester.runAsync(() async {
      await adding.save('new', EventCategory.basic);
      await events.repository.save(
        harnessEvent(
          'new',
          event.startAt,
          title: '새 일정',
        ).copyWith(category: EventCategory.basic),
      );
      await sharing.sync();
    });
    expect(settings().hidden, hasLength(1));
    expect(server.items['kim'], hasLength(1));

    // Saving again after a change of mind leaves nothing of the first try.
    await tap(tester, 'event-sharing');
    await tester.runAsync(() async {
      await adding.save('new', EventCategory.basic);
      await sharing.sync();
    });
    expect(settings().hidden, isEmpty);
    expect(server.items['kim'], hasLength(2));
  });

  testWidgets('a new event is shared with some friends only', (tester) async {
    await prepare(tester);
    server.friends.add('lee');
    final adding = await openEditor(tester);
    expect(shared(tester), isFalse);
    expect(find.byKey(const ValueKey('event-sharing-lee')), findsNothing);
    await tap(tester, 'event-sharing');
    await tap(tester, 'event-sharing-lee');
    await tester.runAsync(() => adding.save('new', EventCategory.basic));
    expect(settings().included, hasLength(1));
    // Someone who is no friend any more does not keep the event from being saved.
    server.friends.remove('kim');
    await tester.runAsync(() => adding.save('next', EventCategory.basic));
    expect(server.grants.containsKey('lee'), isFalse);
  });

  testWidgets('a friend who was turned off stays off when another device '
      'shares everything', (tester) async {
    await prepare(tester);
    server.friends.add('lee');
    final adding = await openEditor(tester);
    await tap(tester, 'event-sharing');
    await tap(tester, 'event-sharing-kim');
    await tester.runAsync(() async {
      await sharing.save(
        await sharing.grantFor('kim'),
        (grant) =>
            grant.settings.copyWith(categories: {grant.allCategoriesKey}),
      );
      await adding.save('new', EventCategory.basic);
    });
    expect(settings().hidden, hasLength(1));
    expect(settings().included, isEmpty);
    expect(
      ShareSettings.fromJson(server.grants['lee']!['settings']).included,
      hasLength(1),
    );
  });

  testWidgets('a friend who was turned on sees no more than the editor said', (
    tester,
  ) async {
    await prepare(tester);
    final adding = await openEditor(tester);
    await tap(tester, 'event-sharing');
    await elsewhere(
      tester,
      (grant) => grant.settings.copyWith(
        categories: {grant.allCategoriesKey},
        rule: const ShareRule(detail: true, memo: true),
      ),
    );
    await tester.runAsync(() => adding.save('new', EventCategory.basic));
    expect(settings().included.values.single.detail, isFalse);
    expect(settings().included.values.single.memo, isFalse);
  });

  testWidgets('an imogi whose sharing failed takes another event id', (
    tester,
  ) async {
    await prepare(tester);
    final store = events.settings.imogiStore;
    final reserved = (await tester.runAsync(() async {
      final item = await store.add('택배');
      return store.reserveConversion(item.id);
    }))!;
    await open(tester, const Scaffold(body: ImogiPage()));
    await tester.tap(find.text('택배'));
    await settle(tester);
    await tap(tester, 'imogi-convert');
    await tap(tester, 'event-sharing');
    server.offline = true;
    await tester.tap(find.text('저장'));
    await settle(tester);
    final item = store.items.single;
    expect(item.completed, isFalse);
    expect(item.conversionEventId, isNot(reserved));
    expect(
      await tester.runAsync(() => events.repository.findById(reserved)),
      isNull,
    );

    server.offline = false;
    await tester.tap(find.text('택배'));
    await settle(tester);
    await tap(tester, 'imogi-convert');
    await tester.tap(find.text('저장'));
    await settle(tester);
    expect(store.items.single.completed, isTrue);
    expect(
      await tester.runAsync(
        () => events.repository.findById(item.conversionEventId!),
      ),
      isNotNull,
    );
  });

  testWidgets('an imogi whose event was not stored shares nothing later', (
    tester,
  ) async {
    await prepare(tester);
    final store = events.settings.imogiStore;
    await tester.runAsync(() => store.add('택배'));
    await open(tester, const Scaffold(body: ImogiPage()));
    Future<void> convert({bool share = false}) async {
      await tester.tap(find.text('택배'));
      await settle(tester);
      await tap(tester, 'imogi-convert');
      expect(shared(tester), isFalse);
      if (share) await tap(tester, 'event-sharing');
      await tester.tap(find.text('저장'));
      await settle(tester);
    }

    await tester.runAsync(
      () => events.database.customStatement(
        "CREATE TRIGGER full BEFORE INSERT ON event_records "
        "BEGIN SELECT RAISE(ABORT, 'full'); END",
      ),
    );
    await convert(share: true);
    expect(settings().included, hasLength(1));
    expect(store.items.single.completed, isFalse);
    // As when the app stopped before it could take another id.
    final grant = (await tester.runAsync(() => sharing.grantFor('kim')))!;
    final id = store.items.single.conversionEventId!;
    await elsewhere(
      tester,
      (grant) =>
          grant.settings.withEvent(grant.eventKey(id), rule: const ShareRule()),
    );

    await tester.runAsync(
      () => events.database.customStatement('DROP TRIGGER full'),
    );
    await convert();
    expect(store.items.single.completed, isTrue);
    expect(settings().included.containsKey(grant.eventKey(id)), isFalse);
    await tester.runAsync(sharing.sync);
    expect(server.items['kim'] ?? const {}, isEmpty);
  });

  testWidgets('stopping one event asks again when everything was shared '
      'meanwhile', (tester) async {
    await prepare(tester);
    await tester.runAsync(
      () async => sharing.save(
        await sharing.grantFor('kim'),
        (grant) => grant.settings.withEvent(
          grant.eventKey(event.id),
          rule: const ShareRule(),
        ),
      ),
    );
    await open(tester, EventSharingPage(event: event));
    await tap(tester, 'sharing-friend-kim');
    await elsewhere(
      tester,
      (grant) => grant.settings.copyWith(categories: {grant.allCategoriesKey}),
    );
    await tap(tester, 'sharing-choice-none');
    await tap(tester, 'sharing-choice-save');
    expect(settings().included, hasLength(1));
    expect(find.textContaining('다른 기기'), findsOneWidget);

    await tap(tester, 'sharing-friend-kim');
    await tap(tester, 'sharing-choice-none');
    await tap(tester, 'sharing-choice-save');
    expect(settings().included, isEmpty);
    expect(settings().hidden, hasLength(1));
  });

  testWidgets('one event is shared, previewed and stopped', (tester) async {
    await prepare(tester);
    await open(tester, EventSharingPage(event: event));
    expect(find.text('공유 안 함'), findsOneWidget);
    await tap(tester, 'sharing-friend-kim');
    expect(find.byKey(const ValueKey('sharing-preview')), findsNothing);
    await tap(tester, 'sharing-choice-own');
    expect(find.text('바쁨'), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('sharing-choice-own'))),
      isSemantics(isSelected: true, isButton: true),
    );
    await tap(tester, 'sharing-level-detail');
    expect(find.text('회의'), findsOneWidget);
    expect(find.textContaining('비밀 메모'), findsNothing);
    await tap(tester, 'sharing-choice-save');
    expect(find.text('공유 중 · 제목과 시간, 장소'), findsOneWidget);
    expect(content()['title'], '회의');

    await tap(tester, 'sharing-friend-kim');
    await tap(tester, 'sharing-choice-none');
    await tap(tester, 'sharing-choice-save');
    expect(settings().included, isEmpty);
    // It was in no shared category, so nothing has to be hidden.
    expect(settings().hidden, isEmpty);
    expect(find.text('공유 안 함'), findsOneWidget);
  });

  testWidgets('one event of a shared category is hidden and shown again', (
    tester,
  ) async {
    await prepare(tester);
    await tester.runAsync(() async {
      await sharing.save(
        await sharing.grantFor('kim'),
        (grant) => grant.settings.copyWith(
          categories: {grant.categoryKey(EventCategory.basic.id)},
        ),
      );
      await sharing.sync();
    });
    await open(tester, EventSharingPage(event: event));
    expect(find.text('공유 중 · 시간만'), findsOneWidget);
    await tap(tester, 'sharing-friend-kim');
    await tap(tester, 'sharing-choice-none');
    await tap(tester, 'sharing-choice-save');
    expect(settings().hidden, hasLength(1));
    expect(server.items['kim'], isEmpty);

    // Saving 'not shared' again without the category does not unhide it.
    await elsewhere(tester, (grant) => grant.settings.copyWith(categories: {}));
    await open(
      tester,
      EventSharingPage(key: const ValueKey('again'), event: event),
    );
    await tap(tester, 'sharing-friend-kim');
    await tap(tester, 'sharing-choice-save');
    expect(settings().hidden, hasLength(1));
    await elsewhere(
      tester,
      (grant) => grant.settings.copyWith(
        categories: {grant.categoryKey(EventCategory.basic.id)},
      ),
    );

    await open(
      tester,
      const FriendSharingPage(
        key: ValueKey('friend'),
        friend: Person(uid: 'kim', nickname: '김'),
      ),
    );
    await tap(tester, 'sharing-clear-meeting');
    expect(settings().hidden, isEmpty);
    expect(server.items['kim'], hasLength(1));
  });

  testWidgets('without a sign-in it leads to the friends screen', (
    tester,
  ) async {
    await prepare(tester, signIn: false);
    await open(tester, EventSharingPage(event: event));
    expect(find.textContaining('친구 화면에서 로그인'), findsOneWidget);
    expect(find.byKey(const ValueKey('sharing-open-friends')), findsOneWidget);
  });
}
