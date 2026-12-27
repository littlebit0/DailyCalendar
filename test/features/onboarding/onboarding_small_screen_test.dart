import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/analytics/product_analytics.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/features/onboarding/presentation/analytics_consent_page.dart';
import 'package:daily/features/onboarding/presentation/welcome_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _locales = [
  Locale('ko'),
  Locale('en'),
  Locale('ja'),
  Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
];

/// Screens the issue lists, with the safe area a phone has in that direction.
const _screens = [
  (Size(844, 390), FakeViewPadding(left: 47, right: 47, bottom: 21)),
  (Size(667, 375), FakeViewPadding.zero),
  (Size(375, 667), FakeViewPadding(top: 20)),
  (Size(360, 640), FakeViewPadding(top: 24)),
  (Size(390, 844), FakeViewPadding(top: 47, bottom: 34)),
];

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required Widget page,
    required Size size,
    required FakeViewPadding padding,
    required Locale locale,
    required double scale,
    DailyDesign design = DailyDesign.classic,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = padding
      ..viewPadding = padding;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(preferences: preferences),
          ),
          productAnalyticsProvider.overrideWithValue(NoopProductAnalytics()),
        ],
        child: MaterialApp(
          key: UniqueKey(),
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: design == DailyDesign.classic
              ? null
              : DailyTheme.light(design),
          home: page,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final (design, (size, padding)) in [
    for (final design in DailyDesign.values)
      for (final screen in _screens) (design, screen),
  ]) {
    testWidgets('the analytics notice can be read and answered at '
        '${size.width}x${size.height} in ${design.name}', (tester) async {
      for (final locale in _locales) {
        for (final scale in [0.8, 1.3]) {
          final reason = '$locale $scale';
          await pump(
            tester,
            page: AnalyticsConsentPage(
              step: 0,
              stepCount: 1,
              onCompleted: () {},
            ),
            size: size,
            padding: padding,
            locale: locale,
            scale: scale,
            design: design,
          );
          expect(tester.takeException(), isNull, reason: reason);
          final frame = tester.widget<DailyOnboardingFrame>(
            find.byType(DailyOnboardingFrame),
          );
          for (final label in [frame.primaryLabel, frame.secondaryLabel!]) {
            expect(
              find.text(label).hitTestable(),
              findsOneWidget,
              reason: reason,
            );
          }

          final scrollable = find.byType(Scrollable).first;
          final position = tester.state<ScrollableState>(scrollable).position;
          expect(
            find.text(frame.title).hitTestable(at: Alignment.topLeft),
            findsOneWidget,
            reason: reason,
          );
          position.jumpTo(position.maxScrollExtent);
          await tester.pump();
          final notice = tester.getRect(find.byType(DailyInfoCallout));
          final viewport = tester.getRect(scrollable);
          expect(
            notice.bottom,
            lessThanOrEqualTo(viewport.bottom + 0.01),
            reason: reason,
          );
        }
      }
    });
  }

  for (final design in DailyDesign.values) {
    testWidgets(
      'every welcome step fits a phone in landscape in ${design.name}',
      (tester) async {
        final (size, padding) = _screens.first;
        await pump(
          tester,
          page: const WelcomePage(),
          size: size,
          padding: padding,
          locale: const Locale('ko'),
          scale: 1.3,
          design: design,
        );
        for (var step = 0; step < 8; step += 1) {
          expect(tester.takeException(), isNull, reason: 'step $step');
          final frame = tester.widget<DailyOnboardingFrame>(
            find.byType(DailyOnboardingFrame),
          );
          expect(find.text(frame.primaryLabel).hitTestable(), findsOneWidget);
          final next = frame.secondaryLabel ?? frame.primaryLabel;
          expect(find.text(next).hitTestable(), findsOneWidget);
          if (frame.primaryLabel == '계정 없이 시작') return;
          await tester.tap(find.text(next));
          await tester.pumpAndSettle();
        }
        fail('The account step was not reached');
      },
    );
  }

  testWidgets('a normal portrait screen keeps the consent layout', (
    tester,
  ) async {
    await pump(
      tester,
      page: AnalyticsConsentPage(step: 0, stepCount: 1, onCompleted: () {}),
      size: const Size(390, 844),
      padding: const FakeViewPadding(top: 47, bottom: 34),
      locale: const Locale('ko'),
      scale: 0.8,
    );
    final scrollable = find.byType(Scrollable).first;
    expect(
      tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
      0,
    );
    final cards = tester.getRect(find.byType(DailyFeatureCard).first);
    expect(cards.height, 150);
    // Centered between the description and the buttons, as before.
    final frame = tester.widget<DailyOnboardingFrame>(
      find.byType(DailyOnboardingFrame),
    );
    final above =
        cards.top - tester.getRect(find.text(frame.description)).bottom - 20;
    final below =
        tester.getRect(scrollable).bottom -
        tester.getRect(find.byType(DailyInfoCallout)).bottom;
    expect(above, moreOrLessEquals(below, epsilon: 0.5));
  });
}
