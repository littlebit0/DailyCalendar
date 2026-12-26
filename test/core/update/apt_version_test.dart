import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:daily/core/update/app_update_service.dart';
import 'package:daily/core/update/update_requirement.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

String package(String version, String architecture, {String? name}) =>
    'Package: ${name ?? 'dailycalendar'}\n'
    'Architecture: $architecture\n'
    'Version: $version\n'
    'Depends: libc6 (>= 2.34)\n'
    'Description: Daily calendar and tasks\n'
    ' Calendar, tasks and Google Drive sync.\n';

/// The part of `InRelease` that apt-ftparchive writes about the index.
String manifest(String packages) {
  final bytes = utf8.encode(packages);
  return '-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA256\n\n'
      'SHA256:\n'
      ' ${sha256.convert(bytes)}            ${bytes.length} Packages\n'
      ' ${sha256.convert([0])}             3686 Packages.gz\n';
}

void main() {
  test('reads the highest package version of this architecture', () {
    final index = [
      package('4.9.0-2', 'amd64'),
      package('4.10.0-1', 'amd64'),
      package('4.3.1-1', 'amd64'),
      package('4.2.0-1', 'arm64'),
      package('9.0.0-1', 'amd64', name: 'other'),
      package('9.0.0~beta', 'amd64'),
    ].join('\n');
    expect(parseAptVersion(index, 'amd64'), '4.10.0');
    expect(parseAptVersion(index, 'arm64'), '4.2.0');
    expect(parseAptVersion(index, 'riscv64'), isNull);
    expect(parseAptVersion('<html>Not Found</html>', 'amd64'), isNull);
  });

  test('Linux is restricted once APT has the release, not before', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    var now = DateTime(2026, 12, 25, 9);
    final previous = package('4.3.0-1', 'amd64');
    final released = package('4.3.1-1', 'amd64');
    http.Response apt = http.Response(previous, 200);
    http.Response signed = http.Response(manifest(previous), 200);
    final service = AppUpdateService(
      enabled: false,
      client: MockClient(
        (request) async => request.url.path.endsWith('/linux-apt/Packages')
            ? apt
            : request.url.path.endsWith('/linux-apt/InRelease')
            ? signed
            // GitHub already has the release that APT does not offer yet.
            : http.Response(jsonEncode({'tag_name': 'v4.3.1'}), 200),
      ),
    );
    final controller = UpdateRequirementController(
      preferences: preferences,
      source: UpdateSource.apt,
      latestVersion: () => service.aptVersion(architecture: 'amd64'),
      currentVersion: () async => '4.3.0',
      now: () => now,
    );
    addTearDown(controller.dispose);

    await controller.check();
    expect(controller.requiredVersion.value, isNull);

    now = now.add(const Duration(hours: 6));
    apt = http.Response('', 503);
    await controller.check();
    expect(controller.requiredVersion.value, isNull);

    // publish.py stopped before the signed manifest: APT refuses this index.
    now = now.add(const Duration(minutes: 5));
    apt = http.Response(released, 200);
    await controller.check();
    expect(controller.requiredVersion.value, isNull);

    now = now.add(const Duration(minutes: 5));
    signed = http.Response('', 404);
    await controller.check();
    expect(controller.requiredVersion.value, isNull);

    now = now.add(const Duration(minutes: 5));
    signed = http.Response(manifest(released), 200);
    await controller.check();
    expect(controller.requiredVersion.value, '4.3.1');
  });
}
