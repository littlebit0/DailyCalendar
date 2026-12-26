import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

Future<SettingsRepository> _mount(
  WidgetTester tester,
  TargetPlatform platform,
  Size size,
) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  SharedPreferences.setMockInitialValues({});
  final settings = SettingsRepository(
    preferences: await SharedPreferences.getInstance(),
  );
  PackageInfo.setMockInitialValues(
    appName: 'Daily',
    packageName: 'daily.test',
    version: '3.5.2',
    buildNumber: '352',
    buildSignature: '',
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        appSettingsProvider.overrideWith((_) => settings.load()),
        eventsInRangeProvider.overrideWith(
          (_, _) => Stream.value(const <CalendarEvent>[]),
        ),
        googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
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
        theme: DailyTheme.light().copyWith(platform: platform),
        home: const MonthCalendarPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return settings;
}

String? _badge(WidgetTester tester) {
  final badge = tester.widget<Badge>(
    find.byKey(const ValueKey('imogi-tab-badge')),
  );
  if (!badge.isLabelVisible) return null;
  return (badge.label! as Text).data;
}

void main() {
  for (final (platform, size) in [
    (TargetPlatform.iOS, const Size(375, 667)),
    (TargetPlatform.android, const Size(393, 852)),
    (TargetPlatform.macOS, const Size(1000, 800)),
  ]) {
    testWidgets('$platform imogi tab adds items and tracks the open badge', (
      tester,
    ) async {
      final settings = await _mount(tester, platform, size);
      expect(_badge(tester), isNull);

      await tester.tap(find.byTooltip('잊모기'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('imogi-primary-title')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('calendar-period-button')),
        findsNothing,
      );

      await tester.enterText(
        find.byKey(const ValueKey('imogi-quick-add')),
        '택배 반품하기',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('택배 반품하기'), findsOneWidget);
      expect(_badge(tester), '1');

      final item = settings.imogiStore.items.single;
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey('imogi-item-${item.id}')),
          matching: find.byType(Checkbox),
        ),
      );
      await tester.pumpAndSettle();
      expect(settings.imogiStore.openCount, 0);
      expect(_badge(tester), isNull);
      expect(find.text('완료한 잊모기 1개'), findsOneWidget);

      // Leaving the tab restores the calendar without listing imogi there.
      final views = find.byType(SegmentedButton<CalendarViewMode>);
      if (views.evaluate().isNotEmpty) {
        await tester.tap(find.descendant(of: views, matching: find.text('월')));
      } else {
        await tester.tap(find.byTooltip('월간'));
      }
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('calendar-period-button')),
        findsOneWidget,
      );
      expect(find.text('택배 반품하기'), findsNothing);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('converting keeps edits made in the imogi editor', (
    tester,
  ) async {
    final settings = await _mount(
      tester,
      TargetPlatform.iOS,
      const Size(393, 852),
    );
    final item = await settings.imogiStore.add('질문');
    await tester.tap(find.byTooltip('잊모기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('질문'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('imogi-edit-title')),
      '교수님께 질문하기',
    );
    await tester.enterText(
      find.byKey(const ValueKey('imogi-edit-note')),
      '과제 범위',
    );
    await tester.tap(find.byKey(const ValueKey('imogi-convert')));
    await tester.pumpAndSettle();
    final stored = settings.imogiStore.items.single;
    expect(stored.id, item.id);
    expect(stored.title, '교수님께 질문하기');
    expect(stored.note, '과제 범위');
    expect(stored.completed, isFalse);
    // The event editor opens prefilled with the edited values.
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.widgetWithText(TextField, '교수님께 질문하기'),
      ),
      findsOneWidget,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a double submit adds the quick-add text once', (tester) async {
    final settings = await _mount(
      tester,
      TargetPlatform.iOS,
      const Size(393, 852),
    );
    await tester.tap(find.byTooltip('잊모기'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('imogi-quick-add')),
      '전화하기',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.tap(find.byKey(const ValueKey('imogi-add')));
    await tester.pumpAndSettle();
    expect(settings.imogiStore.items.map((item) => item.title), ['전화하기']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the editor stays usable on a small screen with large text', (
    tester,
  ) async {
    final settings = await _mount(
      tester,
      TargetPlatform.iOS,
      const Size(320, 480),
    );
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await settings.imogiStore.add('질문');
    await tester.tap(find.byTooltip('잊모기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('질문'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('imogi-edit-note')),
      List.filled(8, '긴 메모 줄').join('\n'),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('imogi-convert')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('imogi-convert')).hitTestable(),
      findsOneWidget,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an empty title keeps the editor open and says why (#1396)', (
    tester,
  ) async {
    final settings = await _mount(
      tester,
      TargetPlatform.iOS,
      const Size(393, 852),
    );
    await settings.imogiStore.add('질문');
    await tester.tap(find.byTooltip('잊모기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('질문'));
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('imogi-edit-title'));
    await tester.enterText(
      find.byKey(const ValueKey('imogi-edit-note')),
      '고친 메모',
    );
    for (final button in [
      find.text('저장'),
      find.byKey(const ValueKey('imogi-convert')),
    ]) {
      await tester.enterText(title, '질문');
      await tester.enterText(title, '  ');
      await tester.pump();
      expect(find.text('제목을 입력해 주세요.'), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('제목을 입력해 주세요.'), findsOneWidget);
      expect(find.text('고친 메모'), findsOneWidget);
      expect(settings.imogiStore.items.single.note, isNull);
    }
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(settings.imogiStore.items, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });
}
