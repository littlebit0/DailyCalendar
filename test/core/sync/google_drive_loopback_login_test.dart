import 'dart:convert';
import 'dart:io';

import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// The loopback server must wait for Google's own answer (#1335).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => HttpOverrides.global = null);

  late Uri authorization;
  final codes = <String>[];

  Future<(int, String)> get(String pathAndQuery) async {
    final redirect = Uri.parse(authorization.queryParameters['redirect_uri']!);
    final client = HttpClient();
    try {
      final request = await client.getUrl(redirect.resolve(pathAndQuery));
      final response = await request.close();
      return (response.statusCode, await utf8.decodeStream(response));
    } finally {
      client.close(force: true);
    }
  }

  String state() => authorization.queryParameters['state']!;

  GoogleDriveAuthService service(Future<void> Function() browse) =>
      GoogleDriveAuthService(
        useDesktopOAuth: true,
        openBrowser: (uri) async {
          authorization = uri;
          browse().ignore();
        },
        httpClient: MockClient((request) async {
          if (request.url.path == '/token') {
            codes.add(request.bodyFields['code']!);
            return http.Response(
              '{"access_token":"a","refresh_token":"r","expires_in":3600}',
              200,
            );
          }
          return http.Response('{"email":"a@example.test"}', 200);
        }),
      );

  setUp(() {
    codes.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => call.method == 'readAll' ? <String, String>{} : null,
        );
  });

  test(
    'unrelated requests are refused and the login still completes',
    () async {
      final refused = <int>[];
      final auth = service(() async {
        for (final path in [
          'favicon.ico',
          '?error=access_denied',
          '?error=access_denied&state=other',
          '?code=stolen&state=other',
          '?state=%FF',
          'favicon.ico?code=x&state=${state()}',
        ]) {
          refused.add((await get(path)).$1);
        }
        await get('?code=right&state=${state()}');
      });

      expect((await auth.verifyAccount())?.email, 'a@example.test');
      expect(refused, List.filled(6, HttpStatus.notFound));
      expect(codes, ['right']);
      // Nothing keeps listening after the login.
      await expectLater(get(''), throwsA(isA<SocketException>()));
    },
  );

  test('a refusal with the matching state still ends the login', () async {
    final auth = service(() => get('?error=access_denied&state=${state()}'));
    await expectLater(
      auth.verifyAccount(),
      throwsA(isA<GoogleDriveAuthException>()),
    );
    expect(codes, isEmpty);
  });
}
