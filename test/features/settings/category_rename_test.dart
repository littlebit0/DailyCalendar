import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

class _Drive extends Fake implements GoogleDriveSyncService {
  @override
  final statusNotifier = ValueNotifier(const GoogleDriveSyncStatus());
  @override
  Future<void> syncPendingChangesNow({
    bool promptIfNecessary = false,
    bool restoreAfterBackup = false,
  }) async {}
  @override
  Future<void> queueSettingsBackup() async {}
}

class _Sync extends Fake implements SyncService {
  @override
  Future<void> queueEventUpsert(CalendarEvent event) async {}
}

class _Notifications implements NotificationService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Settings extends SettingsRepository {
  _Settings({required super.preferences});
  var failing = false;
  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) async {
    if (failing) throw StateError('no space');
    await super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }

  @override
  Future<void> updateLatest(
    AppSettings Function(AppSettings latest) update,
  ) async {
    if (failing) throw StateError('no space');
    await super.updateLatest(update);
  }

  @override
  Future<void> setCategoryHidden(String id, bool hidden) async {
    if (failing) throw StateError('no space');
    await super.setCategoryHidden(id, hidden);
  }
}

class _Events extends DriftEventRepository {
  _Events(super.database);
  var failing = false;

  /// Runs before the events move, like a sync that finishes meanwhile.
  Future<void> Function()? beforeMove;
  @override
  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    if (failing) throw StateError('no space');
    await beforeMove?.call();
    return super.updateCategoryReferences(
      previous: previous,
      updated: updated,
      updatedAt: updatedAt,
      beforeWrite: beforeWrite,
      matchLegacyLabel: matchLegacyLabel,
    );
  }
}

