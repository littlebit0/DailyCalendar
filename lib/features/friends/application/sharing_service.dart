import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/coalescing_runner.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/settings/settings_repository.dart';
import '../../../core/sync/google_drive_sync_service.dart';
import '../../../core/time/device_time_zone.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/domain/event_category.dart';
import '../../events/domain/event_deletion.dart';
import '../../events/domain/event_repository.dart';
import '../data/friends_api.dart';
import '../domain/sharing.dart';
import 'friends_service.dart';

/// Null when this build has no friend server.
final sharingServiceProvider = Provider<SharingService?>((ref) {
  final friends = ref.watch(friendsServiceProvider);
  if (friends == null) return null;
  final database = ref.watch(databaseProvider);
  final service = SharingService(
    friends: friends,
    events: ref.watch(eventRepositoryProvider),
    settings: ref.watch(settingsRepositoryProvider),
    driveStatus: ref.watch(googleDriveSyncServiceProvider).statusNotifier,
    // Every way an event changes: here, by a synchronization or an import.
    eventChanges: database.tableUpdates(
      TableUpdateQuery.onTable(database.eventRecords),
    ),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Uploads to each friend what the user shares with them.
///
/// What a friend sees is worked out here, so what is not shared never leaves
/// the device. The server keeps nothing this device would have to remember:
/// each pass compares with what is there and sends the difference.
class SharingService {
  SharingService({
    required FriendsService friends,
    required EventRepository events,
    required SettingsRepository settings,
    required ValueListenable<GoogleDriveSyncStatus> driveStatus,
    Stream<void> eventChanges = const Stream.empty(),
    DateTime Function() now = DateTime.now,
  }) : _friends = friends,
       _events = events,
       _settings = settings,
       _driveStatus = driveStatus,
       _eventChanges = eventChanges,
       _now = now;

  static const _settle = Duration(seconds: 3);
  static const _batchBytes = 300 * 1024;
  static const _batchItems = 400;
  static const _batchRemovals = 4000;

  final FriendsService _friends;
  final EventRepository _events;
  final SettingsRepository _settings;
  final ValueListenable<GoogleDriveSyncStatus> _driveStatus;
  final Stream<void> _eventChanges;
  final DateTime Function() _now;

  StreamSubscription<void>? _changes;
  Timer? _timer;
  DateTime? _driveSyncedAt;
  var _disposed = false;

  /// What each friend had after the last pass, to skip one without a change.
  final _uploaded = <String, (int version, int rev, String fingerprint)>{};

  /// Why the last pass could not upload everything, or null.
  final failure = ValueNotifier<Object?>(null);

  /// Before Drive was read once, this device can hold events that another one
  /// changed or deleted since.
  bool get waitsForDrive =>
      _settings.dailyAccount()?.googleAccount != null &&
      _driveStatus.value.lastSyncedAt == null;

  /// Uploads now and after every later change of the events.
  void start() {
    if (_changes != null) return;
    _changes = _eventChanges.listen((_) => _schedule());
    _driveStatus.addListener(_onDrive);
    _schedule();
  }

  /// Also called when the app comes back: Siri writes events outside it.
  void resume() => _schedule();

  void dispose() {
    _disposed = true;
    unawaited(_changes?.cancel());
    if (_changes != null) _driveStatus.removeListener(_onDrive);
    _timer?.cancel();
    failure.dispose();
  }

  void _onDrive() {
    final status = _driveStatus.value;
    if (status.syncing || status.lastSyncedAt == _driveSyncedAt) return;
    _driveSyncedAt = status.lastSyncedAt;
    _schedule();
  }

  /// A series of changes, such as an import, makes one pass.
  void _schedule() {
    _timer?.cancel();
    _timer = Timer(_settle, () => unawaited(sync()));
  }

  /// Never fails; what went wrong is in [failure] and the next pass, after the
  /// next change or return to the app, tries it again.
  Future<void> sync() => _runner.request();

  late final _runner = CoalescingRunner(() async {
    Object? problem;
    try {
      // A running synchronization ends in a pass of its own.
      if (_disposed ||
          waitsForDrive ||
          _driveStatus.value.syncing ||
          !await _friends.signedIn()) {
        return;
      }
      problem = await _syncAll();
    } on Object catch (error) {
      problem = error;
    }
    if (!_disposed) failure.value = problem;
  });

  Future<Object?> _syncAll() async {
    final grants = [
      for (final grant in await _friends.grants())
        if (!grant.settings.sharesNothing) grant,
    ];
    if (grants.isEmpty) return null;
    final events = await _events.allEventsForSync();
    final deletions = await _deletions();
    final parents = await _parents(events, deletions);
    final now = _now();
    final timeZone = deviceTimeZoneName(
      starts: [
        for (final event in events)
          if (event.recurrence.isRepeating &&
              !event.allDay &&
              isShareable(event))
            event.startAt,
      ],
    );
    Object? problem;
    for (final grant in grants) {
      try {
        final state = ShareState(
          ShareResolver(grant, parents, events),
          events,
          deletions,
          now: now,
          timeZone: timeZone,
        );
        await _upload(grant, state);
        if (state.incomplete) {
          problem = const FriendsException(FriendsException.shareFull);
        }
      } on FriendsException catch (error) {
        switch (error.code) {
          case FriendsException.network || FriendsException.unauthorized:
            rethrow;
          case FriendsException.grantChanged:
            // Changed on another device, or here a moment ago.
            _schedule();
          case FriendsException.notFriends:
            break;
          default:
            problem = error;
        }
      }
    }
    return problem;
  }

  Future<List<EventDeletion>> _deletions() async => switch (_events) {
    final EventSyncMaintenance store => await store.deletionRecords(),
    _ => const [],
  };

  Future<void> _upload(ShareGrant grant, ShareState state) async {
    final same = (grant.version, grant.rev, state.fingerprint);
    if (_uploaded[grant.uid] == same) return;
    final share = await _friends.uploadedItems(grant.uid);
    if (share.version != grant.version) {
      throw const FriendsException(FriendsException.grantChanged);
    }
    var rev = grant.rev;
    // First, so that a full share has room for what comes.
    final remove = state.removeFrom(share.items, share.gone);
    for (var i = 0; i < remove.length; i += _batchRemovals) {
      rev = await _friends.upload(
        grant,
        remove: remove.skip(i).take(_batchRemovals).toList(),
      );
    }
    var batch = <Map<String, Object?>>[];
    var bytes = 0;
    for (final item in state.putOver(share.items)) {
      final size = utf8.encode(jsonEncode(item)).length;
      if (batch.length == _batchItems || bytes + size > _batchBytes) {
        rev = await _friends.upload(grant, put: batch);
        batch = [];
        bytes = 0;
      }
      batch.add(item);
      bytes += size;
    }
    if (batch.isNotEmpty) rev = await _friends.upload(grant, put: batch);
    _uploaded[grant.uid] = (grant.version, rev, state.fingerprint);
  }

  /// The settings for [uid]; a new friend gets nothing yet.
  Future<ShareGrant> grantFor(String uid) async =>
      (await _friends.grants())
          .where((grant) => grant.uid == uid)
          .firstOrNull ??
      ShareGrant.none(uid);

  Future<Map<String, ShareGrant>> grants() async => {
    for (final grant in await _friends.grants()) grant.uid: grant,
  };

  /// Saves [change] of [grant]'s settings and uploads what follows from it.
  ///
  /// When another device changed them meanwhile, [change] is made to those. So
  /// it changes only what the user did, and throws
  /// [FriendsException.grantChanged] when that no longer fits.
  Future<ShareGrant> save(
    ShareGrant grant,
    ShareSettings Function(ShareGrant grant) change,
  ) async {
    ShareGrant saved;
    try {
      saved = await _friends.saveGrant(grant, change(grant));
    } on FriendsException catch (error) {
      if (error.code != FriendsException.grantChanged) rethrow;
      final latest = await grantFor(grant.uid);
      saved = await _friends.saveGrant(latest, change(latest));
    }
    unawaited(sync());
    return saved;
  }

  Future<List<ShareResolver>> resolvers(Iterable<ShareGrant> grants) async {
    final events = await _events.allEventsForSync();
    final parents = await _parents(events, await _deletions());
    return [for (final grant in grants) ShareResolver(grant, parents, events)];
  }

  Future<Map<String, String>> _parents(
    List<CalendarEvent> events,
    List<EventDeletion> deletions,
  ) async {
    final remembered = _settings.splitParents();
    final parents = await splitParents(
      events,
      deletions,
      remembered: remembered,
    );
    if (!mapEquals(parents, remembered)) {
      await _settings.saveSplitParents(parents);
    }
    return parents;
  }

  /// The events that sharing [category], or everything when it is null, shows a
  /// friend now, soonest first.
  Future<List<CalendarEvent>> shareableIn(EventCategory? category) async =>
      _current(await _events.allEventsForSync())
          .where(
            (event) => category == null || event.category.id == category.id,
          )
          .toList();

  /// The events that [grant] shares one by one and the ones it hides.
  Future<({List<CalendarEvent> included, List<CalendarEvent> hidden})> listed(
    ShareGrant grant,
  ) async {
    final events = _current(await _events.allEventsForSync());
    final settings = grant.settings;
    return (
      included: [
        for (final event in events)
          if (settings.included.containsKey(grant.eventKey(event.id))) event,
      ],
      hidden: [
        for (final event in events)
          if (settings.hidden.contains(grant.eventKey(event.id))) event,
      ],
    );
  }

  List<CalendarEvent> _current(List<CalendarEvent> events) {
    final now = _now();
    return events
        .where((event) => isShareable(event) && isInSharedPeriod(event, now))
        .toList()
      ..sort((a, b) => a.startAt.compareTo(b.startAt));
  }
}
