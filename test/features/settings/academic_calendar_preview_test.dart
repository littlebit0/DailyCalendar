import 'dart:async';
import 'dart:convert';

import 'package:daily/core/academic/academic_calendar_service.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/academic/academic_source.dart';
import 'package:daily/core/academic/academic_source_registry.dart';
import 'package:daily/core/academic/academic_strings.dart';
import 'package:daily/core/academic/academic_store.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/features/settings/presentation/academic_calendar_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _smu = AcademicProfile(
  universityId: 'institution:academyinfo:0000117',
  universityName: '상명대학교',
  schoolKind: 'fourYear',
);
const _jnu = AcademicProfile(
  universityId: 'institution:academyinfo:0000023',
  universityName: '전남대학교',
  schoolKind: 'fourYear',
);

class _Source implements AcademicSource {
  _Source(this.id, this.name);
  @override
  final String id;
  @override
  final String name;
  @override
  Uri get website => Uri.parse('https://example.invalid/$id');
  Completer<List<AcademicEvent>>? pending;
  List<AcademicEvent> get events => [
    AcademicEvent(
      sourceId: '$id-event',
      title: '$name 일정',
      start: DateTime(2026, 9, 1),
      end: DateTime(2026, 9, 2),
      url: website.toString(),
    ),
  ];
  @override
  Future<List<AcademicEvent>> fetch(int year) async =>
      pending == null ? events : pending!.future;
  @override
  void close() {}
}

