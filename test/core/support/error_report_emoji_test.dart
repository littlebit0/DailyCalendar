import 'dart:convert';

import 'package:daily/core/support/error_report_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The receiver refuses half an emoji (#1473).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a cut never leaves half an emoji', () {
    // Not letters of a long token: those are redacted as a whole.
    final a = '가' * 999;
    expect(sanitizeErrorText('$a😀b', maxLength: 1000), a);
    expect(sanitizeErrorText('${a}b😀', maxLength: 1000), '${a}b');
    expect(
      sanitizeErrorText('${'가' * 998}😀b', maxLength: 1000),
      '${'가' * 998}😀',
    );
    expect(sanitizeErrorText('a😀', maxLength: 1000), 'a😀');
  });

  test('a refused report does not hold back the next one', () async {
    SharedPreferences.setMockInitialValues({});
    final messages = <String>[];
    final reports = ErrorReportService(
      preferences: await SharedPreferences.getInstance(),
      httpClient: MockClient((request) async {
        final message =
            (jsonDecode(request.body) as Map)['report']['message'] as String;
        messages.add(message);
        return http.Response('{}', message.contains('first') ? 400 : 202);
      }),
      endpoint: Uri.parse('https://errors.example.test/v1/error-reports'),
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
    );
    for (final name in ['first', 'second']) {
      reports.record(
        StateError(name),
        null,
        feature: 'test',
        severity: ErrorReportSeverity.fatal,
      );
    }
    await reports.flush();
    reports.authorizationHeaders = () async => {'Authorization': 'Bearer t'};
    await reports.flush();
    await reports.flush();
    expect(messages, [contains('first'), contains('second')]);
  });
}
