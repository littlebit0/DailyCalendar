import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, String> query({required bool choose}) => googleAuthorizationUri(
    clientId: 'client',
    redirectUri: 'com.googleusercontent.apps.client:/oauth2redirect/google',
    scopes: const ['openid', 'email'],
    challenge: 'challenge',
    state: 'state',
    forceAccountSelection: choose,
  ).queryParameters;

  test(
    'asks for the account list only when the user should choose (#1432)',
    () {
      expect(query(choose: true)['prompt'], 'select_account consent');
      expect(query(choose: false), {
        'client_id': 'client',
        'redirect_uri':
            'com.googleusercontent.apps.client:/oauth2redirect/google',
        'response_type': 'code',
        'scope': 'openid email',
        'access_type': 'offline',
        'include_granted_scopes': 'true',
        'prompt': 'consent',
        'code_challenge': 'challenge',
        'code_challenge_method': 'S256',
        'state': 'state',
      });
    },
  );
}
