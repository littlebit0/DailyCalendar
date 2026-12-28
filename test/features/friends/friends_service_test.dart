import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:daily/core/auth/apple_account.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/friends/application/friends_service.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../support/fake_app_data_drive.dart';
import '../../support/fake_friend_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeFriendServer server;
  late SettingsRepository settings;
  late FakeGoogleAuth google;
  late FriendsService service;
  String? nonceForApple;

  Future<void> linkGoogle(String email) async {
    google.email = email;
    await settings.saveGoogleAccount(GoogleAccount(email: email));
  }

  Future<void> linkApple() => settings.saveAppleAccount(
    const AppleAccount(userIdentifier: 'apple-user'),
  );

  Future<String?> stored() =>
      const FlutterSecureStorage().read(key: FriendsService.storageKey);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    server = FakeFriendServer();
    google = FakeGoogleAuth(null);
    service = FriendsService(
      api: FriendsApi(
        Uri.parse('https://friends.test'),
        httpClient: server.client,
      ),
      settings: settings,
      googleAuth: google,
      appleSignIn: AppleSignInService(
        settingsRepository: settings,
        targetPlatform: TargetPlatform.iOS,
        availabilityChecker: () async => true,
        identityTokenRequester: (nonce) async {
          nonceForApple = nonce;
          return const AuthorizationCredentialAppleID(
            userIdentifier: 'apple-user',
            givenName: null,
            familyName: null,
            authorizationCode: 'code',
            email: null,
            identityToken: 'apple-token',
            state: null,
          );
        },
      ),
    );
  });

  test(
    'a Google sign-in is kept for the next start and used after it',
    () async {
      await linkGoogle('a@example.com');
      expect(service.available, {FriendSignIn.google});
      expect(await service.signedIn(), isFalse);

      await service.signIn(FriendSignIn.google);

      expect(server.bodies.last, {
        'provider': 'google',
        'accessToken': 'test-token',
      });
      expect(await service.signedIn(), isTrue);
      final me = await service.setNickname('하늘');
      expect((me.nickname, me.friendCode), ('하늘', 'ABCDE23456'));
    },
  );

  test('Apple gets only the hash of the value the server gets', () async {
    await linkApple();
    await service.signIn(FriendSignIn.apple);

    final body = server.bodies.last;
    expect(body['identityToken'], 'apple-token');
    final nonce = body['nonce']! as String;
    expect(nonce.length, greaterThanOrEqualTo(16));
    expect(nonceForApple, sha256.convert(utf8.encode(nonce)).toString());
  });

  test('the session belongs to the account it was opened with', () async {
    await linkGoogle('a@example.com');
    await service.signIn(FriendSignIn.google);
    await linkGoogle('b@example.com');

    expect(await service.signedIn(), isFalse);
    expect(await stored(), isNull);
  });

  test('a linked Apple sign-in keeps the profile without Google', () async {
    await linkGoogle('a@example.com');
    await linkApple();
    await service.signIn(FriendSignIn.google);
    final me = await service.link(FriendSignIn.apple);
    expect(me!.providers, {'google', 'apple'});

    await settings.deleteGoogleAccount();
    expect(await service.signedIn(), isTrue);
  });

  test('a refused session asks for a new sign-in', () async {
    await linkGoogle('a@example.com');
    await service.signIn(FriendSignIn.google);
    server.sessions.clear();

    await expectLater(
      service.load(),
      throwsA(
        isA<FriendsException>().having((e) => e.code, 'code', 'unauthorized'),
      ),
    );
    expect(await service.signedIn(), isFalse);
    // What was shared is still on the server, as the logout says.
    expect(await service.hasProfile(), isTrue);
    await service.signOut();
    expect(await service.hasProfile(), isFalse);
  });

  test('an answer that is not from the server is a failure', () async {
    await linkGoogle('a@example.com');
    server.offline = true;
    await expectLater(
      service.signIn(FriendSignIn.google),
      throwsA(isA<FriendsException>().having((e) => e.code, 'code', 'network')),
    );
    expect(await stored(), isNull);
  });

  testWidgets('a server that never answers is given up', (tester) async {
    final api = FriendsApi(
      Uri.parse('https://friends.test'),
      httpClient: MockClient((_) => Completer<http.Response>().future),
    );
    Object? failure;
    unawaited(
      api.signOut('token').onError<Object>((error, _) => failure = error),
    );
    await tester.pump(const Duration(seconds: 21));
    expect(
      failure,
      isA<FriendsException>().having((e) => e.code, 'code', 'network'),
    );
  });

  test('a Google token the server refused is not used again', () async {
    await linkGoogle('a@example.com');
    server.failure = (401, 'invalid_credential');
    await expectLater(
      service.signIn(FriendSignIn.google),
      throwsA(isA<FriendsException>()),
    );
    expect(google.discarded, ['Bearer test-token']);
  });

  test('a logout ends the session here and there, also offline', () async {
    await linkGoogle('a@example.com');
    await service.signIn(FriendSignIn.google);
    await service.signOut();
    expect(await stored(), isNull);
    expect(server.sessions, isEmpty);
    expect(server.profileExists, isTrue);

    await service.signIn(FriendSignIn.google);
    server.offline = true;
    await service.signOut();
    expect(await stored(), isNull);
  });

  group('a withdrawal', () {
    setUp(() => linkGoogle('a@example.com'));

    test('deletes the profile with the session', () async {
      await service.signIn(FriendSignIn.google);
      await service.deleteForWithdrawal();
      expect(server.profileExists, isFalse);
      expect(await stored(), isNull);
    });

    test('signs in again when the session was refused', () async {
      await service.signIn(FriendSignIn.google);
      server.sessions.clear();
      await service.deleteForWithdrawal();
      expect(server.profileExists, isFalse);
    });

    test('proves an Apple profile with Apple, not with a Google account that '
        'never opened it', () async {
      await linkApple();
      await service.signIn(FriendSignIn.apple);
      server.sessions.clear();
      server.requests.clear();
      server.bodies.clear();
      await service.deleteForWithdrawal();
      // The refused session first, then the account that opened the profile.
      expect(server.requests.take(3), [
        'DELETE /v1/me',
        'POST /v1/session',
        'DELETE /v1/me',
      ]);
      expect(server.bodies[1]['provider'], 'apple');
      expect(server.profileExists, isFalse);
    });

    test(
      'finds the Apple profile of a user who logged out in between',
      () async {
        await settings.deleteGoogleAccount();
        await linkApple();
        await service.signIn(FriendSignIn.apple);
        await service.signOut();
        expect(await stored(), isNull);

        await service.deleteForWithdrawal();
        expect(server.profileExists, isFalse);

        // It is asked for once: the next withdrawal shows no Apple sheet.
        nonceForApple = null;
        await service.deleteForWithdrawal();
        expect(nonceForApple, isNull);
      },
    );

    test('finds the Apple profile after a separate Google one was '
        'deleted', () async {
      await linkApple();
      await service.signIn(FriendSignIn.apple);
      await service.signIn(FriendSignIn.google);
      await service.deleteProfile();

      nonceForApple = null;
      await service.deleteForWithdrawal();
      expect(nonceForApple, isNotNull);
    });

    test('stops for a used Google profile also after a logout', () async {
      await service.signIn(FriendSignIn.google);
      await service.signOut();
      server.failure = (503, 'try_again');
      await expectLater(
        service.deleteForWithdrawal(),
        throwsA(isA<FriendsException>()),
      );

      server.failure = null;
      await service.deleteForWithdrawal();
      expect(server.profileExists, isFalse);
    });

    test('stops when a profile this device used cannot be deleted', () async {
      await service.signIn(FriendSignIn.google);
      server.failure = (503, 'try_again');
      await expectLater(
        service.deleteForWithdrawal(),
        throwsA(isA<FriendsException>()),
      );
      expect(await stored(), isNotNull);
    });

    test('finds a profile made on another device', () async {
      server.profileExists = true;
      await service.deleteForWithdrawal();
      expect(server.profileExists, isFalse);
    });

    test('makes no profile for someone without one, and does not wait for a '
        'server they never used', () async {
      await service.deleteForWithdrawal();
      expect(server.profileExists, isFalse);
      expect(server.requests, ['POST /v1/session']);

      server.offline = true;
      await service.deleteForWithdrawal();
    });
  });
}
