import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Names one briefing: its notification, which is used again on later days, and
/// when that arrives. Morning and evening ones can share a time.
typedef BriefingRef = ({int id, DateTime at});

/// One briefing as it was handed to the system.
typedef BriefingMessage = ({int id, DateTime at, String text});

/// The briefings of the last 30 days, kept on this device per Google account.
///
/// The system shows them, so the app never learns that one arrived. Each is
/// stored when it is scheduled and counts as received once its time has passed.
class BriefingInbox extends ChangeNotifier {
  BriefingInbox(
    this._preferences, {
    required String? Function() readOwner,
    DateTime Function()? now,
  }) : _readOwner = readOwner,
       _now = now ?? DateTime.now;

  static const _key = 'briefingInbox.v1';
  static const _keptFor = Duration(days: 30);

  final SharedPreferences _preferences;
  final String? Function() _readOwner;
  final DateTime Function() _now;

  /// The briefing whose notification was tapped and which is still to be opened.
  final tapped = ValueNotifier<BriefingRef?>(null);

  late Map<String, _Box> _boxes = _load();
  Future<void> _writes = Future.value();
  Timer? _arrival;
  var _listeners = 0;

  String get _owner => _readOwner()?.trim().toLowerCase() ?? '';

  /// What has arrived for the signed-in account, oldest first.
  List<BriefingMessage> get received {
    final now = _now();
    final oldest = now.subtract(_keptFor);
    return [
      for (final message in _boxes[_owner]?.messages ?? const [])
        if (!message.at.isAfter(now) && !message.at.isBefore(oldest)) message,
    ];
  }

  /// When the next one arrives for the signed-in account.
  DateTime? get next {
    final now = _now();
    for (final message in _boxes[_owner]?.messages ?? const []) {
      if (message.at.isAfter(now)) return message.at;
    }
    return null;
  }

  bool get hasUnread {
    final last = received.lastOrNull;
    final readAt = _boxes[_owner]?.readAt;
    return last != null && (readAt == null || last.at.isAfter(readAt));
  }

  Future<void> markRead() async {
    if (!hasUnread) return;
    final owner = _owner;
    _boxes[owner] = (messages: _boxes[owner]!.messages, readAt: _now());
    await _save();
  }

  /// Replaces everything due after [since] with [scheduled]. Notifications
  /// belong to the device, so this holds for every account. What arrived by
  /// [since] stays as it was.
  Future<void> replacePending(
    List<BriefingMessage> scheduled, {
    DateTime? since,
  }) async {
    final from = since ?? _now();
    final oldest = _now().subtract(_keptFor);
    final owner = _owner;
    _boxes = {
      for (final MapEntry(:key, :value) in _boxes.entries)
        key: (
          messages: [
            for (final message in value.messages)
              if (!message.at.isAfter(from) && !message.at.isBefore(oldest))
                message,
          ],
          readAt: value.readAt,
        ),
    };
    if (scheduled.isNotEmpty) {
      final box = _boxes[owner];
      _boxes[owner] = (
        messages: [...?box?.messages, ...scheduled]
          ..sort((a, b) => a.at.compareTo(b.at)),
        readAt: box?.readAt,
      );
    }
    _boxes.removeWhere((_, box) => box.messages.isEmpty);
    await _save();
  }

  /// Forgets those still to come whose notification is one of [ids], which were
  /// cancelled.
  Future<void> dropPending(Set<int> ids) async {
    final now = _now();
    bool dropped(BriefingMessage message) =>
        message.at.isAfter(now) && ids.contains(message.id);
    if (!_boxes.values.any((box) => box.messages.any(dropped))) return;
    for (final box in _boxes.values) {
      box.messages.removeWhere(dropped);
    }
    _boxes.removeWhere((_, box) => box.messages.isEmpty);
    await _save();
  }

  Future<void> clear() async {
    _boxes = {};
    tapped.value = null;
    await _save();
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _listeners++;
    _waitForNext();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (_listeners > 0 && --_listeners == 0) _arrival?.cancel();
  }

  @override
  void dispose() {
    _arrival?.cancel();
    tapped.dispose();
    super.dispose();
  }

  /// Tells an open screen when the next one arrives.
  void _waitForNext() {
    _arrival?.cancel();
    final at = next;
    if (_listeners == 0 || at == null) return;
    _arrival = Timer(at.difference(_now()), _changed);
  }

  void _changed() {
    notifyListeners();
    _waitForNext();
  }

  Future<void> _save() {
    final value = _boxes.isEmpty
        ? null
        : jsonEncode({
            for (final MapEntry(:key, :value) in _boxes.entries)
              key: {
                'readAt': ?value.readAt?.millisecondsSinceEpoch,
                'messages': [
                  for (final message in value.messages)
                    {
                      'id': message.id,
                      'at': message.at.millisecondsSinceEpoch,
                      'text': message.text,
                    },
                ],
              },
          });
    _changed();
    return _writes = _writes.catchError((_) {}).then((_) async {
      value == null
          ? await _preferences.remove(_key)
          : await _preferences.setString(_key, value);
    });
  }

  Map<String, _Box> _load() {
    try {
      final stored = jsonDecode(_preferences.getString(_key) ?? '{}') as Map;
      return {
        for (final MapEntry(:key, :value) in stored.entries)
          key as String: (
            messages: [
              for (final message in value['messages'] as List)
                (
                  id: message['id'] as int,
                  at: DateTime.fromMillisecondsSinceEpoch(message['at'] as int),
                  text: message['text'] as String,
                ),
            ],
            readAt: switch (value['readAt']) {
              final int at => DateTime.fromMillisecondsSinceEpoch(at),
              _ => null,
            },
          ),
      };
    } on Object {
      return {};
    }
  }
}

typedef _Box = ({List<BriefingMessage> messages, DateTime? readAt});
