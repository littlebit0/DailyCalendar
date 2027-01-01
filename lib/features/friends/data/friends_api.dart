import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/sharing.dart';

/// Another Daily user, as the friend server names them.
class Person {
  const Person({required this.uid, required this.nickname});

  final String uid;
  final String nickname;

  static Person fromJson(Object? value) {
    final json = value! as Map<String, Object?>;
    return Person(
      uid: json['uid']! as String,
      nickname: json['nickname']! as String,
    );
  }
}

class FriendProfile {
  const FriendProfile({
    required this.uid,
    required this.nickname,
    required this.friendCode,
    required this.providers,
  });

  final String uid;

  /// The name friends see. Null until one is stored; friends can be added only after that.
  final String? nickname;
  final String? friendCode;

  /// Sign-ins that open this profile: `google`, `apple`.
  final Set<String> providers;

  static FriendProfile fromJson(Object? value) {
    final json = value! as Map<String, Object?>;
    return FriendProfile(
      uid: json['uid']! as String,
      nickname: json['nickname'] as String?,
      friendCode: json['friendCode'] as String?,
      providers: (json['providers']! as List).cast<String>().toSet(),
    );
  }
}

class FriendLists {
  const FriendLists({
    required this.friends,
    required this.incoming,
    required this.outgoing,
  });

  final List<Person> friends;
  final List<Person> incoming;
  final List<Person> outgoing;

  static FriendLists fromJson(Map<String, Object?> json) => FriendLists(
    friends: _people(json['friends']),
    incoming: _people(json['incoming']),
    outgoing: _people(json['outgoing']),
  );
}

List<Person> _people(Object? value) =>
    (value! as List).map(Person.fromJson).toList(growable: false);

/// Whoever opens [link] becomes a friend of the user who made it.
class FriendInvite {
  const FriendInvite({required this.token, required this.link});

  final String token;
  final Uri link;
}

/// A refusal of the friend server, or a failure to reach it.
class FriendsException implements Exception {
  const FriendsException(this.code);

  static const network = 'network';
  static const unauthorized = 'unauthorized';
  static const accountNotFound = 'account_not_found';
  static const invalidCredential = 'invalid_credential';
  static const grantChanged = 'grant_changed';
  static const shareFull = 'share_full';
  static const notFriends = 'not_friends';
  static const inviteNotSent = 'invite_not_sent';

  /// The server's error code; the screen chooses the sentence.
  final String code;

  @override
  String toString() => 'FriendsException($code)';
}

/// The HTTP calls of `social-server/README.md`.
class FriendsApi {
  FriendsApi(this._endpoint, {http.Client? httpClient})
    : _client = httpClient ?? http.Client();

  static const _timeout = Duration(seconds: 20);

  final Uri _endpoint;
  final http.Client _client;

  Future<(String token, FriendProfile me)> signIn(
    Map<String, Object?> credential, {
    bool existingOnly = false,
  }) async {
    final json = await _send(
      'POST',
      ['session'],
      body: {...credential, if (existingOnly) 'existingOnly': true},
    );
    return _read(
      () => (json['token']! as String, FriendProfile.fromJson(json['me'])),
    );
  }

  Future<void> signOut(String token) =>
      _send('DELETE', ['session'], token: token);

  Future<FriendProfile> me(String token) => _profile('GET', ['me'], token);

  Future<FriendProfile> setNickname(String token, String nickname) =>
      _profile('PUT', ['me'], token, {'nickname': nickname});

  Future<FriendProfile> renewCode(String token) =>
      _profile('POST', ['me', 'code'], token);

  Future<FriendProfile> linkIdentity(
    String token,
    Map<String, Object?> credential,
  ) => _profile('POST', ['me', 'identities'], token, credential);

  Future<void> deleteAccount(String token) =>
      _send('DELETE', ['me'], token: token);

  Future<FriendLists> friends(String token) async {
    final json = await _send('GET', ['friends'], token: token);
    return _read(() => FriendLists.fromJson(json));
  }

  /// True when the other one had already asked, so they are friends now.
  Future<(bool accepted, Person person)> request(
    String token,
    String code,
  ) async {
    final json = await _send(
      'POST',
      ['friend-requests'],
      token: token,
      body: {'code': code},
    );
    return _read(
      () => (json['status'] == 'accepted', Person.fromJson(json['person'])),
    );
  }

  Future<FriendInvite> createInvite(String token) async {
    final json = await _send('POST', ['invites'], token: token);
    return _read(() {
      final invite = json['token']! as String;
      return FriendInvite(
        token: invite,
        // After the #, so that opening it leaves no trace in server logs.
        link: _at(['invite']).replace(fragment: invite),
      );
    });
  }

