import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// #1333: a withdrawal asks Google to remove Daily's access.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<bool> revoke(
    Future<http.Response> Function(http.Request request) handler, [
    Map<String, String> headers = const {'Authorization': 'Bearer secret'},
  ]) => GoogleDriveAuthService(
    httpClient: MockClient(handler),
  ).revokeAccess(headers);

  test('sends the token to the revoke endpoint in the body', () async {
    http.Request? sent;
    final revoked = await revoke((request) async {
      sent = request;
      return http.Response('{}', 200);
    });
    expect(revoked, isTrue);
    expect(sent!.method, 'POST');
    expect(sent!.url.toString(), 'https://oauth2.googleapis.com/revoke');
    expect(sent!.bodyFields, {'token': 'secret'});
  });

  test(
    'reports a refusal, an outage and a missing token as not revoked',
    () async {
      expect(
        await revoke(
          (_) async => http.Response('{"error":"invalid_token"}', 400),
        ),
        isFalse,
      );
      expect(
        await revoke((_) async => throw http.ClientException('offline')),
        isFalse,
      );
      expect(
        await revoke((_) async => throw StateError('not called'), const {}),
        isFalse,
      );
    },
  );
}
