import 'dart:async';

import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';

/// The category settings.
void main() {
  setUpDailyApp();

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets('category handle reorders both directions on $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final categories = [
        EventCategory.basic,
        EventCategory.holiday,
        EventCategory.custom(label: 'Study', colorValue: 0xff10b981),
        EventCategory.custom(label: 'Exercise', colorValue: 0xffef4444),
      ];
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          categories: categories,
          hiddenCategoryIds: [categories[2].id],
          calendarEventSortPriority: CalendarEventSortPriority.category,
        ),
      );
      final authService = FakeGoogleDriveAuthService(account: null);
      final notificationService = FakeNotification();
      final eventRepository = FakeEventRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(notificationService),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(
              FakeGoogleDriveSyncService(
                authService: authService,
                eventRepository: eventRepository,
                notificationService: notificationService,
                settingsRepository: settingsRepository,
              ),
            ),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      final categoryRow = find.byKey(
        const ValueKey('category-settings-navigation'),
      );
      await tester.ensureVisible(categoryRow);
      await tester.pump();
      await tester.tap(categoryRow);
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsPage).last),
      );
      final pointerKind =
          platform == TargetPlatform.iOS || platform == TargetPlatform.android
          ? PointerDeviceKind.touch
          : PointerDeviceKind.mouse;

      Future<void> dragCategory(int from, int to) async {
        final handles = find.byIcon(Icons.drag_indicator);
        final start = tester.getCenter(handles.at(from)) - const Offset(18, 0);
        final target = tester.getCenter(handles.at(to));
        final gesture = await tester.startGesture(start, kind: pointerKind);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        final end = target + Offset(0, from < to ? 2 : -2);
        for (var step = 1; step <= 10; step++) {
          await gesture.moveTo(Offset.lerp(start, end, step / 10)!);
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      void expectOrder(List<EventCategory> expected) {
        final ids = expected.map((category) => category.id).toList();
        expect(
          container.read(appSettingsProvider).categories.map((item) => item.id),
          ids,
        );
        expect(
          settingsRepository.load().categories.map((item) => item.id),
          ids,
        );
        expect(settingsRepository.load().hiddenCategoryIds, [categories[2].id]);
        expect(
          settingsRepository.load().calendarEventSortPriority,
          CalendarEventSortPriority.category,
        );
        expect(
          settingsRepository.load().categories.map((item) => item.toJson()),
          expected.map((item) => item.toJson()),
        );
        final positions = expected.map(
          (category) => tester
              .getTopLeft(find.byKey(ValueKey('category-${category.id}')))
              .dy,
        );
        expect(positions, orderedEquals(positions.toList()..sort()));
      }

      await dragCategory(3, 0);
      expectOrder([categories[3], ...categories.take(3)]);
      await dragCategory(0, 1);
      expectOrder([categories[0], categories[3], categories[1], categories[2]]);
      await dragCategory(1, 3);
      expectOrder(categories);
      await tester.tap(find.byIcon(Icons.drag_indicator).first);
      await tester.pumpAndSettle();
      expectOrder(categories);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(categoryRow);
      await tester.pump();
      await tester.tap(categoryRow);
      await tester.pumpAndSettle();
      expectOrder(categories);

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('queued category order save survives closing settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final firstSaveGate = Completer<void>();
    final settingsRepository = _GatedSettingsRepository(
      preferences,
      firstSaveGate,
    );
    final authService = FakeGoogleDriveAuthService(account: null);
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository();
    final driveSyncService = FakeGoogleDriveSyncService(
      authService: authService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );
    final overrides = [
      universityRegionsFromAsset(),
      settingsRepositoryProvider.overrideWithValue(settingsRepository),
      notificationServiceProvider.overrideWithValue(notificationService),
      syncServiceProvider.overrideWithValue(FakeSync()),
      eventRepositoryProvider.overrideWithValue(eventRepository),
      googleDriveAuthServiceProvider.overrideWithValue(authService),
      googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    void reorder() => tester
        .widget<ReorderableListView>(
          find.byKey(const ValueKey('category-reorder-list')),
        )
        .onReorderItem!(0, 1);
    reorder();
    await tester.pump();
    reorder();
    await tester.pump();
    // Close the settings screen while the first save is still pending.
    await tester.pumpWidget(const SizedBox.shrink());
    firstSaveGate.complete();
    await tester.pumpAndSettle();
    // Two swaps return to the original order; the second one must be on disk.
    expect(
      settingsRepository.load().categories.map((category) => category.id),
      [EventCategory.basic.id, EventCategory.holiday.id],
    );
  });

  testWidgets('category RGB picker renders above the category editor', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final authService = FakeGoogleDriveAuthService(account: null);
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository();
    final driveSyncService = FakeGoogleDriveSyncService(
      authService: authService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('category-reorder-list')), findsOneWidget);
    expect(find.byIcon(Icons.drag_indicator), findsNWidgets(2));
    expect(
      find.byKey(const ValueKey('event-sort-priority-slider')),
      findsOneWidget,
    );
    expect(find.byTooltip('길게 눌러 순서 변경'), findsNWidgets(2));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsPage).last),
    );
    final reorderable = tester.widget<ReorderableListView>(
      find.byKey(const ValueKey('category-reorder-list')),
    );
    // onReorderItem reports the destination after removing the source item.
    reorderable.onReorderItem!(0, 1);
    expect(
      container
          .read(appSettingsProvider)
          .categories
          .map((category) => category.id),
      [EventCategory.holiday.id, EventCategory.basic.id],
    );
    await tester.pumpAndSettle();
    expect(
      settingsRepository.load().categories.map((category) => category.id),
      [EventCategory.holiday.id, EventCategory.basic.id],
    );

    await tester.tap(find.text('분류 우선'));
    await tester.pumpAndSettle();
    expect(
      settingsRepository.load().calendarEventSortPriority,
      CalendarEventSortPriority.category,
    );

    await tester.tap(find.byTooltip('분류 수정').first);
    await tester.pumpAndSettle();

    expect(find.text('분류 수정'), findsOneWidget);
    expect(
      tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .every(
            (chip) => chip.shape is CircleBorder && chip.showCheckmark == false,
          ),
      isTrue,
    );
    for (final chip in find.byType(ChoiceChip).evaluate()) {
      final size = tester.getSize(
        find.byElementPredicate((element) => element == chip),
      );
      expect(size.width, size.height);
    }
    await tester.tap(find.byTooltip('사용자 지정 색상'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    expect(find.text('사용자 지정 색상'), findsOneWidget);
    expect(find.byKey(const Key('category-color-palette')), findsOneWidget);
    expect(find.text('R'), findsOneWidget);
    expect(find.text('G'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('failed event update puts the edited category settings back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final authService = FakeGoogleDriveAuthService(account: null);
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository()..failCategoryUpdate = true;
    final driveSyncService = FakeGoogleDriveSyncService(
      authService: authService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );
    final before = settingsRepository.load().categories;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('분류 수정').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '바뀐 이름');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    expect(find.text('선택을 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
    expect(
      settingsRepository.load().categories.map((c) => (c.id, c.label)),
      before.map((c) => (c.id, c.label)),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('adding a name whose id hash collides keeps both categories', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final authService = FakeGoogleDriveAuthService(account: null);
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository();
    final driveSyncService = FakeGoogleDriveSyncService(
      authService: authService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    // 'a~' and 'b_' share the legacy hash id custom_19470.
    for (final name in ['a~', 'b_']) {
      await tester.tap(find.text('분류 추가'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, name);
      await tester.tap(find.widgetWithText(FilledButton, '추가'));
      await tester.pumpAndSettle();
    }

    final custom = settingsRepository
        .load()
        .categories
        .where((c) => c.id.startsWith('custom_'))
        .map((c) => (c.id, c.label));
    expect(custom, [('custom_19470', 'a~'), ('custom_19470_2', 'b_')]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('category dialogs keep a category merged while they are open '
      '(#857)', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final authService = FakeGoogleDriveAuthService(account: null);
    final notificationService = FakeNotification();
    final eventRepository = FakeEventRepository();
    final driveSyncService = FakeGoogleDriveSyncService(
      authService: authService,
      eventRepository: eventRepository,
      notificationService: notificationService,
      settingsRepository: settingsRepository,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(eventRepository),
          googleDriveAuthServiceProvider.overrideWithValue(authService),
          googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-settings-navigation')),
    );
    await tester.pumpAndSettle();
    // Stands in for a Drive merge: stored, but this screen is not rebuilt.
    Future<void> mergeFromAnotherDevice(String id) =>
        settingsRepository.ensureCategory(
          EventCategory(id: id, label: id, colorValue: 0xff7c3aed),
        );
    List<String> storedIds() =>
        settingsRepository.load().categories.map((c) => c.id).toList();

    await tester.tap(find.text('분류 추가'));
    await tester.pumpAndSettle();
    await mergeFromAnotherDevice('during-add');
    await tester.enterText(find.byType(TextField).last, '새 분류');
    await tester.tap(find.widgetWithText(FilledButton, '추가'));
    await tester.pumpAndSettle();
    expect(storedIds(), contains('during-add'));
    expect(
      settingsRepository.load().categories.map((c) => c.label),
      contains('새 분류'),
    );

    await tester.tap(find.byTooltip('분류 수정').first);
    await tester.pumpAndSettle();
    await mergeFromAnotherDevice('during-edit');
    await tester.enterText(find.byType(TextField).last, '바뀐 이름');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(storedIds(), containsAll(['during-add', 'during-edit']));
    expect(
      settingsRepository.load().categories.map((c) => c.label),
      contains('바뀐 이름'),
    );

    await tester.tap(find.byTooltip('분류 삭제').first);
    await tester.pumpAndSettle();
    await mergeFromAnotherDevice('during-delete');
    final before = storedIds().length;
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pumpAndSettle();
    expect(
      storedIds(),
      containsAll(['during-add', 'during-edit', 'during-delete']),
    );
    expect(storedIds(), hasLength(before - 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('deleting a category with events', () {
    const study = EventCategory(
      id: 'custom_study',
      label: '공부',
      colorValue: 0xff335577,
    );
    CalendarEvent studyEvent(String id, {bool weekly = false}) => CalendarEvent(
      id: id,
      title: id,
      startAt: DateTime.utc(2026, 12, 24, 1),
      endAt: DateTime.utc(2026, 12, 24, 2),
      allDay: false,
      category: study,
      colorValue: study.colorValue,
      recurrence: weekly
          ? const RecurrenceRule(frequency: RecurrenceFrequency.weekly)
          : const RecurrenceRule(),
      createdAt: DateTime.utc(2026, 12, 1),
      updatedAt: DateTime.utc(2026, 12, 1),
    );

    Future<(SettingsRepository, _CategoryDeletionRepository)> openCategories(
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.ensureCategory(study);
      final initial = settingsRepository.load();
      await settingsRepository.save(
        initial.copyWith(
          academicProfile: const AcademicProfile(
            universityId: 'smu',
            universityName: '상명대학교',
            schoolKind: 'fourYear',
            lmsCategoryId: 'custom_study',
          ),
        ),
        changedFrom: initial,
      );
      final authService = FakeGoogleDriveAuthService(account: null);
      final notificationService = FakeNotification();
      final eventRepository = _CategoryDeletionRepository([
        studyEvent('single'),
        studyEvent('series', weekly: true),
      ]);
      final driveSyncService = FakeGoogleDriveSyncService(
        authService: authService,
        eventRepository: eventRepository,
        notificationService: notificationService,
        settingsRepository: settingsRepository,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(notificationService),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(eventRepository),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
            googleDriveSyncServiceProvider.overrideWithValue(driveSyncService),
            // The real widget refresh waits on platform IO the test never runs.
            eventCommandServiceProvider.overrideWithValue(
              EventCommandService(
                repository: eventRepository,
                settingsRepository: settingsRepository,
                notificationService: notificationService,
                syncService: FakeSync(),
              ),
            ),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      final categoryRow = find.byKey(
        const ValueKey('category-settings-navigation'),
      );
      await tester.ensureVisible(categoryRow);
      await tester.pump();
      await tester.tap(categoryRow);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('category-custom_study')),
          matching: find.byTooltip('분류 삭제'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('"공부" 분류에 일정 2개가 있어요. 일정을 어떻게 할까요?'), findsOneWidget);
      return (settingsRepository, eventRepository);
    }

    List<String> categoryIds(SettingsRepository settings) =>
        settings.load().categories.map((c) => c.id).toList();

    testWidgets('cancel keeps the category and its events', (tester) async {
      final (settings, events) = await openCategories(tester);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();

      expect(categoryIds(settings), contains(study.id));
      expect(events.stored.every((e) => e.category.id == study.id), isTrue);
      expect(events.stored.every((e) => e.deletedAt == null), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('move puts every event in the chosen category first', (
      tester,
    ) async {
      final (settings, events) = await openCategories(tester);
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pumpAndSettle();

      expect(categoryIds(settings), isNot(contains(study.id)));
      expect(
        events.stored.map((e) => e.category.id),
        everyElement(EventCategory.basic.id),
      );
      expect(events.stored.every((e) => e.deletedAt == null), isTrue);
      // The LMS destination follows the events, so a refresh keeps them.
      expect(
        settings.load().academicProfile?.lmsCategoryId,
        EventCategory.basic.id,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('delete asks again, then tombstones the events', (
      tester,
    ) async {
      final (settings, events) = await openCategories(tester);
      await tester.tap(
        find.byKey(const ValueKey('category-delete-events-option')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('일정 2개를 삭제할까요? 삭제한 일정은 되돌릴 수 없어요.'), findsOneWidget);
      // Backing out of the second confirmation changes nothing.
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(categoryIds(settings), contains(study.id));
      expect(events.stored.every((e) => e.deletedAt == null), isTrue);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('category-custom_study')),
          matching: find.byTooltip('분류 삭제'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('category-delete-events-option')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('category-delete-events-confirm')),
      );
      await tester.pumpAndSettle();

      expect(categoryIds(settings), isNot(contains(study.id)));
      expect(events.stored.every((e) => e.deletedAt != null), isTrue);
      expect(
        events.stored.map((e) => e.syncStatus),
        everyElement('pending_delete'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('leaving the screen mid-move still removes the category', (
      tester,
    ) async {
      final (settings, events) = await openCategories(tester);
      events.moveGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      events.moveGate!.complete();
      await tester.pumpAndSettle();

      expect(categoryIds(settings), isNot(contains(study.id)));
      expect(
        events.stored.map((e) => e.category.id),
        everyElement(EventCategory.basic.id),
      );
    });

    testWidgets('a failed move keeps the category and says so', (tester) async {
      final (settings, events) = await openCategories(tester);
      events.failCategoryUpdate = true;
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pumpAndSettle();

      expect(
        find.text('분류의 일정을 처리하지 못해 분류를 남겼어요. 다시 시도해 주세요.'),
        findsOneWidget,
      );
      expect(categoryIds(settings), contains(study.id));
      expect(events.stored.every((e) => e.category.id == study.id), isTrue);
      expect(settings.load().academicProfile?.lmsCategoryId, study.id);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

class _GatedSettingsRepository extends SettingsRepository {
  _GatedSettingsRepository(SharedPreferences preferences, this.firstSaveGate)
    : super(preferences: preferences);

  final Completer<void> firstSaveGate;
  var _saves = 0;

  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) async {
    if (_saves++ == 0) await firstSaveGate.future;
    return super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }
}

/// Applies tombstones written in one batch, as the database does.
class _CategoryDeletionRepository extends FakeEventRepository {
  _CategoryDeletionRepository(List<CalendarEvent> events)
    : super(events: [...events]);

  List<CalendarEvent> get stored => storedEvents;

  /// Holds the category move until completed, as a slow write would.
  Completer<void>? moveGate;

  @override
  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    await moveGate?.future;
    return super.updateCategoryReferences(
      previous: previous,
      updated: updated,
      updatedAt: updatedAt,
      beforeWrite: beforeWrite,
      matchLegacyLabel: matchLegacyLabel,
    );
  }

  @override
  Future<CalendarEvent?> findById(String id) async =>
      storedEvents.where((event) => event.id == id).firstOrNull;

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {
    for (final event in events) {
      final index = storedEvents.indexWhere((stored) => stored.id == event.id);
      if (index >= 0) storedEvents[index] = event;
    }
  }
}
