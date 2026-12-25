import 'package:daily/core/weather/kma_weather_service.dart';
import 'package:daily/core/weather/weather_controller.dart';
import 'package:daily/core/weather/weather_forecast.dart';
import 'package:daily/core/weather/weather_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../weather_test.dart'
    show TestWeatherService, busan, seoul, weatherClock;

class _Location implements WeatherLocation {
  Object? failure;
  ({double latitude, double longitude})? point = (
    latitude: seoul.latitude,
    longitude: seoul.longitude,
  );
  final asked = <bool>[];
  @override
  Future<({double latitude, double longitude})?> current({
    required bool requestPermission,
  }) async {
    asked.add(requestPermission);
    if (failure case final failure?) throw failure;
    return point;
  }
}

// One failed location lookup must not lose or move the forecast (#1438).
void main() {
  late _Location location;
  late TestWeatherService service;
  late DateTime now;

  Future<WeatherController> start({String? regionId}) async {
    SharedPreferences.setMockInitialValues({});
    final store = WeatherStore(await SharedPreferences.getInstance());
    await store.save(
      WeatherSettings(
        enabled: true,
        automaticLocation: true,
        regionId: regionId,
      ),
    );
    location = _Location();
    service = TestWeatherService();
    now = weatherClock;
    final controller = WeatherController(
      store: store,
      service: service,
      location: location,
      clock: () => now,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  for (final chosen in [null, busan.id]) {
    test('keeps the forecast and retries soon (region: $chosen)', () async {
      final controller = await start(regionId: chosen);
      await controller.refresh();
      expect(controller.region?.id, seoul.id);
      final before = controller.forecast;

      now = now.add(const Duration(hours: 1));
      location.failure = StateError('timed out');
      await controller.refresh();
      expect(controller.region?.id, seoul.id);
      expect(controller.forecast, same(before));
      expect(controller.usingManualFallback, isFalse);
      expect(controller.status, WeatherStatus.ready);
      final delay = controller.nextRefreshDelay();
      expect(delay, greaterThanOrEqualTo(WeatherController.retryInterval));
      expect(delay, lessThanOrEqualTo(WeatherController.retryInterval * 1.2));
      expect(service.requests, 1);

      location.failure = null;
      await controller.refresh();
      expect(
        controller.nextRefreshDelay(),
        greaterThan(WeatherController.retryInterval * 1.2),
      );
      expect(location.asked, everyElement(isFalse));
    });
  }

  test('an outdated forecast is not kept', () async {
    final controller = await start();
    await controller.refresh();
    now = now.add(const Duration(days: 2));
    location.failure = StateError('timed out');
    service.answer = (_) async => throw StateError('offline');
    await controller.refresh();
    expect(controller.forecast, isNull);
  });

  test('a first lookup that fails is retried soon', () async {
    final controller = await start();
    location.failure = StateError('timed out');
    await controller.refresh();
    expect(controller.status, WeatherStatus.locationUnavailable);
    expect(
      controller.nextRefreshDelay(),
      lessThanOrEqualTo(WeatherController.retryInterval * 1.2),
    );
  });

  test('a denied permission clears the forecast and waits as before', () async {
    final controller = await start();
    await controller.refresh();
    location.point = null;
    await controller.refresh();
    expect(controller.status, WeatherStatus.locationUnavailable);
    expect(controller.forecast, isNull);
    expect(
      controller.nextRefreshDelay(),
      greaterThan(WeatherController.retryInterval * 1.2),
    );
    expect(location.asked, everyElement(isFalse));
  });

  test('a vague position counts as a passing failure', () {
    expect(() => checkWeatherLocationAccuracy(30000), returnsNormally);
    expect(() => checkWeatherLocationAccuracy(30001), throwsFormatException);
    expect(
      () => checkWeatherLocationAccuracy(double.nan),
      throwsFormatException,
    );
  });
}
