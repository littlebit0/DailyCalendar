import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:daily/core/academic/academic_store.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/lms/lms_sync_service.dart';
import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/calendar/presentation/calendar_drop_handler.dart';
import 'package:daily/features/calendar/presentation/calendar_month_view.dart';
import 'package:daily/features/calendar/presentation/calendar_week_day_view.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/presentation/event_completion_action.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/core/calendar/calendar_event_ordering.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('ko'));

  testWidgets('live day results keep the calendar display policy', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    const hiddenCategory = EventCategory(
      id: 'hidden-category',
      label: '숨김 분류',
      colorValue: 0xff2563eb,
    );
    final shown = _event().copyWith(id: 'shown', title: '보이는 일정');
    final hidden = _event().copyWith(
      id: 'hidden',
      title: '숨긴 분류 일정',
      category: hiddenCategory,
      colorValue: hiddenCategory.colorValue,
    );
    final repository = _MultipleEventRepository([shown, hidden]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          eventRepositoryProvider.overrideWithValue(repository),
          eventsInRangeProvider.overrideWith(
            (ref, range) => Stream.value([shown, hidden]),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: EventDetailsPanel(date: shown.startAt, events: [shown]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('보이는 일정'), findsOneWidget);
    expect(find.text('숨긴 분류 일정'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(EventDetailsPanel)),
    );
    final settings = container.read(appSettingsProvider);
    container.read(appSettingsProvider.notifier).state = settings.copyWith(
      hiddenCategoryIds: [hiddenCategory.id],
    );
    await tester.pumpAndSettle();
    expect(find.text('보이는 일정'), findsOneWidget);
    expect(find.text('숨긴 분류 일정'), findsNothing);

    // D-day only and the current search apply to the live list as well.
    container.read(appSettingsProvider.notifier).state = settings.copyWith(
      calendarDdayOnly: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('보이는 일정'), findsNothing);
    container.read(appSettingsProvider.notifier).state = settings;
    container.read(calendarSearchQueryProvider.notifier).state = '숨긴';
    await tester.pumpAndSettle();
    expect(find.text('보이는 일정'), findsNothing);
    expect(find.text('숨긴 분류 일정'), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'details keep category and D-day text readable in $brightness',
      (tester) async {
        final color = brightness == Brightness.dark
            ? Colors.black
            : Colors.white;
        final event = _event().copyWith(
          colorValue: color.toARGB32(),
          category: EventCategory(
            id: 'contrast-category',
            label: '분류 대비',
            colorValue: color.toARGB32(),
          ),
          showDday: true,
          completed: true,
        );
        await _pumpPanel(tester, event: event, brightness: brightness);
        final titleFinder = find.text(event.title);
        final titleStyle = tester.widget<Text>(titleFinder).style!;
        final background = tester
            .widget<Material>(
              find
                  .ancestor(of: titleFinder, matching: find.byType(Material))
                  .first,
            )
            .color!;
        final dday = tester.widget<Text>(
          find.textContaining(RegExp(r'^D[-+]')),
        );
        expect(
          _contrast(titleStyle.color!, background),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(dday.style!.color!, background),
          greaterThanOrEqualTo(4.5),
        );
        expect(dday.style!.decoration, isNot(TextDecoration.lineThrough));
        expect(titleStyle.decoration, TextDecoration.lineThrough);
        await tester.tap(find.byKey(ValueKey('event-open-${event.id}')));
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        final categoryFinder = find.text('분류 대비');
        final categoryStyle = tester.widget<Text>(categoryFinder).style!;
        final sheetMaterial = tester.widget<Material>(
          find
              .ancestor(of: categoryFinder, matching: find.byType(Material))
              .first,
        );
        final sheetBackground =
            sheetMaterial.color ??
            Theme.of(tester.element(categoryFinder)).colorScheme.surface;
        expect(
          _contrast(categoryStyle.color!, sheetBackground),
          greaterThanOrEqualTo(4.5),
        );
        expect(categoryStyle.decoration, isNot(TextDecoration.lineThrough));
        expect(event.colorValue, color.toARGB32());
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        '$platform $brightness short details dismiss without content scrolling',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(400, 850));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final event = _event().copyWith(
            memo: '   ',
            clearLocation: true,
            clearUrl: true,
            clearWeather: true,
          );
          await _pumpPanel(
            tester,
            event: event,
            platform: platform,
            brightness: brightness,
          );
          await tester.tap(find.text(event.title).first);
          await tester.pump(kDoubleTapTimeout);
          await tester.pumpAndSettle();
          final scroll = find.byKey(
            const ValueKey('event-detail-content-scroll'),
          );
          final position = tester
              .widget<SingleChildScrollView>(scroll)
              .controller!
              .position;
          expect(position.maxScrollExtent, 0);
          expect(find.text('메모'), findsNothing);
          expect(find.text('더 볼 내용이 없어요.'), findsOneWidget);
          await tester.drag(scroll, const Offset(0, 650));
          await tester.pumpAndSettle();
          expect(scroll, findsNothing);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$platform $brightness long title and memo scroll completely and dismiss at top',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(390, 700));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final event = _event().copyWith(
            title: List.filled(30, '아주 긴 일정 제목').join(' '),
            memo: List.generate(45, (index) => '메모 내용 $index').join('\n'),
          );
          await _pumpPanel(
            tester,
            event: event,
            platform: platform,
            brightness: brightness,
          );
          await tester.tap(find.text(event.title).first);
          await tester.pump(kDoubleTapTimeout);
          await tester.pumpAndSettle();
          final scroll = find.byKey(
            const ValueKey('event-detail-content-scroll'),
          );
          final controller = tester
              .widget<SingleChildScrollView>(scroll)
              .controller!;
          expect(controller.position.maxScrollExtent, greaterThan(700));
          expect(find.text(event.memo!), findsOneWidget);
          await tester.drag(scroll, const Offset(0, -250));
          await tester.pumpAndSettle();
          expect(controller.offset, greaterThan(0));
          expect(scroll, findsOneWidget);
          controller.jumpTo(controller.position.maxScrollExtent);
          await tester.pump();
          expect(find.text('수정').hitTestable(), findsOneWidget);
          expect(find.text('삭제').hitTestable(), findsOneWidget);
          controller.jumpTo(0);
          await tester.pump();
          await tester.drag(scroll, const Offset(0, 600));
          await tester.pumpAndSettle();
          expect(scroll, findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('event detail shows all fields and actions', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final event = _event();
    final repository = await _pumpPanel(tester, event: event);

    await tester.tap(find.text('비밀 회의').first);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('event-detail-todo-meeting-event')),
      findsOneWidget,
    );
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(repository.event.completed, isTrue);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);

    expect(find.text('시간'), findsOneWidget);
    expect(find.text('장소'), findsOneWidget);
    expect(find.text('서울시청'), findsWidgets);
    expect(find.text('지도 바로가기'), findsWidgets);
    expect(find.text('URI'), findsOneWidget);
    expect(find.text('https://example.com/meeting'), findsWidgets);
    expect(find.text('날씨'), findsOneWidget);
    expect(find.text('맑음'), findsWidgets);
    expect(find.text('메모'), findsOneWidget);
    expect(find.text('준비물 확인'), findsWidgets);
    expect(find.text('수정'), findsOneWidget);
    expect(find.text('삭제'), findsOneWidget);
  });

  // Issue #1273: academic rows show a short label instead of the address.
  testWidgets('academic event links show only the details label', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final launched = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'launch') {
        launched.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    const url = 'https://www.gachon.ac.kr/kor/1075/subview.do';
    // Stored rows come back with a hashed category ID, not the academic one.
    final event = _event().copyWith(
      url: url,
      category: EventCategory.fromStored('academic_gachon'),
    );
    final subscriptions = {
      'gachon': AcademicSubscription(
        universityId: 'gachon',
        year: 2026,
        managedIds: {event.id},
      ).toJson(),
    };
    final semantics = tester.ensureSemantics();
    await _pumpPanel(
      tester,
      event: event,
      initialPreferences: {
        'flutter.${AcademicStore.key}': jsonEncode(subscriptions),
      },
    );

    expect(find.text(url), findsNothing);
    expect(find.text('자세히 보기'), findsOneWidget);
    expect(find.bySemanticsLabel('자세히 보기, www.gachon.ac.kr'), findsOneWidget);
    await tester.tap(find.text('자세히 보기'));
    // The card's double-tap completion holds the gesture until it times out.
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(launched, [url]);

    await tester.tap(find.text('비밀 회의').first);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.text(url), findsNothing);
    expect(find.text('URI'), findsNothing);
    await tester.tap(find.text('자세히 보기').last);
    await tester.pumpAndSettle();
    expect(launched, [url, url]);
    semantics.dispose();
  });

  group('event link (#1445)', () {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');

    /// Taps the link in the detail sheet, or on the card when [onCard] is true,
    /// and returns the addresses handed to the system.
    Future<List<String>> open(
      WidgetTester tester,
      String url, {
      Future<Object?> Function()? result,
      bool onCard = false,
    }) async {
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final launched = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
          return result == null ? true : await result();
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _pumpPanel(tester, event: _event().copyWith(url: url));
      if (onCard) {
        await tester.tap(find.text(url));
      } else {
        await tester.tap(find.text('비밀 회의').first);
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        await tester.tap(find.text('열기'));
      }
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      return launched;
    }

    for (final (url, opened) in [
      ('mailto:a@example.com', 'mailto:a@example.com'),
      ('tel:010-1234-5678', 'tel:010-1234-5678'),
      ('tel:12345', 'tel:12345'),
      ('zoommtg://zoom.us/join?confno=1', 'zoommtg://zoom.us/join?confno=1'),
      ('HTTPS://example.com/x', 'https://example.com/x'),
      ('example.com:8080/x', 'https://example.com:8080/x'),
      ('example.com/x', 'https://example.com/x'),
    ]) {
      testWidgets('opens $url as written', (tester) async {
        expect(await open(tester, url), [opened]);
        expect(find.byType(AlertDialog), findsNothing);
      });
    }

    for (final (url, onCard) in [
      ('file:///etc/passwd', false),
      ('javascript:alert(1)', true),
    ]) {
      testWidgets('refuses $url and says why', (tester) async {
        expect(await open(tester, url, onCard: onCard), isEmpty);
        expect(
          find.text('이 링크는 열 수 없어요. 웹, 메일, 전화, Zoom 주소만 열 수 있어요.'),
          findsOneWidget,
        );
      });
    }

    for (final (name, result) in <(String, Future<Object?> Function())>[
      ('refused', () async => false),
      ('failed', () async => throw PlatformException(code: 'no handler')),
    ]) {
      testWidgets('a $name launch is reported over the detail sheet', (
        tester,
      ) async {
        await open(tester, 'https://example.com', result: result);
        expect(find.text('링크를 열지 못했어요.').hitTestable(), findsOneWidget);
        await tester.tap(find.text('확인'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('event-detail-todo-meeting-event')),
          findsOneWidget,
        );
      });
    }
  });

  // Issue #378: run with TZ=America/New_York to cross real DST days.
  testWidgets('all-day range shows its last day across DST', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final event = _event().copyWith(
      startAt: DateTime(2026, 3, 6),
      endAt: DateTime(2026, 3, 9),
      allDay: true,
    );
    await _pumpPanel(tester, event: event);
    expect(find.text('2026년 3월 6일 - 2026년 3월 8일 종일'), findsOneWidget);
  });

  testWidgets('event card and action boxes respond across their full bounds', (
    tester,
  ) async {
    final event = _event();
    await _pumpPanel(tester, event: event);

    final openArea = find.byKey(ValueKey('event-open-${event.id}'));
    for (final point in _insetCorners(tester.getRect(openArea))) {
      await tester.tapAt(point);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.text('시간'), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
    }

    final editArea = find.byKey(ValueKey('event-edit-${event.id}'));
    for (final point in _insetCorners(tester.getRect(editArea))) {
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(find.byType(EventEditorDialog), findsOneWidget);
      await tester.tap(find.text('취소').last);
      await tester.pumpAndSettle();
    }

    final deleteArea = find.byKey(ValueKey('event-delete-${event.id}'));
    for (final point in _insetCorners(tester.getRect(deleteArea))) {
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(find.text('일정 삭제'), findsOneWidget);
      await tester.tap(find.text('취소').last);
      await tester.pumpAndSettle();
    }
  });

  group('a required update', () {
    testWidgets('refuses editing and deleting from the detail panel', (
      tester,
    ) async {
      final event = _event();
      await _pumpPanel(
        tester,
        event: event,
        requiredUpdate: ValueNotifier<String?>('4.1.0'),
      );
      await tester.tap(find.byKey(ValueKey('event-edit-${event.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(EventEditorDialog), findsNothing);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
      await tester.tap(find.text('닫기'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ValueKey('event-delete-${event.id}')));
      await tester.pumpAndSettle();
      expect(find.text('일정 삭제'), findsNothing);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
    });

    group('found while an atomic write is reading its rows', () {
      const email = 'student@example.com';
      Future<(EventCommandService, _SingleEventRepository)> atomicService(
        CalendarEvent event,
      ) async {
        SharedPreferences.setMockInitialValues({});
        final settings = SettingsRepository(
          preferences: await SharedPreferences.getInstance(),
        );
        await settings.saveGoogleAccount(const GoogleAccount(email: email));
        final repository = _SingleEventRepository(event);
        var blocked = false;
        repository.beforeResolve = () => blocked = true;
        return (
          EventCommandService(
            repository: repository,
            settingsRepository: settings,
            notificationService: _NoopNotificationService(),
            syncService: _NoopSyncService(),
            blocked: () => blocked,
          ),
          repository,
        );
      }

      CalendarEvent repeating() => _event().copyWith(
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );

      CalendarEvent lmsEvent() {
        final metadata = LmsEventMetadata(
          schoolId: 'smu',
          ownerId: email,
          lmsUserId: '70001',
          courseId: '8001',
          courseTitle: '수업',
          activityType: 'assignment',
          activityId: '9001',
          sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=9001',
          dueAt: DateTime.utc(2026, 9, 26, 14, 59),
        );
        return _event().copyWith(
          id: LmsSyncService.eventId(metadata),
          lms: metadata,
        );
      }

      Future<void> expectNoChange(
        _SingleEventRepository repository,
        Future<void> operation,
      ) async {
        await expectLater(operation, throwsA(isA<EventWritesBlocked>()));
        expect(repository.resolved, 0);
      }

      test('deletes no event', () async {
        final event = _event();
        final (service, repository) = await atomicService(event);
        await expectLater(
          service.delete(event.id),
          throwsA(isA<EventWritesBlocked>()),
        );
        expect(repository.writes, 0);
      });

      test('changes no category rows', () async {
        final (service, repository) = await atomicService(_event());
        await expectLater(
          service.updateCategoryUsage(
            previous: EventCategory.basic,
            updated: EventCategory.holiday,
          ),
          throwsA(isA<EventWritesBlocked>()),
        );
        expect(repository.writes, 0);
      });

      test('moves no occurrence', () async {
        final event = repeating();
        final (service, repository) = await atomicService(event);
        await expectNoChange(
          repository,
          service.moveRecurringOccurrence(
            occurrence: event,
            targetStart: event.startAt.add(const Duration(days: 1)),
            scope: RecurringMoveScope.onlyThis,
          ),
        );
      });

      test('edits no series', () async {
        final event = repeating();
        final (service, repository) = await atomicService(event);
        await expectNoChange(
          repository,
          service.editRecurringOccurrence(
            occurrence: event,
            draft: EventDraft(
              title: '바뀐 제목',
              startAt: event.startAt,
              endAt: event.endAt,
            ),
            scope: RecurringEditScope.all,
          ),
        );
      });

      test('completes no occurrence', () async {
        final event = repeating().copyWith(occurrenceId: 'occurrence');
        final (service, repository) = await atomicService(event);
        await expectNoChange(repository, service.setCompleted(event, true));
      });

      test('completes no school event', () async {
        final event = lmsEvent();
        final (service, repository) = await atomicService(event);
        await expectNoChange(repository, service.setCompleted(event, true));
      });

      test('edits no school event', () async {
        final event = lmsEvent();
        final (service, repository) = await atomicService(event);
        await expectNoChange(
          repository,
          service.save(event.copyWith(memo: '메모')),
        );
      });
    });

    group('found while the service is waiting on its lookup', () {
      Future<(EventCommandService, _SingleEventRepository, Completer<void>)>
      waitingService(CalendarEvent event) async {
        SharedPreferences.setMockInitialValues({});
        final repository = _SingleEventRepository(event);
        final gate = Completer<void>();
        repository.lookupGate = gate;
        var blocked = false;
        final service = EventCommandService(
          repository: repository,
          settingsRepository: SettingsRepository(
            preferences: await SharedPreferences.getInstance(),
          ),
          notificationService: _NoopNotificationService(),
          syncService: _NoopSyncService(),
          blocked: () => blocked,
        );
        gate.future.then((_) => blocked = true);
        return (service, repository, gate);
      }

      test('stores no completion', () async {
        final event = _event();
        final (service, repository, gate) = await waitingService(event);
        final saving = service.setCompleted(event, true);
        gate.complete();
        await expectLater(saving, throwsA(isA<EventWritesBlocked>()));
        expect(repository.writes, 0);
      });

      test('stores no edit', () async {
        final event = _event();
        final (service, repository, gate) = await waitingService(event);
        final saving = service.save(event.copyWith(title: '바뀐 제목'));
        gate.complete();
        await expectLater(saving, throwsA(isA<EventWritesBlocked>()));
        expect(repository.writes, 0);
      });

      test('a batch stops before writing', () async {
        final event = _event();
        final (service, repository, gate) = await waitingService(event);
        final importing = service.importBatch(
          [event],
          prepare: (incoming) async {
            await repository.findById(incoming.id);
            return incoming;
          },
        );
        gate.complete();
        expect(await importing, isEmpty);
        expect(repository.writes, 0);
      });

      test(
        'an event already saved still gets its reminder and upload',
        () async {
          SharedPreferences.setMockInitialValues({});
          final event = _event();
          final repository = _SingleEventRepository(event);
          final notifications = _RecordingNotifications();
          final sync = _RecordingSync();
          var blocked = false;
          repository.afterSave = () => blocked = true;
          final service = EventCommandService(
            repository: repository,
            settingsRepository: SettingsRepository(
              preferences: await SharedPreferences.getInstance(),
            ),
            notificationService: notifications,
            syncService: sync,
            blocked: () => blocked,
          );
          final saved = await service.importBatch([
            event,
            event.copyWith(id: 'second'),
          ]);
          expect(saved, {event.id});
          expect(repository.writes, 1);
          expect(notifications.scheduled, [event.id]);
          expect(sync.upserts, [event.id]);
        },
      );

      test('deletes nothing', () async {
        final event = _event();
        final (service, repository, gate) = await waitingService(event);
        final deleting = service.delete(event.id);
        gate.complete();
        await expectLater(deleting, throwsA(isA<EventWritesBlocked>()));
        expect(repository.writes, 0);
      });
    });

    testWidgets('refuses the completion checkbox', (tester) async {
      final event = _event();
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final required = ValueNotifier<String?>(null);
      final repository = await _pumpPanel(
        tester,
        event: event,
        requiredUpdate: required,
      );
      await tester.tap(find.text('비밀 회의').first);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      required.value = '4.1.0';
      await tester.tap(find.byKey(ValueKey('event-detail-todo-${event.id}')));
      await tester.pumpAndSettle();
      expect(repository.writes, 0);
      expect(repository.event.completed, isFalse);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
    });

    testWidgets('refuses the double-tap completion, also after the lookup', (
      tester,
    ) async {
      final event = _event();
      VoidCallback? toggle;
      final required = ValueNotifier<String?>('4.1.0');
      final repository = await _pumpPanel(
        tester,
        event: event,
        requiredUpdate: required,
        body: EventCompletionAction(
          event: event,
          builder: (onDoubleTap) {
            toggle = onDoubleTap;
            return const SizedBox();
          },
        ),
      );
      toggle!();
      await tester.pumpAndSettle();
      expect(repository.writes, 0);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
      await tester.tap(find.text('닫기'));
      await tester.pumpAndSettle();

      required.value = null;
      final gate = Completer<void>();
      repository.lookupGate = gate;
      toggle!();
      await tester.pump();
      required.value = '4.1.0';
      gate.complete();
      await tester.pumpAndSettle();
      expect(repository.writes, 0);

      required.value = null;
      repository.lookupGate = null;
      toggle!();
      await tester.pumpAndSettle();
      expect(repository.writes, greaterThan(0));
    });

    testWidgets('is rechecked when saving an editor that was already open', (
      tester,
    ) async {
      final event = _event();
      final required = ValueNotifier<String?>(null);
      final repository = await _pumpPanel(
        tester,
        event: event,
        requiredUpdate: required,
      );
      await tester.tap(find.byKey(ValueKey('event-edit-${event.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(EventEditorDialog), findsOneWidget);

      required.value = '4.1.0';
      await tester.enterText(find.byType(TextField).first, '바꾼 제목');
      await tester.tap(find.text('저장').last);
      await tester.pumpAndSettle();
      expect(repository.event.title, event.title);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
    });

    testWidgets('an edit of an event deleted meanwhile only shows a notice', (
      tester,
    ) async {
      final event = _event();
      final repository = await _pumpPanel(tester, event: event);
      await tester.tap(find.byKey(ValueKey('event-edit-${event.id}')));
      await tester.pumpAndSettle();

      final deleted = event.copyWith(deletedAt: DateTime.utc(2026, 11, 17));
      repository.event = deleted;
      await tester.enterText(find.byType(TextField).first, '바꾼 제목');
      await tester.tap(find.text('저장').last);
      await tester.pumpAndSettle();

      expect(repository.event, same(deleted));
      expect(find.text('일정이 바뀌었어요. 다시 확인해 주세요.'), findsOneWidget);
    });

    final repeating = _event().copyWith(
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    );

    testWidgets('is rechecked after the delete confirmation', (tester) async {
      final event = _event();
      final required = ValueNotifier<String?>(null);
      final repository = await _pumpPanel(
        tester,
        event: event,
        requiredUpdate: required,
      );
      await tester.tap(find.byKey(ValueKey('event-delete-${event.id}')));
      await tester.pumpAndSettle();

      required.value = '4.1.0';
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pumpAndSettle();
      expect(repository.writes, 0);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
    });

    Future<_SingleEventRepository> openRepeatingDelete(
      WidgetTester tester,
      ValueNotifier<String?> required,
    ) async {
      final repository = await _pumpPanel(
        tester,
        event: repeating,
        requiredUpdate: required,
      );
      await tester.tap(find.byKey(ValueKey('event-delete-${repeating.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pumpAndSettle();
      expect(find.text('반복 일정 삭제'), findsOneWidget);
      return repository;
    }

    testWidgets('lets a repeating delete through while up to date', (
      tester,
    ) async {
      final repository = await openRepeatingDelete(
        tester,
        ValueNotifier<String?>(null),
      );
      await tester.tap(find.text('전체 삭제'));
      await tester.pumpAndSettle();
      expect(repository.writes, 1);
    });

    testWidgets('is rechecked after the repeating delete scope', (
      tester,
    ) async {
      final required = ValueNotifier<String?>(null);
      final repository = await openRepeatingDelete(tester, required);
      required.value = '4.1.0';
      await tester.tap(find.text('전체 삭제'));
      await tester.pumpAndSettle();
      expect(repository.writes, 0);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
    });

    testWidgets('is rechecked after the slow lookup of a repeating delete', (
      tester,
    ) async {
      final required = ValueNotifier<String?>(null);
      final repository = await openRepeatingDelete(tester, required);
      final gate = Completer<void>();
      repository.lookupGate = gate;
      await tester.tap(find.text('전체 삭제'));
      await tester.pump();
      required.value = '4.1.0';
      gate.complete();
      await tester.pumpAndSettle();
      expect(repository.writes, 0);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
    });

    Future<(BuildContext, WidgetRef, _SingleEventRepository)> pumpDropHost(
      WidgetTester tester,
      CalendarEvent event,
      ValueNotifier<String?> required,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settings = SettingsRepository(preferences: preferences);
      final repository = _SingleEventRepository(event);
      late BuildContext hostContext;
      late WidgetRef hostRef;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            eventRepositoryProvider.overrideWithValue(repository),
            eventCommandServiceProvider.overrideWithValue(
              EventCommandService(
                repository: repository,
                settingsRepository: settings,
                notificationService: _NoopNotificationService(),
                syncService: _NoopSyncService(),
              ),
            ),
            requiredUpdateVersionProvider.overrideWithValue(required),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  hostContext = context;
                  hostRef = ref;
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      );
      return (hostContext, hostRef, repository);
    }

    final target = DateTime(2026, 7, 20, 10);

    testWidgets('a list drop index counts displayed lecture-mode rows', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final day = DateTime(2026, 7, 20);
      final store = settings.timetableStore;
      await store.selectTerm(2026, '2');
      await store.setTermPeriod(
        2026,
        '2',
        TimetablePeriod(
          start: DateTime(2026, 7, 1),
          end: DateTime(2026, 8, 31),
        ),
      );
      await store.save(
        TimetableClass(
          id: 'class',
          title: '자료구조',
          academicYear: 2026,
          semester: '2',
          meetings: const [
            ClassMeeting(id: 'm', weekday: 1, startMinute: 540, endMinute: 600),
          ],
        ),
      );
      await store.setOverride('class', 'm', day, LectureMode.video);
      CalendarEvent at(String id, int hour) => _event().copyWith(
        id: id,
        title: id,
        startAt: DateTime(2026, 7, 20, hour),
        endAt: DateTime(2026, 7, 20, hour, 30),
      );
      final a = at('A', 10), b = at('B', 11), c = at('C', 12);
      final repository = _MultipleEventRepository([a, b, c]);
      late BuildContext hostContext;
      late WidgetRef hostRef;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            eventRepositoryProvider.overrideWithValue(repository),
            timetableStoreProvider.overrideWithValue(store),
            syncServiceProvider.overrideWithValue(_NoopSyncService()),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                hostContext = context;
                hostRef = ref;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      // Displayed: [자료구조 영상 강의, A, B, C]; C dropped before B is index 2.
      await debugDropCalendarEventOnDate(
        hostContext,
        hostRef,
        c,
        day,
        targetIndex: 2,
      );
      final keys = hostRef
          .read(appSettingsProvider)
          .calendarManualEventOrders[calendarDateKey(day)]!
          .eventKeys;
      // The lecture-mode row keeps its place too (#1275).
      expect(keys, [
        'timetable/class/m/2026-07-20',
        ...[a, c, b].map(calendarEventOrderKey),
      ]);
    });

    testWidgets('a drop above a holiday saves the order below it (#1300)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final day = DateTime(2026, 8, 15);
      CalendarEvent at(String id, int hour) => _event().copyWith(
        id: id,
        title: id,
        startAt: DateTime(2026, 8, 15, hour),
        endAt: DateTime(2026, 8, 15, hour, 30),
      );
      final a = at('A', 10), b = at('B', 11);
      final repository = _MultipleEventRepository([a, b]);
      late BuildContext hostContext;
      late WidgetRef hostRef;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            eventRepositoryProvider.overrideWithValue(repository),
            syncServiceProvider.overrideWithValue(_NoopSyncService()),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                hostContext = context;
                hostRef = ref;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      final holiday = hostRef
          .read(koreanHolidayServiceProvider)
          .holidayEventsInRange(day, DateTime(2026, 8, 16))
          .single;
      // Displayed: [광복절, A, B]; B dropped at the very top.
      await debugDropCalendarEventOnDate(
        hostContext,
        hostRef,
        b,
        day,
        targetIndex: 0,
      );
      final keys = hostRef
          .read(appSettingsProvider)
          .calendarManualEventOrders[calendarDateKey(day)]!
          .eventKeys;
      expect(keys, [
        calendarEventOrderKey(holiday),
        ...[b, a].map(calendarEventOrderKey),
      ]);
    });

    /// A host whose view [show] can remove while the scope stays alive.
    Future<(BuildContext, WidgetRef, SettingsRepository)> pumpRemovableHost(
      WidgetTester tester,
      _SingleEventRepository repository,
      ValueNotifier<bool> show,
      SyncService sync,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      late BuildContext hostContext;
      late WidgetRef hostRef;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            eventRepositoryProvider.overrideWithValue(repository),
            syncServiceProvider.overrideWithValue(sync),
            eventCommandServiceProvider.overrideWithValue(
              EventCommandService(
                repository: repository,
                settingsRepository: settings,
                notificationService: _NoopNotificationService(),
                syncService: _NoopSyncService(),
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: show,
                builder: (_, shown, _) => shown
                    ? Consumer(
                        builder: (context, ref, _) {
                          hostContext = context;
                          hostRef = ref;
                          return const SizedBox();
                        },
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      return (hostContext, hostRef, settings);
    }

    testWidgets('a drop saves its order after its view is removed (#966)', (
      tester,
    ) async {
      final event = _event();
      final repository = _SingleEventRepository(event);
      final show = ValueNotifier(true);
      final sync = _CountingSettingsSync();
      final (context, ref, settings) = await pumpRemovableHost(
        tester,
        repository,
        show,
        sync,
      );
      final day = DateUtils.dateOnly(event.startAt);
      final next = DateTime(day.year, day.month, day.day + 1);
      final gate = Completer<void>();
      repository.lookupGate = gate;
      final drop = debugDropCalendarEventOnDate(context, ref, event, next);
      await tester.pump();
      // The view goes away while the event save is still running.
      show.value = false;
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      await drop;
      expect(repository.writes, 1);
      expect(
        settings
            .load()
            .calendarManualEventOrders[calendarDateKey(next)]
            ?.eventKeys,
        [calendarEventOrderKey(repository.event)],
      );
      expect(sync.settingsBackups, 1);
    });

    testWidgets('a fixed event reorders its own day but never moves (#1275)', (
      tester,
    ) async {
      final event = _event().copyWith(readOnly: true);
      final repository = _SingleEventRepository(event);
      final (context, ref, settings) = await pumpRemovableHost(
        tester,
        repository,
        ValueNotifier(true),
        _NoopSyncService(),
      );
      final day = DateUtils.dateOnly(event.startAt);
      final next = DateTime(day.year, day.month, day.day + 1);

      await debugDropCalendarEventOnDate(context, ref, event, next);
      await tester.pumpAndSettle();
      expect(repository.writes, 0);
      expect(
        settings.load().calendarManualEventOrders[calendarDateKey(next)],
        isNull,
      );

      await debugDropCalendarEventOnDate(context, ref, event, day);
      await tester.pumpAndSettle();
      expect(repository.writes, 0);
      // 2026-07-17 is 제헌절, which stays above the dropped event (#1300).
      expect(
        settings
            .load()
            .calendarManualEventOrders[calendarDateKey(day)]
            ?.eventKeys,
        ['kr-holiday-2026-7-17-제헌절', calendarEventOrderKey(event)],
      );
    });

    testWidgets('a range editor saves after its page is removed (#966)', (
      tester,
    ) async {
      final repository = _SingleEventRepository(_event());
      final show = ValueNotifier(true);
      final (context, ref, _) = await pumpRemovableHost(
        tester,
        repository,
        show,
        _NoopSyncService(),
      );
      final day = DateTime(2026, 7, 21);
      unawaited(
        debugOpenRangeEventEditor(context, ref, day, day, [
          EventCategory.basic,
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.byType(EventEditorDialog), findsOneWidget);
      show.value = false;
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '제거 뒤 추가');
      await tester.tap(find.text('저장').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(repository.saved.map((e) => e.title), contains('제거 뒤 추가'));
    });

    testWidgets('lets a repeating time drop through while up to date', (
      tester,
    ) async {
      final (context, ref, repository) = await pumpDropHost(
        tester,
        repeating,
        ValueNotifier<String?>(null),
      );
      unawaited(debugDropCalendarEventAtTime(context, ref, repeating, target));
      await tester.pumpAndSettle();
      await tester.tap(find.text('이 일정만'));
      await tester.pumpAndSettle();
      expect(repository.writes, greaterThan(0));
      // 옮긴 한 회는 새 시각으로, 원래 반복은 그 회를 뺀 채 저장된다.
      final moved = repository.saved.singleWhere((e) => e.id != repeating.id);
      expect(moved.startAt, target);
      expect(
        moved.endAt,
        target.add(repeating.endAt.difference(repeating.startAt)),
      );
      expect(moved.recurrence.isRepeating, isFalse);
      final series = repository.saved.lastWhere((e) => e.id == repeating.id);
      expect(series.startAt, repeating.startAt);
      expect(
        series.recurrence.excludedDates,
        contains(DateUtils.dateOnly(repeating.startAt)),
      );
    });

    testWidgets(
      'a repeating multi-day event moves by the days dragged (#1365)',
      (tester) async {
        final trip = repeating.copyWith(
          startAt: DateTime(2026, 7, 13),
          endAt: DateTime(2026, 7, 16),
          allDay: true,
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
          ),
        );
        final (context, ref, repository) = await pumpDropHost(
          tester,
          trip,
          ValueNotifier<String?>(null),
        );
        final middle = DateTime(2026, 7, 14);

        // Same day: only the order changes, so no scope is asked.
        await debugDropCalendarEventOnDate(
          context,
          ref,
          trip,
          middle,
          grabbedDate: middle,
        );
        await tester.pumpAndSettle();
        expect(find.text('반복 일정 이동'), findsNothing);
        expect(repository.writes, 0);

        unawaited(
          debugDropCalendarEventOnDate(
            context,
            ref,
            trip,
            DateTime(2026, 7, 15),
            grabbedDate: middle,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('이 일정만'));
        await tester.pumpAndSettle();
        final moved = repository.saved.singleWhere((e) => e.id != trip.id);
        expect(moved.startAt, DateTime(2026, 7, 14));
        expect(moved.endAt, DateTime(2026, 7, 17));
      },
    );

    testWidgets('refuses every drop when already required', (tester) async {
      final (context, ref, repository) = await pumpDropHost(
        tester,
        _event(),
        ValueNotifier<String?>('4.1.0'),
      );
      unawaited(debugDropCalendarEventOnDate(context, ref, _event(), target));
      await tester.pumpAndSettle();
      expect(repository.writes, 0);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
    });

    testWidgets('is rechecked before a plain drop writes', (tester) async {
      final required = ValueNotifier<String?>(null);
      final (context, ref, repository) = await pumpDropHost(
        tester,
        _event(),
        required,
      );
      // The drop first reads the affected range, leaving time for a release.
      final drop = debugDropCalendarEventAtTime(context, ref, _event(), target);
      required.value = '4.1.0';
      await tester.pumpAndSettle();
      await drop;
      expect(repository.writes, 0);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
    });

    for (final (name, drop)
        in <(String, Future<void> Function(BuildContext, WidgetRef))>[
          (
            'time',
            (context, ref) =>
                debugDropCalendarEventAtTime(context, ref, repeating, target),
          ),
          (
            'date',
            (context, ref) =>
                debugDropCalendarEventOnDate(context, ref, repeating, target),
          ),
        ]) {
      testWidgets('is rechecked after the $name drop scope', (tester) async {
        final required = ValueNotifier<String?>(null);
        final (context, ref, repository) = await pumpDropHost(
          tester,
          repeating,
          required,
        );
        unawaited(drop(context, ref));
        await tester.pumpAndSettle();
        expect(find.text('반복 일정 이동'), findsOneWidget);
        required.value = '4.1.0';
        await tester.tap(find.text('이 일정만'));
        await tester.pumpAndSettle();
        expect(repository.writes, 0);
        expect(find.text('업데이트가 필요해요'), findsOneWidget);
      });

      testWidgets('is rechecked after the slow lookup of a $name drop', (
        tester,
      ) async {
        final required = ValueNotifier<String?>(null);
        final (context, ref, repository) = await pumpDropHost(
          tester,
          repeating,
          required,
        );
        unawaited(drop(context, ref));
        await tester.pumpAndSettle();
        final gate = Completer<void>();
        repository.lookupGate = gate;
        await tester.tap(find.text('이 일정만'));
        await tester.pump();
        required.value = '4.1.0';
        gate.complete();
        await tester.pumpAndSettle();
        expect(repository.writes, 0);
        expect(find.text('업데이트가 필요해요'), findsOneWidget);
      });
    }

    testWidgets('gates the class actions of the week and day schedules', (
      tester,
    ) async {
      final required = ValueNotifier<String?>(null);
      final (context, ref, _) = await pumpDropHost(tester, _event(), required);
      var opened = 0;
      final action = debugGatedClassActions(context, ref, {
        'class': () => opened++,
      })['class']!;
      action();
      expect(opened, 1);
      required.value = '4.1.0';
      action();
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(find.text('업데이트가 필요해요'), findsOneWidget);
    });
  });

  group('repeating "future" delete (#882)', () {
    final base = _event().copyWith(
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    );
    CalendarEvent occurrence(CalendarEvent source, int day) => source.copyWith(
      occurrenceId: '${source.id}@$day',
      startAt: DateTime(2026, 7, day, 10),
      endAt: DateTime(2026, 7, day, 11),
    );

    Future<_SingleEventRepository> deleteFuture(
      WidgetTester tester,
      CalendarEvent source,
      CalendarEvent shown, {
      String scope = '이 일정과 이후 일정',
    }) async {
      final repository = await _pumpPanel(tester, event: source, shown: shown);
      await tester.tap(find.byKey(ValueKey('event-delete-${source.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(scope));
      await tester.pumpAndSettle();
      return repository;
    }

    testWidgets('on the first occurrence deletes the series', (tester) async {
      final repository = await deleteFuture(tester, base, occurrence(base, 17));
      expect(repository.deletes, 1);
      expect(repository.saved.single.recurrence, same(base.recurrence));
    });

    testWidgets('deletes the series when every earlier one was excluded', (
      tester,
    ) async {
      final source = base.copyWith(
        recurrence: base.recurrence.copyWith(
          excludedDates: [DateTime(2026, 7, 17), DateTime(2026, 7, 18)],
        ),
      );
      final repository = await deleteFuture(
        tester,
        source,
        occurrence(source, 19),
      );
      expect(repository.deletes, 1);
      expect(repository.saved.single.recurrence, same(source.recurrence));
    });

    testWidgets('on a later occurrence only ends the series before it', (
      tester,
    ) async {
      final repository = await deleteFuture(tester, base, occurrence(base, 19));
      expect(repository.deletes, 0);
      expect(repository.saved.single.recurrence.until, DateTime(2026, 7, 18));
    });

    testWidgets('"only this" deletes the series with its last occurrence '
        '(#1501)', (tester) async {
      for (final (excluded, deletes) in [(17, 1), (null, 0)]) {
        final source = base.copyWith(
          recurrence: base.recurrence.copyWith(
            count: 2,
            excludedDates: [if (excluded != null) DateTime(2026, 7, excluded)],
          ),
        );
        final repository = await deleteFuture(
          tester,
          source,
          occurrence(source, 18),
          scope: '이 일정만',
        );
        expect(repository.deletes, deletes);
        expect(repository.writes, 1);
        expect(repository.saved.single.recurrence.excludedDates, [
          if (excluded != null) DateTime(2026, 7, excluded),
          DateTime(2026, 7, 18),
        ]);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  testWidgets('repeating delete uses the delete-specific all scope label', (
    tester,
  ) async {
    final event = _event().copyWith(
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    );
    await _pumpPanel(tester, event: event);

    await tester.tap(find.byKey(ValueKey('event-delete-${event.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제').last);
    await tester.pumpAndSettle();

    expect(find.text('전체 삭제'), findsOneWidget);
    expect(find.text('전체 반복'), findsNothing);
  });

  testWidgets(
    'long press keeps the day panel visible and exposes an order target',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final event = _event();
      DateTime? droppedDate;
      int? droppedIndex;
      CalendarEvent? droppedEvent;
      final dragStates = <bool>[];
      await _pumpPanel(
        tester,
        event: event,
        onEventDropped: (drag, date, index) async {
          droppedEvent = drag.event;
          droppedDate = date;
          droppedIndex = index;
        },
        onEventDragStateChanged: dragStates.add,
      );

      final draggable = find.byKey(const ValueKey('event-drag-meeting-event'));
      final gesture = await tester.startGesture(tester.getCenter(draggable));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.byKey(const ValueKey('event-date-drop-overlay')),
        findsNothing,
      );
      expect(find.textContaining('2026'), findsWidgets);
      final target = find.byKey(
        const ValueKey('event-order-drop-meeting-event'),
      );
      expect(target, findsOneWidget);
      await gesture.moveTo(tester.getBottomRight(target) - const Offset(8, 4));
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(droppedDate, DateTime(2026, 7, 17, 10));
      expect(droppedEvent?.id, event.id);
      expect(droppedEvent?.occurrenceId, event.occurrenceId);
      expect(droppedIndex, 1);
      expect(dragStates, containsAllInOrder([true, false]));
    },
  );

  testWidgets('empty day panel accepts a calendar event for its date', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(520, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final event = _event();
    final repository = _SingleEventRepository(event);
    final commandService = EventCommandService(
      repository: repository,
      settingsRepository: settingsRepository,
      notificationService: _NoopNotificationService(),
      syncService: _NoopSyncService(),
    );
    final targetDate = DateTime(2026, 7, 20);
    DateTime? droppedDate;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          eventRepositoryProvider.overrideWithValue(repository),
          eventCommandServiceProvider.overrideWithValue(commandService),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  width: 240,
                  height: 64,
                  child: CalendarEventDraggable(
                    event: event,
                    child: const ColoredBox(color: Colors.blue),
                  ),
                ),
                Expanded(
                  child: EventDetailsPanel(
                    date: targetDate,
                    events: const [],
                    onEventDropped: (event, date, index) async {
                      droppedDate = date;
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('일정이 없어요.'), findsOneWidget);
    final source = find.byType(CalendarEventDraggable).first;
    final target = find.byKey(const ValueKey('event-details-date-drop-target'));
    final gesture = await tester.startGesture(tester.getCenter(source));
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(droppedDate, targetDate);
  });

  testWidgets(
    'reordering lifts the full title and moves events around the insertion gap',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final first = _event().copyWith(
        id: 'reorder-first',
        title: '첫 번째 일정',
        startAt: DateTime(2026, 7, 18, 9),
        endAt: DateTime(2026, 7, 18, 10),
      );
      final second = _event().copyWith(
        id: 'reorder-second',
        title: '두 번째 일정',
        startAt: DateTime(2026, 7, 18, 11),
        endAt: DateTime(2026, 7, 18, 12),
        completed: true,
      );
      int? droppedIndex;
      await _pumpEventList(
        tester,
        events: [first, second],
        onEventDropped: (event, date, index) async {
          droppedIndex = index;
        },
      );

      final firstDrag = find.byKey(const ValueKey('event-drag-reorder-first'));
      final secondDrag = find.byKey(
        const ValueKey('event-drag-reorder-second'),
      );
      final firstRect = tester.getRect(firstDrag);
      final firstTopBefore = firstRect.top;
      final gesture = await tester.startGesture(tester.getCenter(secondDrag));
      await tester.pump(const Duration(milliseconds: 400));

      final feedback = find.byKey(
        const ValueKey('calendar-event-drag-feedback-reorder-second'),
      );
      expect(feedback, findsOneWidget);
      expect(
        find.descendant(of: feedback, matching: find.text('두 번째 일정')),
        findsOneWidget,
      );

      await gesture.moveTo(Offset(firstRect.center.dx, firstRect.top + 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      final firstGap = find.byKey(const ValueKey('event-reorder-gap-0'));
      expect(tester.getSize(firstGap).height, greaterThan(40));
      expect(tester.getTopLeft(firstDrag).dy, greaterThan(firstTopBefore + 40));

      await gesture.moveBy(const Offset(0, 1));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(droppedIndex, 0);
      expect(feedback, findsNothing);
    },
  );

  testWidgets('an event dropped above a holiday lands below it (#1300)', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final holiday = _event().copyWith(
      id: 'holiday-top',
      title: '광복절',
      startAt: DateTime(2026, 7, 18),
      endAt: DateTime(2026, 7, 19),
      allDay: true,
      holiday: true,
    );
    final other = _event().copyWith(
      id: 'holiday-other',
      title: '다른 일정',
      startAt: DateTime(2026, 7, 18, 11),
      endAt: DateTime(2026, 7, 18, 12),
    );
    int? droppedIndex;
    await _pumpEventList(
      tester,
      events: [holiday, other],
      onEventDropped: (event, date, index) async {
        droppedIndex = index;
      },
    );

    final holidayRect = tester.getRect(
      find.byKey(const ValueKey('event-drag-holiday-top')),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('event-drag-holiday-other'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(Offset(holidayRect.center.dx, holidayRect.top + 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    // No gap opens above the holiday, so it stays put; the one below opens.
    expect(
      tester.getRect(find.byKey(const ValueKey('event-drag-holiday-top'))).top,
      holidayRect.top,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('event-reorder-gap-1'))).height,
      greaterThan(40),
    );

    await gesture.moveBy(const Offset(0, 1));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(droppedIndex, 1);
  });

  testWidgets('accepted drag stays lifted until the save finishes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final first = _event().copyWith(
      id: 'pending-first',
      startAt: DateTime(2026, 7, 18, 9),
      endAt: DateTime(2026, 7, 18, 10),
    );
    final second = _event().copyWith(
      id: 'pending-second',
      startAt: DateTime(2026, 7, 18, 11),
      endAt: DateTime(2026, 7, 18, 12),
    );
    final saveCompleter = Completer<void>();
    final dragStates = <bool>[];
    final interactionStates = <bool>[];
    await _pumpEventList(
      tester,
      events: [first, second],
      onEventDropped: (event, date, index) => saveCompleter.future,
      onEventDragStateChanged: dragStates.add,
      onEventDragInteractionStateChanged: interactionStates.add,
    );

    final firstDrag = find.byKey(const ValueKey('event-drag-pending-first'));
    final secondDrag = find.byKey(const ValueKey('event-drag-pending-second'));
    final gesture = await tester.startGesture(tester.getCenter(secondDrag));
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(tester.getTopLeft(firstDrag) + const Offset(8, 2));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(dragStates, [true]);
    expect(interactionStates, [true, false]);
    final pendingEntry = find.byKey(
      const ValueKey('event-reorder-entry-pending-second'),
    );
    final entryAligns = tester.widgetList<Align>(
      find.descendant(of: pendingEntry, matching: find.byType(Align)),
    );
    expect(entryAligns.any((align) => align.heightFactor == 0), isTrue);
    expect(
      find.byKey(const ValueKey('event-accepted-preview-pending-second')),
      findsOneWidget,
    );

    saveCompleter.complete();
    await tester.pump();
    await tester.pump();
    expect(dragStates, [true, false]);
    expect(
      find.byKey(const ValueKey('event-accepted-preview-pending-second')),
      findsNothing,
    );
    final settledEntryAligns = tester.widgetList<Align>(
      find.descendant(of: pendingEntry, matching: find.byType(Align)),
    );
    expect(
      settledEntryAligns.any(
        (align) => align.heightFactor != null && align.heightFactor! < 1,
      ),
      isFalse,
    );
    await tester.pumpAndSettle();
  });

  testWidgets('sidebar retains original card across every destination', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final event = _event().copyWith(title: '원본 일정');
    final feedbackSpec = ValueNotifier(
      const CalendarEventDragFeedbackSpec.source(),
    );
    addTearDown(feedbackSpec.dispose);
    await _pumpEventList(
      tester,
      events: [event],
      onEventDropped: (_, _, _) async {},
      dragFeedbackSpecListenable: feedbackSpec,
    );
    final draggable = find.byKey(const ValueKey('event-drag-meeting-event'));
    final originalSize = tester.getSize(draggable);
    final position = tester.getTopLeft(draggable) + const Offset(20, 20);
    final gesture = await tester.startGesture(position);
    await tester.pump(const Duration(milliseconds: 400));
    final feedback = find.byKey(
      const ValueKey('calendar-event-drag-feedback-meeting-event'),
    );
    expect(tester.getSize(feedback), originalSize);
    expect(tester.getTopLeft(feedback), position - const Offset(20, 20));
    for (final style in CalendarEventDragFeedbackStyle.values) {
      feedbackSpec.value = style == CalendarEventDragFeedbackStyle.source
          ? const CalendarEventDragFeedbackSpec.source()
          : CalendarEventDragFeedbackSpec.target(
              style: style,
              width: 132,
              height: 26,
            );
      await tester.pump(const Duration(milliseconds: 220));
      expect(tester.getSize(feedback), originalSize);
      expect(
        find.descendant(of: feedback, matching: find.text(event.title)),
        findsOneWidget,
      );
    }
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(feedback, findsNothing);
    expect(tester.getSize(draggable), originalSize);
    expect(tester.takeException(), isNull);
  });

  test(
    'all-delete label is translated in every supported non-Korean locale',
    () {
      expect(const AppLocalizations(Locale('en')).text('전체 삭제'), 'Delete All');
      expect(const AppLocalizations(Locale('ja')).text('전체 삭제'), 'すべて削除');
      expect(
        const AppLocalizations(
          Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        ).text('전체 삭제'),
        '全部刪除',
      );
    },
  );
}

double _contrast(Color first, Color second) {
  final a = first.computeLuminance() + 0.05;
  final b = second.computeLuminance() + 0.05;
  return a >= b ? a / b : b / a;
}

List<Offset> _insetCorners(Rect rect) => [
  rect.topLeft + const Offset(4, 4),
  rect.topRight + const Offset(-4, 4),
  rect.bottomLeft + const Offset(4, -4),
  rect.bottomRight + const Offset(-4, -4),
];

Future<_SingleEventRepository> _pumpPanel(
  WidgetTester tester, {
  required CalendarEvent event,
  CalendarEventDropCallback? onEventDropped,
  ValueChanged<bool>? onEventDragStateChanged,
  TargetPlatform platform = TargetPlatform.android,
  Brightness brightness = Brightness.light,
  ValueListenable<String?>? requiredUpdate,
  Widget? body,
  CalendarEvent? shown,
  Map<String, Object> initialPreferences = const {},
}) async {
  SharedPreferences.setMockInitialValues(initialPreferences);
  final preferences = await SharedPreferences.getInstance();
  final settingsRepository = SettingsRepository(preferences: preferences);
  final repository = _SingleEventRepository(event)..shown = shown;
  final commandService = EventCommandService(
    repository: repository,
    settingsRepository: settingsRepository,
    notificationService: _NoopNotificationService(),
    syncService: _NoopSyncService(),
    blocked: () => requiredUpdate?.value != null,
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settingsRepository),
        eventRepositoryProvider.overrideWithValue(repository),
        eventCommandServiceProvider.overrideWithValue(commandService),
        if (requiredUpdate != null)
          requiredUpdateVersionProvider.overrideWithValue(requiredUpdate),
      ],
      child: MaterialApp(
        theme: ThemeData(platform: platform, brightness: brightness),
        home: Scaffold(
          body:
              body ??
              EventDetailsPanel(
                date: (shown ?? event).startAt,
                events: [shown ?? event],
                onEventDropped: onEventDropped,
                onEventDragStateChanged: onEventDragStateChanged,
              ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

Future<void> _pumpEventList(
  WidgetTester tester, {
  required List<CalendarEvent> events,
  required CalendarEventDropCallback onEventDropped,
  ValueChanged<bool>? onEventDragStateChanged,
  ValueChanged<bool>? onEventDragInteractionStateChanged,
  ValueListenable<bool>? compactDragFeedbackListenable,
  ValueListenable<CalendarEventDragFeedbackSpec>? dragFeedbackSpecListenable,
}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final settingsRepository = SettingsRepository(preferences: preferences);
  final repository = _MultipleEventRepository(events);
  final commandService = EventCommandService(
    repository: repository,
    settingsRepository: settingsRepository,
    notificationService: _NoopNotificationService(),
    syncService: _NoopSyncService(),
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settingsRepository),
        eventRepositoryProvider.overrideWithValue(repository),
        eventCommandServiceProvider.overrideWithValue(commandService),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: EventDetailsPanel(
            date: events.first.startAt,
            events: events,
            onEventDropped: onEventDropped,
            onEventDragStateChanged: onEventDragStateChanged,
            onEventDragInteractionStateChanged:
                onEventDragInteractionStateChanged,
            compactDragFeedbackListenable: compactDragFeedbackListenable,
            dragFeedbackSpecListenable: dragFeedbackSpecListenable,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

CalendarEvent _event() {
  return CalendarEvent(
    id: 'meeting-event',
    title: '비밀 회의',
    memo: '준비물 확인',
    location: '서울시청',
    url: 'https://example.com/meeting',
    weather: '맑음',
    startAt: DateTime(2026, 7, 17, 10),
    endAt: DateTime(2026, 7, 17, 11),
    allDay: false,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: DateTime(2026, 7, 16),
    updatedAt: DateTime(2026, 7, 16),
  );
}

class _SingleEventRepository implements EventRepository {
  _SingleEventRepository(this.event);

  CalendarEvent event;

  /// Writes the panel or a drop handler actually asked for.
  int writes = 0;

  /// Every event passed to [save] or resolved by an atomic merge, in order.
  final saved = <CalendarEvent>[];

  /// How many of those writes were deletions.
  int deletes = 0;

  /// The expanded occurrence the day queries return instead of the stored row.
  CalendarEvent? shown;

  /// Holds [findById] open to simulate a slow lookup.
  Completer<void>? lookupGate;

  /// Runs right after a save, to simulate an update found at that moment.
  void Function()? afterSave;

  /// Runs where an atomic merge has read its rows and is about to resolve.
  void Function()? beforeResolve;

  /// Rows an atomic merge resolved into a change.
  int resolved = 0;

  @override
  Future<List<CalendarEvent>> allEventsForSync() async => [event];

  @override
  Future<void> clearAll() async {}

  @override
  Future<void> delete(String eventId, {void Function()? beforeWrite}) async {
    await findById(eventId);
    beforeResolve?.call();
    beforeWrite?.call();
    writes++;
    deletes++;
  }

  @override
  Future<List<CalendarEvent>> eventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) async => [shown ?? event];

  @override
  Future<CalendarEvent?> findById(String id) async {
    await lookupGate?.future;
    return id == event.id ? event : null;
  }

  @override
  Future<void> hardDelete(String eventId) async {}

  @override
  Future<void> markSynced(String eventId) async {}

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async {
    writes++;
    beforeResolve?.call();
    final mutations = <EventRestoreMutation>[];
    for (final incoming in remoteEvents) {
      final previous = incoming.id == event.id ? event : null;
      final current = resolve(previous, incoming);
      resolved++;
      saved.add(current);
      if (current.isDeleted && !(previous?.isDeleted ?? true)) deletes++;
      // A plain editor save now resolves against the stored row.
      if (previous != null &&
          !identical(previous, current) &&
          !previous.recurrence.isRepeating) {
        event = current;
        mutations.add(
          EventRestoreMutation(previous: previous, current: current),
        );
      }
    }
    return mutations;
  }

  @override
  Future<List<CalendarEvent>> pendingSyncEvents() async => [event];

  @override
  Future<void> save(CalendarEvent event) async {
    writes++;
    saved.add(event);
    this.event = event;
    afterSave?.call();
  }

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {
    for (final event in events) {
      await save(event);
    }
  }

  @override
  Future<List<CalendarEvent>> search(String query) async => [event];

  @override
  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    await findById(previous.id);
    beforeResolve?.call();
    beforeWrite?.call();
    writes++;
    return const [];
  }

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) => Stream.value([shown ?? event]);
}

class _MultipleEventRepository extends _SingleEventRepository {
  _MultipleEventRepository(this.events) : super(events.first);

  final List<CalendarEvent> events;

  @override
  Future<List<CalendarEvent>> eventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) async => events;

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) => Stream.value(events);
}

class _NoopNotificationService implements NotificationService {
  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {}

  @override
  Future<void> cancelMorningBriefing() async {}

  @override
  Future<void> initialize() async {}

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {}

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}
}

class _RecordingNotifications extends _NoopNotificationService {
  final scheduled = <String>[];

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async => scheduled.add(event.id);
}

class _RecordingSync extends _NoopSyncService {
  final upserts = <String>[];

  @override
  Future<void> queueEventUpsert(CalendarEvent event) async =>
      upserts.add(event.id);
}

class _CountingSettingsSync extends _NoopSyncService {
  int settingsBackups = 0;

  @override
  Future<void> queueSettingsBackup() async => settingsBackups++;
}

class _NoopSyncService implements SyncService {
  @override
  Future<void> queueEventDelete(String eventId) async {}

  @override
  Future<void> queueEventUpsert(CalendarEvent event) async {}

  @override
  Future<void> queueSettingsBackup() async {}

  @override
  Future<void> start() async {}
}
