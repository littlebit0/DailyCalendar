import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:http/http.dart' as http;

const settingsDriveFile = 'daily-sync-v2-settings.json';
const timetableDriveFile = 'daily-sync-v2-timetable.json';
const imogiDriveFile = 'daily-sync-v2-imogi.json';
const templatesDriveFile = 'daily-sync-v2-templates.json';
String eventDriveFile(String id) => 'daily-sync-v2-event-$id.json';

/// One account's Drive AppData: list, change feed, download, create,
/// conditional update and delete, as the sync service uses them.
class FakeAppDataDrive {
  final files =
      <String, ({String name, Map<String, Object?> data, int version})>{};
  final _changes = <Map<String, Object?>>[];
  final writes = <String>[];
  int _serial = 0;

  /// Return a response to fail or delay a request before Drive handles it.
  FutureOr<http.Response?> Function(http.Request request)? intercept;

  Set<String> get names => {for (final file in files.values) file.name};

  Map<String, Object?> payload(String name) =>
      files.values.singleWhere((file) => file.name == name).data;

  void put(String id, String name, Map<String, Object?> data) {
    files[id] = (
      name: name,
      data: data,
      version: (files[id]?.version ?? 0) + 1,
    );
    _changes.add({
      'fileId': id,
      'removed': false,
      'file': {'id': id, 'name': name, 'trashed': false},
    });
  }

  Future<http.Response> handle(http.Request request) async {
    final intercepted = await intercept?.call(request);
    if (intercepted != null) return intercepted;
    final path = request.url.path;
    final id = request.url.pathSegments.last;
    final file = files[id];
    switch (request.method) {
      case 'GET' when path == '/drive/v3/changes/startPageToken':
        return _json({'startPageToken': '${_changes.length}'});
      case 'GET' when path == '/drive/v3/changes':
        final since = int.parse(request.url.queryParameters['pageToken']!);
        return _json({
          'changes': _changes.skip(since).toList(),
          'newStartPageToken': '${_changes.length}',
        });
      case 'GET' when path == '/drive/v3/files':
        final query = request.url.queryParameters['q'] ?? '';
        final equals = {
          for (final m in RegExp("name = '([^']+)'").allMatches(query)) m[1]!,
        };
        final parts = [
          for (final m in RegExp("name contains '([^']+)'").allMatches(query))
            m[1]!,
        ];
        return _json({
          'files': [
            for (final entry in files.entries)
              if (equals.contains(entry.value.name) ||
                  parts.any(entry.value.name.contains))
                {'id': entry.key, 'name': entry.value.name},
          ],
        });
      case 'GET' when file == null:
        return http.Response('', 404);
      case 'GET' when path.startsWith('/drive/v3/files/'):
        return _json(file!.data);
      case 'GET' when path.startsWith('/drive/v2/files/'):
        return _json({
          'etag': '"${file!.version}"',
          'md5Checksum': md5
              .convert(utf8.encode(jsonEncode(file.data)))
              .toString(),
        });
      case 'PUT':
        if (file == null) return http.Response('', 404);
        if (request.headers['if-match'] != '"${file.version}"') {
          return http.Response('', 412);
        }
        writes.add(file.name);
        put(id, file.name, jsonDecode(request.body) as Map<String, Object?>);
        return _json({'id': id});
      case 'POST':
        final boundary = request.headers['content-type']!
            .split('boundary=')
            .last;
        final parts = [
          for (final part in request.body.split('--$boundary'))
            if (part.contains('\r\n\r\n'))
              jsonDecode(part.substring(part.indexOf('\r\n\r\n') + 4).trim())
                  as Map<String, Object?>,
        ];
        final name = parts.first['name'] as String;
        final key = 'file-${++_serial}';
        writes.add(name);
        put(key, name, parts.last);
        return _json({'id': key});
      case 'DELETE':
        if (files.remove(id) == null) return http.Response('', 404);
        _changes.add({'fileId': id, 'removed': true});
        return http.Response('', 204);
    }
    return http.Response('Unexpected ${request.method} $path', 500);
  }
}

http.Response _json(Map<String, Object?> data) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// A signed-in Google session without a real Google login.
class FakeGoogleAuth extends GoogleDriveAuthService {
  FakeGoogleAuth(this.email);
  String? email;
  final discarded = <String?>[];
  final _changes = StreamController<GoogleDriveAccount?>.broadcast();

  @override
  GoogleDriveAccount? get currentAccount =>
      email == null ? null : GoogleDriveAccount(email: email!);
  @override
  Stream<GoogleDriveAccount?> get accountChanges => _changes.stream;
  @override
  Future<void> initialize() async {}
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => currentAccount;
  @override
  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) async =>
      email == null ? null : const {'Authorization': 'Bearer test-token'};
  @override
  Future<Map<String, String>?> linkedAccountHeaders({
    bool promptIfNecessary = false,
  }) => authorizationHeaders(promptIfNecessary: promptIfNecessary);
  @override
  Future<void> discardRejectedToken(Map<String, String> headers) async =>
      discarded.add(headers['Authorization']);
  @override
  Future<bool> revokeAccess(Map<String, String> authorization) async => true;
  @override
  Future<void> signOut() async => email = null;
}
