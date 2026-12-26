import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/sync/settings_sync_document.dart';
import '../../../core/sync/sync_version.dart';
import '../../../core/sync/synced_document.dart';
import '../domain/event_template.dart';

/// Local cache and outbox for the event template Drive document.
///
/// Templates belong to the signed-in Google account: each account (and the
/// signed-out state) keeps its own bucket, so switching accounts never shows,
/// uploads or merges another account's templates. Only the signed-out bucket
/// is merged into the next linked account, as events and imogi are (#1538).
/// Inside a bucket every
/// template is one last-writer-wins register (`template/<id>`, null = deleted)
/// plus one register for the list order.
///
/// `templateFull/<id>` keeps a second copy of every template this version
/// writes. 4.1.0 and older rewrite `template/<id>` with only the keys they
/// know when renaming or starring a template; the copy restores the alarm
/// list and following-day choice they dropped (#821). Older apps only read
/// `template/` registers and keep the copy untouched.
class EventTemplateStore extends ChangeNotifier implements SyncedDocumentStore {
  EventTemplateStore(
    this._preferences, {
    required String? Function() readOwner,
    required Future<String> Function() deviceId,
    DateTime Function()? now,
  }) : _readOwner = readOwner,
       _deviceId = deviceId,
       _now = now ?? DateTime.now;

  static const storageKey = 'eventTemplates.v1';
  static const orderKey = 'order';
  static const _templatePrefix = 'template/';
  static const _fullTemplatePrefix = 'templateFull/';

  final SharedPreferences _preferences;
  final String? Function() _readOwner;
  final Future<String> Function() _deviceId;
  final DateTime Function() _now;
  @override
  final localRevisionNotifier = ValueNotifier<int>(0);
  Future<void> _tail = Future.value();

  String get _owner => _readOwner()?.trim().toLowerCase() ?? '';

  /// Throws when stored data is unreadable, so writes never overwrite it.
  Map<String, Object?> _readAll() {
    final raw = _preferences.getString(storageKey);
    if (raw == null) return {'version': 1, 'owners': <String, Object?>{}};
    final json = Map<String, Object?>.from(jsonDecode(raw) as Map);
    if (json['version'] != 1 || json['owners'] is! Map) {
      throw const FormatException('Unsupported event template data');
    }
    json['owners'] = Map<String, Object?>.from(json['owners'] as Map);
    return json;
  }

  ({SettingsSyncDocument document, bool pending}) _bucket(
    Map<String, Object?> all,
    String owner,
  ) {
    final bucket = (all['owners'] as Map)[owner];
    if (bucket is! Map) {
      return (document: const SettingsSyncDocument(), pending: false);
    }
    return (
      document: SettingsSyncDocument.fromJson(
        Map<String, Object?>.from(bucket['document'] as Map),
      ),
      pending: bucket['pending'] == true,
    );
  }

  @override
  SettingsSyncDocument syncDocument() => _bucket(_readAll(), _owner).document;

  /// Why the stored templates of the current account cannot be read; null when
  /// they can. They stay as they are and must not be synced.
  @override
  Object? get loadError {
    try {
      syncDocument();
      return null;
    } on Object catch (error) {
      return error;
    }
  }

  /// Unreadable templates count as pending: they are not known to be on Drive.
  @override
  bool get hasPendingSync {
    try {
      return _bucket(_readAll(), _owner).pending;
    } on Object {
      return true;
    }
  }

  /// Whether a bucket other than the current account's holds a change that
  /// Drive does not have. [clearLocal] deletes those buckets too.
  bool get hasPendingSyncElsewhere {
    try {
      final all = _readAll();
      return (all['owners'] as Map).keys.any(
        (owner) => owner != _owner && _bucket(all, owner as String).pending,
      );
    } on Object {
      return true;
    }
  }

  /// Moves the templates made without a Google account into the linked one.
  /// One write merges them, marks them for upload and empties the signed-out
  /// bucket, so they are neither lost nor given to a second account.
  Future<void> adoptSignedOut() => _enqueue(() async {
    final owner = _owner;
    if (owner.isEmpty) return;
    final all = _readAll();
    final signedOut = _bucket(all, '').document;
    if (signedOut.fields.isEmpty) return;
    final account = _bucket(all, owner).document;
    (all['owners'] as Map<String, Object?>).remove('');
    await _write(all, owner, account.merge(signedOut), pending: true);
  });

