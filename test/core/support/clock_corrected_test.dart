import 'package:daily/core/support/error_report_service.dart';
import 'package:daily/core/update/update_requirement.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The device clock ran ahead for a while and was corrected (#1508).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final real = DateTime.utc(2026, 11, 5, 9);
  late DateTime now;
  late SharedPreferences preferences;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    now = real.add(const Duration(days: 30));
  });

  test('the update check runs again without a restart', () async {
    var lookups = 0;
    String latest = '4.0.0';
    final controller = UpdateRequirementController(
      preferences: preferences,
      latestVersion: () async {
        lookups++;
        return latest;
      },
      currentVersion: () async => '4.0.0',
      now: () => now,
    );
    addTearDown(controller.dispose);
    await controller.check();
    expect(lookups, 1);

    now = real;
    latest = '4.1.0';
    await controller.check();
    expect(lookups, 2);
    expect(controller.requiredVersion.value, '4.1.0');
    expect(
      preferences.getInt(UpdateRequirementController.lastCheckedKey),
      real.millisecondsSinceEpoch,
    );
  });

  test('a normal clock keeps the six-hour interval', () async {
    var lookups = 0;
    final controller = UpdateRequirementController(
      preferences: preferences,
      latestVersion: () async {
        lookups++;
        return '4.0.0';
      },
      currentVersion: () async => '4.0.0',
      now: () => now,
    );
    addTearDown(controller.dispose);
    await controller.check();
    await controller.check();
    now = now.add(const Duration(hours: 5, minutes: 59));
    await controller.check();
    expect(lookups, 1);
    now = now.add(const Duration(minutes: 1));
    await controller.check();
    expect(lookups, 2);
  });

  test('error reports are sent again, the same error included', () async {
    var sent = 0;
    final reports = ErrorReportService(
      preferences: preferences,
      httpClient: MockClient((_) async {
        sent++;
        return http.Response('{}', 202);
      }),
      endpoint: Uri.parse('https://errors.example.test/v1/error-reports'),
      now: () => now,
      environmentLoader: () async => const ErrorReportEnvironment(
        version: '6.1.0',
        buildNumber: '100',
        platform: 'macOS',
        osVersion: 'Version 27.2',
        deviceType: 'desktop',
        locale: 'ko-KR',
        timeZone: 'UTC+09:00',
        environment: 'production',
      ),
      buildMode: 'release',
    )..authorizationHeaders = () async => {'Authorization': 'Bearer google'};
    Future<void> fail(int index) {
      reports.record(
        StateError('boom'),
        StackTrace.fromString('#0 frame$index (package:daily/a.dart:1:1)'),
        feature: 'test',
        severity: ErrorReportSeverity.fatal,
      );
      return reports.flush();
    }

    for (var i = 0; i < ErrorReportService.maxReportsPerDay + 1; i++) {
      await fail(i);
    }
    expect(sent, ErrorReportService.maxReportsPerDay);

    now = real;
    await fail(0); // the same error as before
    // It and the one the daily limit held back both go out.
    expect(sent, ErrorReportService.maxReportsPerDay + 2);
    await fail(100);
    expect(sent, ErrorReportService.maxReportsPerDay + 3);
    // Sent again just now: the normal interval applies.
    await fail(100);
    expect(sent, ErrorReportService.maxReportsPerDay + 3);
  });
}
