import 'dart:convert';

import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _sessionKey = 'daily.google_drive.session.v1';

/// Checks a login makes on Google's answer, on what it stored and on when a
/// token is renewed (#1531).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Storage storage;
  setUp(() => storage = _Storage());

  GoogleDriveAuthService service(
    Future<http.Response> Function(http.Request) request,
  ) => GoogleDriveAuthService(
    secureStorage: storage,
    httpClient: MockClient(request),
    useDesktopOAuth: true,
    desktopAuthorizationCode: () async =>
        (code: 'B', redirectUri: 'http://localhost/', codeVerifier: 'test'),
  );

  Matcher failsWith(String message) => throwsA(
    isA<GoogleDriveAuthException>().having(
      (error) => error.message,
      'message',
      contains(message),
    ),
  );

  group('the iOS login answer', () {
    String code(String? query) =>
        service((_) async => http.Response('', 500)).iosAuthorizationCode(
          query == null
              ? null
              : 'com.example.app:/oauth2redirect/google?$query',
          expectedState: 'mine',
        );

    test('gives the code of this login', () {
      expect(code('state=mine&code=4%2Fabc'), '4/abc');
    });

    for (final (label, query) in [
      ('another state', 'state=other&code=abc'),
      ('no state', 'code=abc'),
      ('no code', 'state=mine'),
      ('an empty code', 'state=mine&code='),
      ('no address', null),
    ]) {
      test('with $label is refused', () {
        expect(() => code(query), failsWith('연결 결과를 확인하지 못했어요'));
      });
    }

    for (final (error, message) in [
      ('access_denied', '연결을 취소했어요'),
      ('temporarily_unavailable', '잠시 불안정해요'),
      ('server_error', '잠시 불안정해요'),
      ('invalid_scope', '연결을 마치지 못했어요'),
    ]) {
      test('with the error $error explains it', () {
        expect(() => code('state=mine&error=$error'), failsWith(message));
      });
    }
  });

  String session({required DateTime expiresAt}) => jsonEncode({
    'refreshToken': 'refresh-A',
    'accessToken': 'access-A',
    'expiresAt': expiresAt.toIso8601String(),
    'email': 'a@example.test',
    'displayName': null,
  });

  test('a login that did not read back as written fails and keeps the '
      'previous one', () async {
    final previous = session(
      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
    );
    storage.values[_sessionKey] = previous;
    final auth = service(
      (request) async => request.url.path == '/token'
          ? _token('B')
          : http.Response('{"email":"b@example.test"}', 200),
    );
    await auth.restorePreviousSignIn();
    storage.dropWritesContaining = 'refresh-B';
    await expectLater(auth.signIn(), failsWith('안전하게 저장하지 못했어요'));
    expect(storage.values[_sessionKey], previous);
    final restored = service((_) async => throw StateError('no network'));
    expect((await restored.restorePreviousSignIn())?.email, 'a@example.test');
  });

  for (final (left, renewed) in [
    (const Duration(seconds: 30), true),
    (const Duration(minutes: 10), false),
  ]) {
    test('a token with ${left.inSeconds} s left is '
        '${renewed ? 'renewed' : 'used as it is'}', () async {
      storage.values[_sessionKey] = session(
        expiresAt: DateTime.now().toUtc().add(left),
      );
      var requests = 0;
      final auth = service((_) async {
        requests += 1;
        return _token('new');
      });
      await auth.restorePreviousSignIn();
      expect(await auth.authorizationHeaders(), {
        'Authorization': 'Bearer ${renewed ? 'access-new' : 'access-A'}',
      });
      expect(requests, renewed ? 1 : 0);
    });
  }
}

http.Response _token(String name) => http.Response(
  jsonEncode({
    'access_token': 'access-$name',
    'refresh_token': 'refresh-$name',
    'expires_in': 3600,
    'scope': GoogleDriveAuthService.scopes.join(' '),
  }),
  200,
);

/// A store that can lose a write without reporting it.
class _Storage extends FlutterSecureStorage {
  final values = <String, String>{};
  String? dropWritesContaining;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final lost = dropWritesContaining;
    if (lost != null && value != null && value.contains(lost)) return;
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}