  /// Ordered templates of the current account; empty when data is unreadable.
  List<EventTemplate> get templates {
    try {
      return materialize(syncDocument());
    } on Object {
      return const [];
    }
  }

  static List<EventTemplate> materialize(SettingsSyncDocument document) {
    final order = (document.fields[orderKey]?.value as List? ?? const [])
        .whereType<String>()
        .toList();
    final items = <EventTemplate>[];
    for (final entry in document.fields.entries) {
      if (!entry.key.startsWith(_templatePrefix)) continue;
      final template = EventTemplate.tryFromJson(entry.value.value);
      if (template != null &&
          template.id ==
              Uri.decodeComponent(
                entry.key.substring(_templatePrefix.length),
              )) {
        items.add(
          _restoreOlderRewrite(
                template,
                entry.value,
                document.fields[fullTemplateKey(template.id)],
              ) ??
              template,
        );
      }
    }
    items.sort((a, b) {
      final ai = order.indexOf(a.id), bi = order.indexOf(b.id);
      if (ai >= 0 && bi >= 0) return ai.compareTo(bi);
      if (ai >= 0) return -1;
      if (bi >= 0) return 1;
      final name = a.name.compareTo(b.name);
      return name != 0 ? name : a.id.compareTo(b.id);
    });
    return items;
  }

  static String templateKey(String id) =>
      '$_templatePrefix${Uri.encodeComponent(id)}';

  static String fullTemplateKey(String id) =>
      '$_fullTemplatePrefix${Uri.encodeComponent(id)}';

  /// The kept copy with the older client's name and favorite, when [main] is a
  /// newer rewrite that dropped the newer keys and changed only those two.
  /// Any other older-client edit keeps its single representative alarm.
  static EventTemplate? _restoreOlderRewrite(
    EventTemplate main,
    SettingsSyncValue mainRegister,
    SettingsSyncValue? fullRegister,
  ) {
    if (fullRegister == null || mainRegister.compareTo(fullRegister) <= 0) {
      return null;
    }
    final raw = mainRegister.value as Map;
    if (EventTemplate.newerJsonKeys.any(raw.containsKey)) return null;
    final full = EventTemplate.tryFromJson(fullRegister.value);
    if (full == null || full.id != main.id) return null;
    if (full.name == main.name && full.favorite == main.favorite) return null;
    String content(EventTemplate t) => canonicalSyncJson(
      t.toJson()..removeWhere(
        (key, _) =>
            key == 'name' ||
            key == 'favorite' ||
            EventTemplate.newerJsonKeys.contains(key),
      ),
    );
    if (content(full) != content(main)) return null;
    return full.copyWith(name: main.name, favorite: main.favorite);
  }

  Future<void> save(EventTemplate template) {
    if (!template.isValid) {
      throw ArgumentError.value(template.id, 'template', 'Invalid template');
    }
    return _change((current) {
      final ids = [for (final t in materialize(current)) t.id];
      return {
        templateKey(template.id): template.toJson(),
        fullTemplateKey(template.id): template.toJson(),
        if (!ids.contains(template.id)) orderKey: [...ids, template.id],
      };
    });
  }

  Future<void> delete(String id) => _change((current) {
    final ids = [for (final t in materialize(current)) t.id];
    return {
      templateKey(id): null,
      fullTemplateKey(id): null,
      if (ids.contains(id)) orderKey: [...ids]..remove(id),
    };
  });

  /// Points every template of [from] at [to], which took over its events.
  Future<void> moveCategory(String from, String to) => _change((current) {
    final moved = [
      for (final template in materialize(current))
        if (template.categoryId == from) template.copyWith(categoryId: to),
    ];
    return {
      for (final template in moved) ...{
        templateKey(template.id): template.toJson(),
        fullTemplateKey(template.id): template.toJson(),
      },
    };
  });

  Future<void> reorder(List<String> ids) => _change((_) => {orderKey: ids});

