import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'weather_forecast.dart';
import 'linux_weather_location.dart';

class KmaWeatherService {
  KmaWeatherService({http.Client Function()? clientFactory})
    : _clientFactory = clientFactory ?? http.Client.new;
  final http.Client Function() _clientFactory;
  final Set<http.Client> _clients = {};
  Future<List<WeatherRegion>>? _regions;

  Future<List<WeatherRegion>> regions() => _regions ??= _loadRegions();
  Future<List<WeatherRegion>> _loadRegions() async {
    try {
      final json =
          jsonDecode(
                await rootBundle.loadString('assets/weather/kma_regions.json'),
              )
              as List;
      return json
          .map(
            (row) =>
                WeatherRegion.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .toList(growable: false);
    } on Object {
      _regions = null;
      rethrow;
    }
  }

  Future<String> fetch(WeatherRegion region) async {
    final client = _clientFactory();
    _clients.add(client);
    try {
      final response = await client
          .get(
            Uri.https('www.kma.go.kr', '/wid/queryDFS.jsp', {
              'gridx': '${region.x}',
              'gridy': '${region.y}',
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200 ||
          response.bodyBytes.length > 512 * 1024) {
        throw const FormatException('KMA response unavailable');
      }
      return utf8.decode(response.bodyBytes);
    } finally {
      _clients.remove(client);
      client.close();
    }
  }

  void cancel() {
    for (final client in _clients.toList()) {
      client.close();
    }
    _clients.clear();
  }
}

abstract class WeatherLocation {
  /// The device position, or null when only the user can fix it: the
  /// permission is missing or location is turned off. A failure that may pass
  /// by itself (time out, a position that is too vague) throws, so the caller
  /// keeps what it has and asks again soon (#1438).
  Future<({double latitude, double longitude})?> current({
    required bool requestPermission,
  });
}

/// Throws when a position is too vague to choose a forecast region.
void checkWeatherLocationAccuracy(double accuracy) {
  if (!accuracy.isFinite || accuracy > 30000) {
    throw const FormatException('Location too vague for a forecast region');
  }
}

class DeviceWeatherLocation implements WeatherLocation {
  @override
  Future<({double latitude, double longitude})?> current({
    required bool requestPermission,
  }) async {
    if (Platform.isLinux) {
      return linuxWeatherLocation(requestPermission: requestPermission);
    }
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && requestPermission) {
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return null;
    }
    final Position position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: Duration(seconds: 15),
        ),
      );
    } on LocationServiceDisabledException {
      return null;
    } on PermissionDeniedException {
      return null;
    }
    checkWeatherLocationAccuracy(position.accuracy);
    return (latitude: position.latitude, longitude: position.longitude);
  }
}

WeatherRegion? nearestWeatherRegion(
  List<WeatherRegion> regions,
  double latitude,
  double longitude,
) {
  if (!latitude.isFinite || !longitude.isFinite) return null;
  WeatherRegion? nearest;
  var shortest = double.infinity;
  for (final region in regions) {
    // The index writes 0,0 for a region it has no position for (이어도); such
    // a region stays selectable by hand but is never an automatic match.
    if (region.latitude == 0 && region.longitude == 0) continue;
    final distance = Geolocator.distanceBetween(
      latitude,
      longitude,
      region.latitude,
      region.longitude,
    );
    if (distance < shortest) {
      shortest = distance;
      nearest = region;
    }
  }
  // Do not substitute a Korean forecast for a location outside the service area.
  return shortest <= 30000 ? nearest : null;
}