/// #1516
void main() {
  final homework = EventCategory.custom(label: '과제', colorValue: 0xff335577);
  final study = EventCategory.custom(label: '공부', colorValue: 0xff10b981);

  late _Settings settings;
  late AppDatabase database;
  late _Events events;

  CalendarEvent event(String id, EventCategory category) => CalendarEvent(
    id: id,
    title: id,
    startAt: DateTime.utc(2026, 12, 24, 1),
    endAt: DateTime.utc(2026, 12, 24, 2),
    allDay: false,
    category: category,
    colorValue: category.colorValue,
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 1),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '4.3.1',
      buildNumber: '431',
      buildSignature: '',
    );
    settings = _Settings(preferences: await SharedPreferences.getInstance());
    database = AppDatabase.forTesting(NativeDatabase.memory());
    events = _Events(database);
    await settings.ensureCategory(homework);
    await settings.ensureCategory(study);
    await settings.updateLatest(
      (latest) => latest.copyWith(
        hiddenCategoryIds: [homework.id],
        academicProfile: AcademicProfile(
          universityId: 'smu',
          universityName: '상명대학교',
          schoolKind: 'fourYear',
          lmsCategoryId: homework.id,
        ),
      ),
    );
    await settings.eventTemplates.save(
      EventTemplate(
        id: 'report',
        name: '보고서',
        title: '보고서',
        startMinutes: 19 * 60,
        endMinutes: 20 * 60,
        categoryId: homework.id,
        reminderMinutesBeforeList: const [10],
      ),
    );
    await events.save(event('homework', homework));
    await events.save(event('study', study));
  });
  tearDown(() => database.close());

  // The database answers outside the fake clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  // The database stream behind the page ends on a timer.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final drive = _Drive();
    addTearDown(drive.statusNotifier.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          eventRepositoryProvider.overrideWithValue(events),
          notificationServiceProvider.overrideWithValue(_Notifications()),
          googleDriveAuthServiceProvider.overrideWithValue(_Auth()),
          googleDriveSyncServiceProvider.overrideWithValue(drive),
          eventCommandServiceProvider.overrideWithValue(
            EventCommandService(
              repository: events,
              settingsRepository: settings,
              notificationService: _Notifications(),
              syncService: _Sync(),
            ),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('ko'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: SettingsPage.categories(),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> rename(
    WidgetTester tester,
    String id,
    String name, {
    Future<void> Function()? whileOpen,
  }) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(ValueKey('category-$id')),
        matching: find.byTooltip('분류 수정'),
      ),
    );
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, name);
    if (whileOpen != null) await tester.runAsync(whileOpen);
    await tester.tap(find.text('저장'));
    await settle(tester);
  }

  Map<String, String> categories() => {
    for (final category in settings.load().categories)
      if (category.id.startsWith('custom_')) category.id: category.label,
  };

  Future<String> storedCategory(WidgetTester tester, String id) async =>
      (await tester.runAsync(() => events.findById(id)))!.category.id;

  String templateCategory() =>
      settings.eventTemplates.templates.single.categoryId;

  testWidgets('a renamed category keeps its LMS events, templates and '
      'visibility, and its first name can be used again', (tester) async {
    await open(tester);
    await rename(tester, homework.id, '학교 과제');

    expect(categories(), {homework.id: '학교 과제', study.id: '공부'});
    expect(settings.load().academicProfile!.lmsCategoryId, homework.id);
    expect(templateCategory(), homework.id);
    expect(settings.load().hiddenCategoryIds, [homework.id]);
    expect(await storedCategory(tester, 'homework'), homework.id);

    await tester.tap(find.text('분류 추가'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, '과제');
    await tester.tap(find.widgetWithText(FilledButton, '추가'));
    await settle(tester);
    final second = '${homework.id}_2';
    expect(categories(), {homework.id: '학교 과제', study.id: '공부', second: '과제'});
    await tester.runAsync(
      () =>
          events.save(event('new', homework.copyWith(id: second, label: '과제'))),
    );

    // Changing the new one leaves the events of the renamed one alone.
    await rename(tester, second, '다른 과제');
    expect(await storedCategory(tester, 'homework'), homework.id);
    expect(await storedCategory(tester, 'new'), second);
    await close(tester);
  });

  testWidgets('a rename whose events cannot be updated changes nothing', (
    tester,
  ) async {
    events.failing = true;
    await open(tester);
    await rename(tester, homework.id, '학교 과제');
    expect(find.text('선택을 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
    expect(categories(), {homework.id: '과제', study.id: '공부'});
    expect(settings.load().academicProfile!.lmsCategoryId, homework.id);
    expect(templateCategory(), homework.id);
    await close(tester);
  });

  for (final fails in [false, true]) {
    testWidgets('taking the name of another category '
        '${fails ? 'that fails changes nothing' : 'joins it'}', (tester) async {
      events.failing = fails;
      await open(tester);
      await rename(tester, homework.id, '공부');
      final expected = fails ? homework.id : study.id;
      expect(categories(), {if (fails) homework.id: '과제', study.id: '공부'});
      expect(settings.load().academicProfile!.lmsCategoryId, expected);
      expect(templateCategory(), expected);
      // Its events were hidden, so they do not appear by joining (#1516).
      expect(settings.load().hiddenCategoryIds, [expected]);
      expect(await storedCategory(tester, 'homework'), expected);
      expect(await storedCategory(tester, 'study'), study.id);
      await close(tester);
    });
  }

  testWidgets('a category outside the list can be hidden and moved (#1579)', (
    tester,
  ) async {
    final gone = EventCategory.custom(label: '업무', colorValue: 0xff884422);
    await tester.runAsync(() => events.save(event('report', gone)));
    await open(tester);
    final tile = find.byKey(ValueKey('category-${gone.id}'));
    expect(
      find.descendant(of: tile, matching: find.text('업무')),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: tile, matching: find.byType(Checkbox)),
    );
    await settle(tester);
    expect(settings.load().hiddenCategoryIds, contains(gone.id));

    await tester.tap(
      find.descendant(of: tile, matching: find.byTooltip('분류 삭제')),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
    await settle(tester);
    expect(await storedCategory(tester, 'report'), EventCategory.basic.id);
    expect(settings.load().hiddenCategoryIds, isNot(contains(gone.id)));
    expect(tile, findsNothing);
    await close(tester);
  });

  Future<void> removeStudy() => settings.updateLatest(
    (latest) => latest.copyWith(
      categories: [
        for (final item in latest.categories)
          if (item.id != study.id) item,
      ],
    ),
  );

  testWidgets('a name whose category a sync removed while the dialog was open '
      'only renames', (tester) async {
    await open(tester);
    await rename(tester, homework.id, '공부', whileOpen: removeStudy);
    expect(categories(), {homework.id: '공부'});
    expect(settings.load().academicProfile!.lmsCategoryId, homework.id);
    expect(templateCategory(), homework.id);
    expect(await storedCategory(tester, 'homework'), homework.id);
    await close(tester);
  });

  testWidgets('a category a sync removes while events join it stays listed', (
    tester,
  ) async {
    await open(tester);
    events.beforeMove = removeStudy;
    await rename(tester, homework.id, '공부');
    expect(await storedCategory(tester, 'homework'), study.id);
    expect(categories(), {study.id: '공부'});
    await close(tester);
  });

  group('a category change that cannot be saved is reported (#1415)', () {
    const failure = '선택을 저장하지 못했어요. 다시 시도해 주세요.';
    final all = {homework.id: '과제', study.id: '공부'};

    Finder inTile(String id, Finder matching) => find.descendant(
      of: find.byKey(ValueKey('category-$id')),
      matching: matching,
    );

    Future<void> expectReported(WidgetTester tester) async {
      expect(find.text(failure), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(categories(), all);
      expect(settings.load().hiddenCategoryIds, [homework.id]);
      await close(tester);
    }

    testWidgets('adding', (tester) async {
      await open(tester);
      settings.failing = true;
      await tester.tap(find.text('분류 추가'));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, '동아리');
      await tester.tap(find.widgetWithText(FilledButton, '추가'));
      await settle(tester);
      expect(find.text('동아리'), findsNothing);
      await expectReported(tester);
    });

    testWidgets('renaming', (tester) async {
      await open(tester);
      settings.failing = true;
      await rename(tester, study.id, '스터디');
      expect(await storedCategory(tester, 'study'), study.id);
      await expectReported(tester);
    });

    testWidgets('hiding', (tester) async {
      await open(tester);
      settings.failing = true;
      final toggle = inTile(study.id, find.byType(Checkbox));
      await tester.tap(toggle);
      await settle(tester);
      expect(tester.widget<Checkbox>(toggle).value, isTrue);
      await expectReported(tester);
    });

    testWidgets('deleting after its events were moved, which can be retried', (
      tester,
    ) async {
      await open(tester);
      settings.failing = true;
      Future<void> delete() async {
        await tester.tap(inTile(study.id, find.byTooltip('분류 삭제')));
        await settle(tester);
      }

      await delete();
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await settle(tester);
      expect(find.text(failure), findsOneWidget);
      expect(categories(), all);
      expect(await storedCategory(tester, 'study'), isNot(study.id));

      settings.failing = false;
      await delete();
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await settle(tester);
      expect(categories(), {homework.id: '과제'});
      await close(tester);
    });
  });

  test('a name that a renamed category has now is found again', () {
    final renamed = homework.copyWith(label: '학교 과제');
    expect(
      EventCategory.custom(
        label: '학교 과제',
        colorValue: 1,
        existing: [EventCategory.basic, renamed],
      ).id,
      homework.id,
    );
  });
}
