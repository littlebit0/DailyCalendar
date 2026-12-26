import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/weather/weather_controller.dart';
import 'package:daily/core/weather/weather_store.dart';
import 'package:daily/features/settings/presentation/weather_settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/weather_test.dart' as fixture;

// A setting that could not be saved must say so while weather is off (#1462).
void main() {
  testWidgets('a failed switch-on or region choice explains itself', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = fixture.FailingWeatherStore(
      await SharedPreferences.getInstance(),
    )..fail = true;
    final controller = WeatherController(
      store: store,
      service: fixture.TestWeatherService(),
      location: fixture.TestWeatherLocation(),
      clock: () => fixture.weatherClock,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [weatherControllerProvider.overrideWithValue(controller)],
        child: const MaterialApp(
          locale: Locale('ko'),
          supportedLocales: [Locale('ko')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: WeatherSettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final notice = find.text('날씨 설정을 저장하지 못했어요.');
    expect(notice, findsNothing);

    await tester.tap(find.byKey(const ValueKey('weather-enabled')));
    await tester.pumpAndSettle();
    expect(controller.settings.enabled, isFalse);
    expect(notice, findsOneWidget);

    store.fail = false;
    await controller.configure(const WeatherSettings());
    await tester.pumpAndSettle();
    expect(notice, findsNothing);

    store.fail = true;
    await controller.configure(
      controller.settings.copyWith(regionId: fixture.busan.id),
    );
    await tester.pumpAndSettle();
    expect(controller.settings.regionId, isNull);
    expect(notice, findsOneWidget);
  });
}
