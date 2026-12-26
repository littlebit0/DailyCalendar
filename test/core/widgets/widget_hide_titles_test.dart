import 'dart:convert';

import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

// #1363: the titles are left out of the data every widget reads.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final locale in ['ko', 'en', 'ja', 'zh']) {
      await initializeDateFormatting(locale);
    }
  });

  final now = DateTime(2026, 12, 25, 9);
  CalendarEvent event(String id, {bool holiday = false}) => CalendarEvent(
    id: id,
    title: holiday ? '성탄절' : '비밀 약속',
    startAt: DateTime(2026, 12, 25, holiday ? 0 : 10),
    endAt: DateTime(2026, 12, holiday ? 26 : 25, holiday ? 0 : 11),
    allDay: holiday,
    category: EventCategory.basic,
    colorValue: 0xff112233,
    showDday: !holiday,
    holiday: holiday,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    deviceId: 'test',
  );
  Map<String, Object?> snapshot(AppLanguage language, {required bool hide}) =>
      CalendarWidgetSnapshotBuilder.build(
        now: now,
        settings: AppSettings(language: language, widgetHideTitles: hide),
        gridStart: DateTime(2026, 11, 29),
        monthEvents: [event('secret'), event('holiday', holiday: true)],
        allEvents: [event('secret')],
      );

  /// The snapshot with the event's title replaced by a mark.
  Object? marked(Object? value, String title) => switch (value) {
    Map() => {
      for (final MapEntry(:key, :value) in value.entries)
        key: key == 'title' && value == title ? '*' : marked(value, title),
    },
    List() => [for (final item in value) marked(item, title)],
    _ => value,
  };

  for (final (language, substitute) in [
    (AppLanguage.korean, '일정'),
    (AppLanguage.english, 'Event'),
    (AppLanguage.japanese, '予定'),
    (AppLanguage.traditionalChinese, '行程'),
  ]) {
    test('only the title of an event changes in ${language.name}', () {
      final shown = snapshot(language, hide: false);
      final hidden = snapshot(language, hide: true);
      expect(jsonEncode(shown), contains('비밀 약속'));
      expect(jsonEncode(hidden), isNot(contains('비밀 약속')));
      // Ids, times, colours, counts and the holiday name are the same.
      expect(marked(hidden, substitute), marked(shown, '비밀 약속'));
    });
  }

  testWidgets('the setting is off until it is turned on, and can be undone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.localesTestValue = const [Locale('ko')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '4.2.0',
      buildNumber: '420',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final repository = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
      secureStorage: _MemorySecureStorage(),
    );
    expect(repository.load().widgetHideTitles, isFalse);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          googleDriveAuthServiceProvider.overrideWithValue(_SilentAuth()),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsPage)),
    );
    final privacy = find.byKey(const ValueKey('privacy-settings-navigation'));
    await tester.ensureVisible(privacy);
    await tester.tap(privacy);
    await tester.pumpAndSettle();
    final toggle = find.text('위젯에서 제목 숨기기');
    await tester.ensureVisible(toggle);
    for (final hidden in [true, false]) {
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(repository.load().widgetHideTitles, hidden);
      // The app redraws the widgets when this state changes.
      expect(container.read(appSettingsProvider).widgetHideTitles, hidden);
    }
  });
}

class _SilentAuth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

class _MemorySecureStorage extends FlutterSecureStorage {
  final _values = <String, String>{};

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _values[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _values.remove(key);
  }
}