  Future<void> _change(
    Map<String, Object?> Function(SettingsSyncDocument current) registers,
  ) => _enqueue(() async {
    final all = _readAll();
    final owner = _owner;
    final bucket = _bucket(all, owner);
    final updates = registers(bucket.document);
    final device = await _deviceId();
    var changedAt = _now().toUtc();
    final latest = bucket.document.fields.values
        .map((value) => value.changedAt)
        .whereType<DateTime>()
        .fold<DateTime?>(
          null,
          (max, value) => max == null || value.isAfter(max) ? value : max,
        );
    if (latest != null && !changedAt.isAfter(latest)) {
      changedAt = latest.add(const Duration(microseconds: 1));
    }
    var document = bucket.document;
    var changed = false;
    bool same(String key) {
      final previous = bucket.document.fields[key];
      return previous != null &&
          canonicalSyncJson(previous.value) == canonicalSyncJson(updates[key]);
    }

    for (final entry in updates.entries) {
      // A template's two copies are one edit: when either changes, both take
      // the new revision so an older rewrite cannot win the main one alone.
      final partner = entry.key.startsWith(_templatePrefix)
          ? '$_fullTemplatePrefix${entry.key.substring(_templatePrefix.length)}'
          : entry.key.startsWith(_fullTemplatePrefix)
          ? '$_templatePrefix${entry.key.substring(_fullTemplatePrefix.length)}'
          : null;
      if (same(entry.key) &&
          (partner == null || !updates.containsKey(partner) || same(partner))) {
        continue;
      }
      document = document.withField(
        entry.key,
        SettingsSyncValue(entry.value, changedAt, device),
      );
      changed = true;
    }
    if (!changed) return;
    if (owner != _owner) throw StateError('Event template account changed');
    await _write(all, owner, document, pending: true);
    localRevisionNotifier.value++;
  });

  @override
  Future<void> mergeSyncDocument(
    SettingsSyncDocument remote, {
    VoidCallback? validateSession,
  }) => _mergeAndPersist(remote, validateSession);

  @override
  Future<void> acknowledgeSyncDocument(
    SettingsSyncDocument uploaded, {
    VoidCallback? validateSession,
  }) => _mergeAndPersist(uploaded, validateSession);

  Future<void> _mergeAndPersist(
    SettingsSyncDocument remote,
    VoidCallback? validateSession,
  ) => _enqueue(() async {
    validateSession?.call();
    final all = _readAll();
    final owner = _owner;
    final bucket = _bucket(all, owner);
    final merged = bucket.document.merge(remote);
    final pending = !merged.sameAs(remote);
    if (merged.sameAs(bucket.document) && pending == bucket.pending) return;
    await _write(all, owner, merged, pending: pending);
  });

  /// Marks the current account's templates for upload because Drive has no
  /// template file. An empty or unreadable bucket is left alone.
  @override
  Future<void> markMissingFromDrive({VoidCallback? validateSession}) =>
      _enqueue(() async {
        validateSession?.call();
        final Map<String, Object?> all;
        final owner = _owner;
        final ({SettingsSyncDocument document, bool pending}) bucket;
        try {
          all = _readAll();
          bucket = _bucket(all, owner);
        } on Object {
          return;
        }
        if (bucket.document.fields.isEmpty || bucket.pending) return;
        await _write(all, owner, bucket.document, pending: true);
      });

  Future<void> _write(
    Map<String, Object?> all,
    String owner,
    SettingsSyncDocument document, {
    required bool pending,
  }) async {
    (all['owners'] as Map<String, Object?>)[owner] = {
      'document': document.toJson(),
      'pending': pending,
    };
    if (!await _preferences.setString(storageKey, canonicalSyncJson(all))) {
      throw StateError('Event templates could not be saved');
    }
    notifyListeners();
  }

  /// Clears this device's cache only; it never emits cloud deletions.
  Future<void> clearLocal() => _enqueue(() async {
    await _preferences.remove(storageKey);
    notifyListeners();
  });

  Future<void> _enqueue(Future<void> Function() action) {
    final operation = _tail.then((_) => action());
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  @override
  void dispose() {
    localRevisionNotifier.dispose();
    super.dispose();
  }
}