  Future<Person> acceptInvite(String token, String invite) async {
    final json = await _send(
      'POST',
      ['invites', 'accept'],
      token: token,
      body: {'token': invite},
    );
    return _read(() => Person.fromJson(json['person']));
  }

  Future<void> accept(String token, String uid) =>
      _send('POST', ['friend-requests', uid, 'accept'], token: token);

  /// Declines a received request or takes back a sent one.
  Future<void> removeRequest(String token, String uid) =>
      _send('DELETE', ['friend-requests', uid], token: token);

  Future<void> removeFriend(String token, String uid) =>
      _send('DELETE', ['friends', uid], token: token);

  Future<List<Person>> blocked(String token) async {
    final json = await _send('GET', ['blocks'], token: token);
    return _read(() => _people(json['blocked']));
  }

  Future<void> block(String token, String uid) =>
      _send('PUT', ['blocks', uid], token: token);

  Future<void> unblock(String token, String uid) =>
      _send('DELETE', ['blocks', uid], token: token);

  /// What this user shares, one grant per friend that has one.
  Future<List<ShareGrant>> grants(String token) async {
    final json = await _send('GET', ['grants'], token: token);
    return _read(
      () => (json['grants']! as List).map(ShareGrant.fromJson).toList(),
    );
  }

  /// Fails with [FriendsException.grantChanged] when the server has another
  /// version than [grant].
  Future<ShareGrant> saveGrant(
    String token,
    ShareGrant grant,
    ShareSettings settings,
  ) async {
    final json = await _send(
      'PUT',
      ['grants', grant.uid],
      token: token,
      body: {
        'base': grant.version,
        'salt': grant.salt,
        'settings': settings.toJson(),
      },
    );
    return _read(() => ShareGrant.fromJson(json));
  }

  Future<UploadedShare> uploadedItems(String token, String uid) async {
    final json = await _send('GET', ['grants', uid, 'items'], token: token);
    return _read(
      () => (
        version: json['version']! as int,
        rev: json['rev']! as int,
        items: {
          for (final item
              in (json['items']! as List).cast<Map<String, Object?>>())
            item['id']! as String: (
              time: item['time']! as int,
              hash: item['hash']! as String,
            ),
        },
        gone: (json['gone']! as Map).cast<String, int>(),
      ),
    );
  }

  Future<int> upload(
    String token,
    ShareGrant grant, {
    List<Map<String, Object?>> put = const [],
    List<Map<String, Object?>> remove = const [],
  }) async {
    final json = await _send(
      'POST',
      ['grants', grant.uid, 'items'],
      token: token,
      body: {'version': grant.version, 'put': put, 'remove': remove},
    );
    return _read(() => json['rev']! as int);
  }

  /// The friends who share with this user. A tag changes with what is shared.
  Future<List<({Person person, String tag})>> received(String token) async {
    final json = await _send('GET', ['shared'], token: token);
    return _read(
      () => [
        for (final share in json['shares']! as List)
          (
            person: Person.fromJson(share),
            tag: (share as Map)['tag']! as String,
          ),
      ],
    );
  }

  Future<({String tag, List<Map<String, Object?>> items})> receivedItems(
    String token,
    String uid,
  ) async {
    final json = await _send('GET', ['shared', uid], token: token);
    return _read(
      () => (
        tag: json['tag']! as String,
        items: (json['items']! as List).cast<Map<String, Object?>>().toList(),
      ),
    );
  }

  void close() => _client.close();

  Uri _at(List<String> path) => _endpoint.replace(
    pathSegments: [
      ..._endpoint.pathSegments.where((segment) => segment.isNotEmpty),
      ...path,
    ],
  );

  Future<FriendProfile> _profile(
    String method,
    List<String> path,
    String token, [
    Map<String, Object?>? body,
  ]) async {
    final json = await _send(method, path, token: token, body: body);
    return _read(() => FriendProfile.fromJson(json));
  }

  Future<Map<String, Object?>> _send(
    String method,
    List<String> path, {
    String? token,
    Map<String, Object?>? body,
  }) async {
    final request = http.Request(method, _at(['v1', ...path]))
      ..followRedirects = false;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_timeout);
    } on Object {
      throw const FriendsException(FriendsException.network);
    }
    if (response.statusCode == 204) return const {};
    // What is not the server's own JSON came from something in between.
    final json = _read(
      () => jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>,
    );
    if (response.statusCode >= 200 && response.statusCode < 300) return json;
    throw FriendsException(json['error']?.toString() ?? 'internal');
  }
}

/// An answer of another shape is a failure of the server, not of the app.
T _read<T>(T Function() read) {
  try {
    return read();
  } on Object {
    throw const FriendsException('invalid_response');
  }
}
