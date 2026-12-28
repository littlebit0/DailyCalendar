import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/assistant/presentation/assistant_page.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

const _dot = ValueKey('assistant-unread-dot');

void main() {
  var now = DateTime(2026, 6, 1, 7);
  setUp(() => now = DateTime(2026, 6, 1, 7));

  Future<CalendarPageHarness> pump(
    WidgetTester tester, {
    bool available = true,
    bool ai = true,
    bool dark = false,
    Size size = const Size(390, 844),
    double textScale = 1,
    TargetPlatform platform = TargetPlatform.iOS,
  }) async {
    final harness = await CalendarPageHarness.pump(
      tester,
      events: const [],
      size: size,
      platform: platform,
      date: DateTime(2026, 6, 17),
      now: () => now,
      digestAvailable: available,
      dark: dark,
      textScale: textScale,
      configure: (settings) => settings.copyWith(
        aiDigestEnabled: ai,
        morningBriefingEnabled: true,
        language: AppLanguage.korean,
      ),
    );
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    return harness;
  }

  Future<void> receive(CalendarPageHarness harness, {int days = 16}) async {
    await harness.settings.briefingInbox.replacePending([
      for (var day = 1; day <= days; day++)
        (
          id: day,
          at: DateTime(2026, 6, day, 8),
          text: '$day일 정리예요. 13:00부터 17:00까지 운영체제 수업이 있어요.',
        ),
    ]);
    now = DateTime(2026, 6, days, 12);
  }

  testWidgets('the icon has a dot until the newest message was opened', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final harness = await pump(tester);
    expect(find.byKey(_dot), findsNothing);
    await receive(harness);
    await harness.settings.briefingInbox.replacePending(const []);
    await tester.pumpAndSettle();
    expect(find.byKey(_dot), findsOneWidget);

    await tester.tap(find.byTooltip('AI'));
    await tester.pumpAndSettle();
    expect(find.textContaining('16일 정리').hitTestable(), findsOneWidget);
    expect(find.text('2026년 6월 16일 화요일').hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(find.textContaining('15일 정리')).dy,
      lessThan(tester.getTopLeft(find.textContaining('16일 정리')).dy),
    );
    expect(find.bySemanticsLabel(RegExp('16일 정리.*\n.*8:00')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byTooltip('캘린더'));
    await tester.pumpAndSettle();
    expect(find.byKey(_dot), findsNothing);
    semantics.dispose();
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a tapped notification opens at its message', (tester) async {
    final harness = await pump(tester);
    await receive(harness);
    final inbox = harness.settings.briefingInbox;
    inbox.tapped.value = (id: 2, at: DateTime(2026, 6, 2, 8));
    await tester.pumpAndSettle();
    expect(find.textContaining('2일 정리').hitTestable(), findsWidgets);
    expect(find.textContaining('16일 정리').hitTestable(), findsNothing);
    expect(inbox.tapped.value, isNull);

    // Another tap moves to its message.
    inbox.tapped.value = (id: 16, at: DateTime(2026, 6, 16, 8));
    await tester.pumpAndSettle();
    expect(find.textContaining('16일 정리').hitTestable(), findsOneWidget);
    expect(find.byType(AssistantView, skipOffstage: false), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a wide window opens it beside the side bar', (tester) async {
    final semantics = tester.ensureSemantics();
    final harness = await pump(
      tester,
      size: const Size(1000, 752),
      platform: TargetPlatform.macOS,
    );
    final item = find.byKey(const ValueKey('side-bar-assistant'));
    expect(find.byType(AssistantButton), findsNothing);
    expect(
      tester.getTopLeft(item).dy,
      tester.getBottomLeft(find.byKey(const ValueKey('side-bar-imogi'))).dy,
    );
    expect(find.byTooltip('AI'), findsOneWidget);
    expect(find.byKey(_dot), findsNothing);
    await receive(harness);
    await harness.settings.briefingInbox.replacePending(const []);
    await tester.pumpAndSettle();
    expect(find.descendant(of: item, matching: find.byKey(_dot)), findsOne);
    expect(
      find.semantics.byPredicate(
        (node) => node.label == 'AI' && node.value == '안 읽은 정리 있음',
      ),
      findsOne,
    );

    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(find.textContaining('16일 정리').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('assistant-primary-title')), findsOne);
    expect(find.byKey(const ValueKey('calendar-side-bar')), findsOne);
    expect(find.byKey(_dot), findsNothing);

    // A tapped notification closes what covers the calendar.
    openSettingsPage(tester.element(item));
    await tester.pumpAndSettle();
    harness.settings.briefingInbox.tapped.value = (
      id: 2,
      at: DateTime(2026, 6, 2, 8),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.textContaining('16일 정리').hitTestable(), findsNothing);

    // A narrower window keeps it, and its views lead back to the calendar.
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.byType(AssistantView), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1000, 752);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('side-bar-month')));
    await tester.pumpAndSettle();
    expect(find.byType(AssistantView), findsNothing);
    semantics.dispose();
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('what arrives behind another page or app stays unread', (
    tester,
  ) async {
    final harness = await pump(tester);
    final inbox = harness.settings.briefingInbox;
    await inbox.replacePending([
      for (final day in [2, 3])
        (id: day, at: DateTime(2026, 6, day, 8), text: '$day일 정리'),
    ]);
    await tester.tap(find.byTooltip('AI'));
    await tester.pumpAndSettle();
    openSettingsPage(tester.element(find.byType(AssistantView)));
    await tester.pumpAndSettle();
    now = DateTime(2026, 6, 2, 9);
    await tester.pump(const Duration(days: 2));
    expect(inbox.hasUnread, isTrue);
    Navigator.of(tester.element(find.byType(SettingsPage))).pop();
    await tester.pumpAndSettle();
    expect(inbox.hasUnread, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    now = DateTime(2026, 6, 3, 9);
    await tester.pump(const Duration(days: 2));
    expect(inbox.hasUnread, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(inbox.hasUnread, isFalse);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('morning and evening at one time open their own', (tester) async {
    final harness = await pump(tester);
    final inbox = harness.settings.briefingInbox;
    final at = DateTime(2026, 6, 2, 8);
    await inbox.replacePending([
      (id: 1, at: at, text: '아침 ${'긴 문장이에요.\n' * 40}'),
      (id: 2, at: at, text: '저녁 ${'긴 문장이에요.\n' * 40}'),
    ]);
    now = DateTime(2026, 6, 2, 9);
    double top(String text) => tester.getTopLeft(find.textContaining(text)).dy;
    inbox.tapped.value = (id: 1, at: at);
    await tester.pumpAndSettle();
    final morning = top('아침');
    inbox.tapped.value = (id: 2, at: at);
    await tester.pumpAndSettle();
    expect(top('아침'), lessThan(morning));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('without messages it says when the next one comes', (
    tester,
  ) async {
    final harness = await pump(tester, ai: false);
    await harness.settings.briefingInbox.replacePending([
      (id: 2, at: DateTime(2026, 6, 2, 8), text: '정리'),
    ]);
    await tester.tap(find.byTooltip('AI'));
    await tester.pumpAndSettle();
    expect(find.textContaining('다음 정리는 6월 2일 화요일'), findsOneWidget);
    await tester.tap(find.text('알림 설정 열기'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('AI 일정 정리'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a narrow desktop window has it above the calendar', (
    tester,
  ) async {
    final harness = await pump(
      tester,
      size: const Size(680, 800),
      platform: TargetPlatform.windows,
    );
    await receive(harness);
    await harness.settings.briefingInbox.replacePending(const []);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Daily 비서, 안 읽은 정리 있음'));
    await tester.pumpAndSettle();
    expect(find.textContaining('16일 정리').hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('design-view-week')));
    await tester.pumpAndSettle();
    expect(find.byType(AssistantView), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  for (final dark in [false, true]) {
    testWidgets('narrow, large text, dark: $dark', (tester) async {
      final harness = await pump(
        tester,
        ai: false,
        dark: dark,
        size: const Size(320, 568),
        textScale: 1.3,
      );
      await receive(harness);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('AI'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('16일 정리').hitTestable(), findsOneWidget);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await CalendarPageHarness.dispose(tester);
    });
  }

  for (final size in const [Size(390, 844), Size(1000, 752)]) {
    testWidgets('a build without a server has no icon, $size', (tester) async {
      await pump(tester, available: false, size: size);
      expect(find.byTooltip('AI'), findsNothing);
      await CalendarPageHarness.dispose(tester);
    });
  }
}
