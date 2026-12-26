import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/settings/presentation/siri_activity_log_page.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('daily/siri_logs');

  setUpAll(() => initializeDateFormatting('en'));

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('shows Siri activity grouped by execution date', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'listLogs') return null;
          return <Object?>[
            <String, Object?>{
              'occurredAt': DateTime(2026, 8, 13, 9, 30).millisecondsSinceEpoch,
              'action': 'add',
              'summary': '회의',
              'result': 'completed',
              'success': true,
              'details': <String, String>{
                'title': '회의',
                'startAtMillis': DateTime(
                  2026,
                  8,
                  13,
                  9,
                ).millisecondsSinceEpoch.toString(),
                'endAtMillis': DateTime(
                  2026,
                  8,
                  13,
                  11,
                ).millisecondsSinceEpoch.toString(),
                'allDay': 'false',
                'location': '회의실',
                'memo': '자료 준비',
              },
            },
            <String, Object?>{
              'occurredAt': DateTime(2026, 8, 12, 18).millisecondsSinceEpoch,
              'action': 'search',
              'summary': '병원',
              'result': 'databaseUnavailable',
              'success': false,
            },
          ];
        });

    await tester.pumpWidget(await _testApp(use24HourTime: false));
    await tester.pumpAndSettle();

    expect(find.text('9:30\u{202f}AM'), findsOneWidget);
    expect(find.text('회의'), findsOneWidget);
    expect(find.text('병원'), findsOneWidget);
    expect(find.textContaining('Success'), findsOneWidget);
    expect(find.textContaining('Failed'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    void expectUnder(String date, String shown, String hidden) {
      final section = find.ancestor(
        of: find.text(date),
        matching: find.byType(DailyGroupedSection),
      );
      expect(section, findsOneWidget);
      Finder record(String title) =>
          find.descendant(of: section, matching: find.text(title));
      expect(record(shown), findsOneWidget);
      expect(record(hidden), findsNothing);
    }

    expectUnder('August 13, 2026', '회의', '병원');
    expectUnder('August 12, 2026', '병원', '회의');

    await tester.tap(find.text('회의'));
    await tester.pumpAndSettle();

    expect(find.text('Siri Action Details'), findsOneWidget);
    expect(find.textContaining('9:00\u{202f}AM'), findsOneWidget);
    expect(find.text('Location'), findsOneWidget);
    expect(find.text('회의실'), findsOneWidget);
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('자료 준비'), findsOneWidget);

    // Another device changes the format while the log and its details are open.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SiriActivityLogPage)),
    );
    final settings = container.read(appSettingsProvider.notifier);
    settings.state = settings.state.copyWith(use24HourTime: true);
    await tester.pump();
    expect(find.text('09:30'), findsOneWidget);
    expect(find.textContaining('09:00'), findsOneWidget);
    expect(find.textContaining('\u{202f}AM'), findsNothing);
  });

  testWidgets('clears all Siri activity after confirmation', (tester) async {
    var cleared = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'listLogs') {
            return <Object?>[
              <String, Object?>{
                'occurredAt': DateTime(2026, 8, 13).millisecondsSinceEpoch,
                'action': 'open',
                'summary': 'Daily calendar',
                'result': 'completed',
                'success': true,
              },
            ];
          }
          if (call.method == 'clearLogs') cleared = true;
          return null;
        });

    await tester.pumpWidget(await _testApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear all activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(cleared, isTrue);
    expect(find.text('No Siri activity yet.'), findsOneWidget);
  });

  testWidgets('a failed read is not shown as an empty log (#1415)', (
    tester,
  ) async {
    var failing = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (failing) throw PlatformException(code: 'siri_log_read_failed');
          return <Object?>[];
        });
    await tester.pumpWidget(await _testApp());
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t load Siri activity.'), findsOneWidget);
    expect(find.text('No Siri activity yet.'), findsNothing);

    failing = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t load Siri activity.'), findsNothing);
    expect(find.text('No Siri activity yet.'), findsOneWidget);
  });

  testWidgets('a failed clear is reported and keeps the list (#1415)', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'clearLogs') {
            throw PlatformException(code: 'siri_log_clear_failed');
          }
          return <Object?>[
            <String, Object?>{
              'occurredAt': DateTime(2026, 8, 13).millisecondsSinceEpoch,
              'action': 'open',
              'summary': 'Daily calendar',
              'result': 'completed',
              'success': true,
            },
          ];
        });
    await tester.pumpWidget(await _testApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear all activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(
      find.text('Couldn’t clear Siri activity. Please try again.'),
      findsOneWidget,
    );
    expect(find.text('Daily calendar'), findsOneWidget);
  });
}

Future<Widget> _testApp({bool use24HourTime = true}) async {
  SharedPreferences.setMockInitialValues({'use24HourTime': use24HourTime});
  final settings = SettingsRepository(
    preferences: await SharedPreferences.getInstance(),
  );
  return ProviderScope(
    overrides: [settingsRepositoryProvider.overrideWithValue(settings)],
    child: const MaterialApp(
      locale: Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: [AppLocalizations.delegate],
      home: SiriActivityLogPage(),
    ),
  );
}
