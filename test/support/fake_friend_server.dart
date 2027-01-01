import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Answers like `social-server` for one signed-in user, from plain lists.
class FakeFriendServer {
  final requests = <String>[];
  final bodies = <Map<String, Object?>>[];

  /// Tokens the server still accepts.
  final sessions = <String>{};
  var profileExists = false;
  String? nickname;
  final providers = <String>{};
  final friends = <String>[];
  final incoming = <String>[];
  final outgoing = <String>[];
  final blocked = <String>[];

  /// What the signed-in user shares, by friend: the grant and its items.
  final grants = <String, Map<String, Object?>>{};
  final items = <String, Map<String, Map<String, Object?>>>{};

  /// The newest version kept out of each item; one map, for the tests share with one friend.
  final gone = <String, int>{};

  /// What friends share with the signed-in user, by friend.
  final shared = <String, ({String tag, List<Map<String, Object?>> items})>{};

  /// The invitation of `ivy` the server accepts.
  static const invite = 'ivyivyivyivyivyivyivy1';

  /// Runs before the items of a friend are answered.
  Future<void> Function()? beforeShared;

  /// Runs once a request changed the friends.
  void Function()? afterRemove;

  /// Set to refuse every request with this status and code.
  (int, String)? failure;
  var offline = false;
  var _tokens = 0;

  late final client = MockClient(_handle);

  Map<String, Object?> get _me => {
    'uid': 'me',
    'nickname': nickname,
    'friendCode': nickname == null ? null : 'ABCDE23456',
    'providers': providers.toList(),
  };

  List<Object> _people(List<String> uids) => [
    for (final uid in uids) {'uid': uid, 'nickname': '$uid 이름'},
  ];

  Future<http.Response> _handle(http.Request request) async {
    if (offline) throw http.ClientException('offline');
    final path = request.url.path;
    requests.add('${request.method} $path');
    final body = request.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(request.body) as Map<String, Object?>;
    bodies.add(body);
    if (failure case (final status, final code)) return _error(status, code);
    if (request.method == 'POST' && path == '/v1/session') {
      if (!profileExists && body['existingOnly'] == true) {
        return _error(404, 'account_not_found');
      }
      profileExists = true;
      providers.add(body['provider']! as String);
      final token = 'session-${++_tokens}';
      sessions.add(token);
      return _json(201, {'token': token, 'expiresAtMs': 0, 'me': _me});
    }
    final token = request.headers['Authorization']?.replaceFirst('Bearer ', '');
    if (!sessions.contains(token)) return _error(401, 'unauthorized');
    if (path.startsWith('/v1/grants')) return _sharing(request, body);
    if (path == '/v1/shared') {
      return _json(200, {
        'shares': [
          for (final MapEntry(:key, :value) in shared.entries)
            {'uid': key, 'nickname': '$key 이름', 'tag': value.tag},
        ],
      });
    }
    if (path.startsWith('/v1/shared/')) {
      final share = shared[request.url.pathSegments.last];
      if (share == null) return _error(404, 'not_friends');
      await beforeShared?.call();
      return _json(200, {'tag': share.tag, 'items': share.items});
    }
    final uid = path.endsWith('/accept')
        ? request.url.pathSegments[2]
        : request.url.pathSegments.last;
    switch ('${request.method} $path') {
      case 'DELETE /v1/session':
        sessions.remove(token);
      case 'GET /v1/me':
        return _json(200, _me);
      case 'PUT /v1/me':
        final name = body['nickname']! as String;
        if (name.length > 50) return _error(400, 'invalid_nickname');
        nickname = name;
        return _json(200, _me);
      case 'DELETE /v1/me':
        profileExists = false;
        nickname = null;
        sessions.clear();
      case 'POST /v1/me/identities':
        providers.add(body['provider']! as String);
        return _json(200, _me);
      case 'GET /v1/friends':
        return _json(200, {
          'friends': _people(friends),
          'incoming': _people(incoming),
          'outgoing': _people(outgoing),
        });
      case 'POST /v1/friend-requests':
        if (body['code'] != 'FRNDC23456') return _error(404, 'code_not_found');
        outgoing.add('zoe');
        return _json(200, {
          'status': 'pending',
          'person': {'uid': 'zoe', 'nickname': 'zoe 이름'},
        });
      case 'POST /v1/invites':
        return _json(201, {
          'token': 'mymymymymymymymymymy-_',
          'expiresAtMs': 0,
        });
      case 'POST /v1/invites/accept':
        if (body['token'] != invite) return _error(404, 'invite_not_found');
        friends.add('ivy');
        return _json(200, {
          'person': {'uid': 'ivy', 'nickname': 'ivy 이름'},
        });
      case 'GET /v1/blocks':
        return _json(200, {'blocked': _people(blocked)});
      default:
        for (final list in [friends, incoming, outgoing, blocked]) {
          list.remove(uid);
        }
        if (path.endsWith('/accept')) friends.add(uid);
        if (request.method == 'PUT') blocked.add(uid);
        afterRemove?.call();
    }
    return http.Response('', 204);
  }

  /// Stores what comes; the rules are the tests of the real server.
  http.Response _sharing(http.Request request, Map<String, Object?> body) {
    if (request.url.path == '/v1/grants') {
      return _json(200, {'grants': grants.values.toList()});
    }
    final uid = request.url.pathSegments[2];
    final grant = grants[uid];
    final stored = items.putIfAbsent(uid, () => {});
    if (request.method == 'PUT') {
      if (!friends.contains(uid)) return _error(404, 'not_friends');
      if (body['base'] != (grant?['version'] ?? 0)) {
        return _error(409, 'grant_changed');
      }
      return _json(
        200,
        grants[uid] = {
          'uid': uid,
          'salt': body['salt'],
          'version': (body['base']! as int) + 1,
          'rev': grant?['rev'] ?? 0,
          'settings': body['settings'],
        },
      );
    }
    if (grant == null) return _error(409, 'grant_changed');
    if (request.method == 'GET') {
      return _json(200, {
        'version': grant['version'],
        'rev': grant['rev'],
        'items': [
          for (final item in stored.values)
            {'id': item['id'], 'time': item['time'], 'hash': item['hash']},
        ],
        'gone': gone,
      });
    }
    if (body['version'] != grant['version']) {
      return _error(409, 'grant_changed');
    }
    for (final item in (body['remove']! as List).cast<Map>()) {
      stored.remove(item['id']);
      gone[item['id'] as String] =
          (item['time'] as int) - (item['gone'] == true ? 0 : 1);
    }
    for (final item in (body['put']! as List).cast<Map<String, Object?>>()) {
      stored[item['id']! as String] = item;
    }
    grant['rev'] = (grant['rev']! as int) + 1;
    return _json(200, {'rev': grant['rev']});
  }

  http.Response _error(int status, String code) =>
      _json(status, {'error': code});

  http.Response _json(int status, Object body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json'},
  );
}