/// Keeps source completion and import calls observable at the UI boundary.
class _CalendarService extends ChangeNotifier
    implements AcademicCalendarService {
  _CalendarService(this.sources);
  @override
  final List<AcademicSource> sources;
  final importedSources = <String>[];
  @override
  bool busy = false;
  @override
  bool unavailable = false;
  @override
  AcademicResult? result;
  Map<String, AcademicSubscription> retained = {};
  @override
  bool canManage(String universityId) =>
      retained[universityId]?.owner != 'other@example.com';
  @override
  Map<String, AcademicSubscription> get subscriptions => retained;
  @override
  Set<String> excludedSourceIds(
    String universityId,
    List<AcademicEvent> events,
  ) => const {};
  @override
  Future<AcademicPreview> preview(AcademicSource source, int year) async {
    busy = true;
    notifyListeners();
    try {
      return AcademicPreview(
        source,
        year,
        await source.fetch(year),
        0,
        null,
        supplementMissing,
      );
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  @override
  Future<void> importSelection(
    AcademicPreview preview,
    Set<String> selected, {
    int? colorValue,
  }) async {
    importedSources.add(preview.source.id);
  }

  /// Fails like a storage or database error part-way through removal.
  bool failRemoval = false;
  bool supplementMissing = false;
  int removals = 0;
  @override
  Future<void> removeImported(String universityId) async {
    removals++;
    if (failRemoval) {
      unavailable = true;
      notifyListeners();
      throw StateError('removal write failed');
    }
  }

  void notifyForTest() => notifyListeners();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late SettingsRepository settings;
  late ProviderContainer container;
  late _Source smu;
  late _Source jnu;
  late _CalendarService service;
  late ValueNotifier<String?> updateVersion;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'academicProfile.v1': jsonEncode(_smu.toJson()),
      'academicProfile.owner.v1': 'first@example.com',
      'dailyAccount': jsonEncode({
        'id': 'daily-account',
        'googleAccount': {'email': 'first@example.com'},
      }),
    });
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    smu = _Source('smu', '상명대학교');
    jnu = _Source('jnu', '전남대학교');
    service = _CalendarService([smu, jnu]);
    updateVersion = ValueNotifier<String?>(null);
    container = ProviderContainer(
      overrides: [
        requiredUpdateVersionProvider.overrideWithValue(updateVersion),
        settingsRepositoryProvider.overrideWithValue(settings),
        academicCalendarServiceProvider.overrideWithValue(service),
        academicSourceRegistrationsProvider.overrideWithValue([
          AcademicSourceRegistration(
            id: 'smu',
            institutionId: 'academyinfo:0000117',
            campusIds: const {'academyinfo:0000117'},
            create: () => smu,
          ),
          AcademicSourceRegistration(
            id: 'jnu',
            institutionId: 'academyinfo:0000023',
            campusIds: const {'academyinfo:0000023'},
            create: () => jnu,
          ),
        ]),
      ],
    );
  });

  tearDown(() {
    container.dispose();
    service.dispose();
  });

  Future<void> mount(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          locale: Locale('ko'),
          supportedLocales: [Locale('ko')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: AcademicCalendarPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> changeProfile(
    WidgetTester tester,
    AcademicProfile profile,
  ) async {
    await tester.runAsync(() async {
      final previous = settings.load();
      await settings.save(
        previous.copyWith(academicProfile: profile),
        changedFrom: previous,
      );
    });
    container.read(appSettingsProvider.notifier).state = settings.load();
  }

  testWidgets('a release found while the screen is open replaces it', (
    tester,
  ) async {
    service.retained = {
      'smu': AcademicSubscription(universityId: 'smu', year: 2026),
    };
    await mount(tester);
    expect(find.text('상명대학교 · 2026'), findsOneWidget);
    expect(find.byIcon(Icons.refresh), findsOneWidget);

    updateVersion.value = '4.1.0';
    await tester.pumpAndSettle();
    expect(find.text('업데이트가 필요해요'), findsOneWidget);
    expect(find.text('상명대학교 · 2026'), findsNothing);
    expect(find.byIcon(Icons.refresh), findsNothing);

    updateVersion.value = null;
    await tester.pumpAndSettle();
    expect(find.text('상명대학교 · 2026'), findsOneWidget);
  });

  testWidgets(
    'retained subscription without a registered adapter renders without refresh',
    (tester) async {
      service.retained = {
        'smu': AcademicSubscription(universityId: 'smu', year: 2026),
        'retired': AcademicSubscription(universityId: 'retired', year: 2026),
      };
      await mount(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('상명대학교 · 2026'), findsOneWidget);
      expect(find.text('retired · 2026'), findsOneWidget);
      // Only the registered adapter can be refreshed.
      expect(find.byIcon(Icons.refresh), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
    },
  );

  testWidgets('another account subscription is not listed for management', (
    tester,
  ) async {
    service.retained = {
      'smu': AcademicSubscription(
        universityId: 'smu',
        year: 2026,
        owner: 'other@example.com',
      ),
    };
    await mount(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('상명대학교 · 2026'), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });

  testWidgets(
    'saved subscriptions stay manageable when the school has no adapter',
    (tester) async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          academicCalendarServiceProvider.overrideWithValue(service),
          academicSourceRegistrationsProvider.overrideWithValue(const []),
        ],
      );
      service.retained = {
        'retired': AcademicSubscription(universityId: 'retired', year: 2026),
      };
      await mount(tester);
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('academic-source-missing')),
        findsOneWidget,
      );
      expect(find.text('retired · 2026'), findsOneWidget);
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
      expect(find.byKey(const ValueKey('academic-preview')), findsNothing);
    },
  );

  testWidgets('a release found while removal is confirmed removes nothing', (
    tester,
  ) async {
    service.retained = {
      'smu': AcademicSubscription(universityId: 'smu', year: 2026),
    };
    await mount(tester);
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    updateVersion.value = '4.1.0';
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, '가져온 일정 제거').last);
    await tester.pumpAndSettle();
    expect(service.removals, 0);
    expect(find.text('업데이트가 필요해요'), findsWidgets);
  });

  testWidgets('removal warns that removed events never come back', (
    tester,
  ) async {
    service.retained = {
      'smu': AcademicSubscription(universityId: 'smu', year: 2026),
    };
    await mount(tester);
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.textContaining('다시 가져오거나 연결해도 돌아오지 않아요'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '가져온 일정 제거').last);
    await tester.pumpAndSettle();
    expect(service.removals, 1);
    expect(find.byKey(const ValueKey('academic-removed')), findsOneWidget);
    expect(
      find.text('가져온 일정을 지웠어요. 다시 가져오거나 다시 연결해도 돌아오지 않아요.'),
      findsOneWidget,
    );
  });

  testWidgets('failed removal shows no removal result', (tester) async {
    service
      ..retained = {
        'smu': AcademicSubscription(universityId: 'smu', year: 2026),
      }
      ..failRemoval = true;
    await mount(tester);
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '가져온 일정 제거').last);
    await tester.pumpAndSettle();
    expect(service.removals, 1);
    expect(find.byKey(const ValueKey('academic-removed')), findsNothing);
  });

  testWidgets('removal permanence copy exists in every supported locale', (
    tester,
  ) async {
    final seen = <String>{};
    for (final locale in AppLocalizations.supportedLocales) {
      late String confirm;
      late String removed;
      await tester.pumpWidget(
        Localizations(
          locale: locale,
          delegates: const [DefaultWidgetsLocalizations.delegate],
          child: Builder(
            builder: (context) {
              confirm = academicText(context, AcademicText.removeConfirm);
              removed = academicText(context, AcademicText.removed);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(confirm, isNotEmpty, reason: '$locale');
      expect(removed, isNotEmpty, reason: '$locale');
      expect(seen.add(removed), isTrue, reason: '$locale reuses another text');
    }
  });

  testWidgets('failed removal without an adapter shows the failure', (
    tester,
  ) async {
    container.dispose();
    container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        academicCalendarServiceProvider.overrideWithValue(service),
        academicSourceRegistrationsProvider.overrideWithValue(const []),
      ],
    );
    service
      ..retained = {
        'retired': AcademicSubscription(universityId: 'retired', year: 2026),
      }
      ..failRemoval = true;
    await mount(tester);
    expect(
      find.byKey(const ValueKey('academic-operation-failed')),
      findsNothing,
    );
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '가져온 일정 제거').last);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('academic-operation-failed')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'restored school change discards old preview and its captured import action',
    (tester) async {
      await mount(tester);
      await tester.tap(find.byKey(const ValueKey('academic-preview')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('academic-event-smu-event')),
        findsOneWidget,
      );
      final oldImport = tester
          .widget<DailyPrimaryButton>(
            find.byKey(const ValueKey('academic-import')),
          )
          .onPressed!;
      await changeProfile(tester, _jnu);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('academic-event-smu-event')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('academic-import')), findsNothing);
      oldImport();
      await tester.pumpAndSettle();
      expect(service.importedSources, isEmpty);
      await tester.tap(find.byKey(const ValueKey('academic-preview')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('academic-event-jnu-event')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('academic-import')));
      await tester.pumpAndSettle();
      expect(service.importedSources, ['jnu']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late preview is discarded even if profile switches away and back during fetch',
    (tester) async {
      smu.pending = Completer<List<AcademicEvent>>();
      await mount(tester);
      await tester.tap(find.byKey(const ValueKey('academic-preview')));
      await tester.pump();
      await changeProfile(tester, _jnu);
      await tester.pump();
      await changeProfile(tester, _smu);
      await tester.pump();
      smu.pending!.complete(smu.events);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('academic-event-smu-event')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('academic-import')), findsNothing);
      expect(service.importedSources, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  for (final duringFetch in [false, true]) {
    testWidgets(
      'account switch ${duringFetch ? 'during fetch' : 'after preview'} prevents importing previous account preview',
      (tester) async {
        if (duringFetch) smu.pending = Completer<List<AcademicEvent>>();
        await mount(tester);
        await tester.tap(find.byKey(const ValueKey('academic-preview')));
        if (duringFetch) {
          await tester.pump();
        } else {
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('academic-import')), findsOneWidget);
        }
        await tester.runAsync(
          () => settings.saveGoogleAccount(
            const GoogleAccount(email: 'second@example.com'),
          ),
        );
        // Both accounts may attend the same school; source equality is insufficient.
        await changeProfile(tester, _smu);
        if (duringFetch) smu.pending!.complete(smu.events);
        service.notifyForTest();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('academic-event-smu-event')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('academic-import')), findsNothing);
        expect(service.importedSources, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('new session for the same account rejects a late preview', (
    tester,
  ) async {
    smu.pending = Completer<List<AcademicEvent>>();
    await mount(tester);
    await tester.tap(find.byKey(const ValueKey('academic-preview')));
    await tester.pump();
    // Logout/session reset increments this even if the same account returns.
    settings.academicStore.invalidate();
    smu.pending!.complete(smu.events);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('academic-event-smu-event')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('academic-import')), findsNothing);
    expect(service.importedSources, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a preview and a result say that a supplement is missing', (
    tester,
  ) async {
    const message =
        '따로 공지되는 일부 일정(계절학기 등)을 읽지 못했어요. '
        '이미 가져온 일정은 그대로예요. 나중에 다시 업데이트해 주세요.';
    await mount(tester);
    await tester.tap(find.byKey(const ValueKey('academic-preview')));
    await tester.pumpAndSettle();
    expect(find.text(message), findsNothing);

    service.supplementMissing = true;
    await tester.tap(find.byKey(const ValueKey('academic-preview')));
    await tester.pumpAndSettle();
    expect(find.text(message), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('academic-import')));
    service.result = const AcademicResult(supplementMissing: true);
    await tester.pumpAndSettle();
    expect(find.text(message), findsOneWidget);
  });
}
