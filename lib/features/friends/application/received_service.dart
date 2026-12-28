import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../app/coalescing_runner.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/domain/event_category.dart';
import '../data/friends_api.dart';
import '../domain/friend_calendar.dart';
import 'friends_service.dart';

/// Null when this build has no friend server.
final receivedServiceProvider = Provider<ReceivedService?>((ref) {
  final friends = ref.watch(friendsServiceProvider);
  if (friends == null) return null;
  final service = ReceivedService(
    friends: friends,
    file: () async => File(
      p.join(
        (await getApplicationSupportDirectory()).path,
        'friend_calendars.json',
      ),
    ),
  );
  ref.onDispose(service.dispose);
  return service;
});

final friendCalendarsProvider = Provider<List<FriendCalendar>>((ref) {
  final calendars = ref.watch(receivedServiceProvider)?.calendars;
  if (calendars == null) return const [];
  calendars.addListener(ref.invalidateSelf);
  ref.onDispose(() => calendars.removeListener(ref.invalidateSelf));
  return calendars.value;
});

/// One for each friend who shares an event, to show or hide them.
final friendCategoriesProvider = Provider<List<EventCategory>>(
  (ref) => [
    for (final calendar in ref.watch(friendCalendarsProvider))
      if (calendar.events.isNotEmpty) calendar.category,
  ],
);

/// The events of friends in a range, for the calendar only.
final receivedEventsProvider =
    Provider<List<CalendarEvent> Function(DateTime start, DateTime end)>((ref) {
      final calendars = ref.watch(friendCalendarsProvider);
      if (calendars.isEmpty) return (_, _) => const [];
      ref.watch(appSettingsProvider.select((settings) => settings.language));
      final busy = AppLocalizations(appLocale(ref)).text('바쁨');
      return (start, end) => [
        for (final calendar in calendars)
          for (final event in calendar.events)
            ...event.inRange(start, end, busy: busy),
      ];
    });

/// Fetches what friends share with the user and keeps it beside the calendar.
///
/// It is not the user's: it stays out of the event database and of Drive, and
/// is removed with the session it was read with.
class ReceivedService {
  ReceivedService({
    required FriendsService friends,
    required Future<File> Function() file,
  }) : _friends = friends,
       _file = file {
    friends.onForgotten = () {
      if (_disposed) return;
      _forgotten = true;
      calendars.value = const [];
      unawaited(sync());
    };
    friends.onRemoved = (uid) {
      if (_disposed) return;
      _removed.add(uid);
      calendars.value = [
        for (final calendar in calendars.value)
          if (calendar.uid != uid) calendar,
      ];
      _unsaved = true;
      unawaited(sync());
    };
  }

  final FriendsService _friends;
  final Future<File> Function() _file;
  var _restored = false;
  var _disposed = false;

  /// The session ended: what a running pass still fetches belongs to it, and
  /// the next pass first removes what is stored.
  var _forgotten = false;

  /// Friends removed since the running pass asked the server, whose answer may
  /// still have them.
  final _removed = <String>{};

  /// [calendars] is newer than the file.
  var _unsaved = false;

  final calendars = ValueNotifier<List<FriendCalendar>>(const []);

  void dispose() {
    _disposed = true;
    _friends.onForgotten = null;
    _friends.onRemoved = null;
    calendars.dispose();
  }

  /// Fetches what changed. It never fails: without the server the last known
  /// events stay, and the next start or return to the app tries again.
  Future<void> sync() => _runner.request();

  late final _runner = CoalescingRunner(() async {
    try {
      if (_forgotten) {
        await _clear();
        _forgotten = false;
      }
      if (!await _friends.signedIn()) return await _clear();
      if (!_restored) await _restore();
      try {
        await _fetch();
      } finally {
        // A removed friend leaves the file without the server too.
        if (_unsaved && !_forgotten && !_disposed) await _save();
      }
    } on FriendsException catch (error) {
      if (error.code == FriendsException.unauthorized) await _clear();
    } on Object catch (error) {
      // The kind only: the text may quote event contents.
      debugPrint('Shared events could not be kept: ${error.runtimeType}');
    }
  });

  Future<void> _fetch() async {
    _removed.clear();
    final known = {for (final item in calendars.value) item.uid: item};
    final next = <FriendCalendar>[];
    var changed = false;
    for (final (:person, :tag) in await _friends.received()) {
      final before = known.remove(person.uid);
      if (before != null &&
          before.tag == tag &&
          before.nickname == person.nickname) {
        next.add(before);
        continue;
      }
      changed = true;
      var share = (tag: tag, items: before?.items ?? const []);
      if (before?.tag != tag) {
        try {
          share = await _friends.receivedItems(person.uid);
        } on FriendsException catch (error) {
          if (error.code == FriendsException.notFriends) continue;
          if (error.code == FriendsException.unauthorized) rethrow;
          if (before == null) continue;
          // With the old tag, so that the next pass asks again.
          share = (tag: before.tag, items: before.items);
        }
      }
      next.add(
        FriendCalendar(
          uid: person.uid,
          nickname: person.nickname,
          tag: share.tag,
          items: share.items,
        ),
      );
    }
    if (_forgotten || _disposed) return;
    if (changed || known.isNotEmpty) {
      calendars.value = [
        for (final calendar in next)
          if (!_removed.contains(calendar.uid)) calendar,
      ];
      _unsaved = true;
    }
  }

  Future<void> _save() async {
    _unsaved = false;
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      // Moved into place, so that a crash leaves the old or the new one.
      final part = File('${file.path}.part');
      await part.writeAsString(jsonEncode(calendars.value), flush: true);
      await part.rename(file.path);
    } on Object catch (error) {
      _unsaved = true;
      // The kind only: the text may quote event contents.
      debugPrint('Shared events could not be kept: ${error.runtimeType}');
    }
  }

  Future<void> _restore() async {
    _restored = true;
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final stored = [
        for (final item in jsonDecode(await file.readAsString()) as List)
          FriendCalendar.fromJson(item),
      ];
      if (_forgotten || _disposed) return;
      calendars.value = [
        for (final calendar in stored)
          if (!_removed.contains(calendar.uid)) calendar,
      ];
    } on Object {
      // Everything is fetched again, and replaces the file.
      _unsaved = true;
    }
  }

  Future<void> _clear() async {
    _restored = true;
    if (_disposed) return;
    calendars.value = const [];
    final file = await _file();
    if (await file.exists()) await file.delete();
    _unsaved = false;
  }
}
