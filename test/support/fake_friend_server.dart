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
    final uid = path.endsWith('/accept')
        ? request.url.pathSegments[2]
        : request.url.pathSegments.last;
    switch ('${request.method} $path') {
      case 'DELETE /v1/session':
        sessions.remove(token);
      case 'GET /v1/me':
        return _json(200, _me);
      case 'PUT /v1/me':
        nickname = body['nickname']! as String;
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
      case 'GET /v1/blocks':
        return _json(200, {'blocked': _people(blocked)});
      default:
        for (final list in [friends, incoming, outgoing, blocked]) {
          list.remove(uid);
        }
        if (path.endsWith('/accept')) friends.add(uid);
        if (request.method == 'PUT') blocked.add(uid);
    }
    return http.Response('', 204);
  }

  http.Response _error(int status, String code) =>
      _json(status, {'error': code});

  http.Response _json(int status, Object body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json'},
  );
}
