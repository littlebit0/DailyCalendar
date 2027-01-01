import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_ui.dart';
import '../../events/domain/event_category.dart';
import '../application/friends_service.dart';
import '../application/sharing_service.dart';
import '../data/friends_api.dart';
import '../domain/sharing.dart';
import 'friends_failure.dart';
import 'sharing_pages.dart';

/// Who sees an event that is being added. It outlives the editor, so what was
/// chosen is still there when a failed save opens the editor again.
class NewEventSharing extends ChangeNotifier {
  NewEventSharing._(this._friends, this._sharing) {
    unawaited(_load());
  }

  /// Null when this build has no friend server.
  static NewEventSharing? of(
    FriendsService? friends,
    SharingService? sharing,
  ) => friends == null || sharing == null
      ? null
      : NewEventSharing._(friends, sharing);

  final FriendsService _friends;
  final SharingService _sharing;

  List<(Person, ShareGrant)> _shown = const [];
  Object? _failure;

  /// By friend; one that is missing follows the category.
  final _chosen = <String, bool>{};

  /// By friend and event: what an earlier try may have stored already.
  final _tried = <(String, String)>{};

  static final _unset = const ShareSettings().ownSetting('');

  Future<void> _load() async {
    try {
      if (!await _friends.signedIn()) return;
      final (_, lists) = await _friends.load();
      final grants = await _sharing.grants();
      _shown = [
        for (final friend in lists.friends)
          (friend, grants[friend.uid] ?? ShareGrant.none(friend.uid)),
      ];
      _failure = null;
    } on Object catch (error) {
      _failure = switch (error) {
        FriendsException(code: FriendsException.unauthorized) => null,
        _ => error,
      };
    }
    notifyListeners();
  }

  bool _shares(ShareGrant grant, EventCategory category) =>
      _chosen[grant.uid] ?? grant.sharesCategory(category.id);

  void _choose(String uid, bool shared) {
    _chosen[uid] = shared;
    notifyListeners();
  }

  void _chooseAll(EventCategory category, bool shared) {
    _chosen.clear();
    // On again means what the category does, or everyone when that is nobody.
    if (!shared ||
        !_shown.any((friend) => friend.$2.sharesCategory(category.id))) {
      for (final (friend, _) in _shown) {
        _chosen[friend.uid] = shared;
      }
    }
    notifyListeners();
  }

  /// Call before the event [id] is stored: once it is, any device may upload
  /// it. When this throws, the event must not be stored, and the next try takes
  /// another [id]: something may have been saved for this one.
  Future<void> save(String id, EventCategory category) async {
    try {
      // Another device can have changed what the category does since the editor
      // opened, and a choice made here holds all the same.
      final latest = _chosen.isEmpty && _tried.isEmpty
          ? const <String, ShareGrant>{}
          : await _sharing.grants();
      for (final (_, shown) in _shown) {
        final chosen = _chosen[shown.uid];
        final grant = latest[shown.uid] ?? shown;
        bool own(ShareGrant grant) =>
            chosen != null &&
            (chosen != grant.sharesCategory(category.id) ||
                // The category can show more by now than the editor said.
                chosen &&
                    !mapEquals(
                      grant.settings.rule.toJson(),
                      shown.settings.rule.toJson(),
                    ));
        // The app can have stopped between an earlier try and storing the event.
        final left = grant.settings.ownSetting(grant.eventKey(id)) != _unset;
        if (!own(grant) && !left && !_tried.contains((grant.uid, id))) continue;
        _tried.add((grant.uid, id));
        try {
          await _sharing.save(
            grant,
            (latest) => latest.settings.withEvent(
              latest.eventKey(id),
              // As the editor showed it.
              rule: own(latest) && chosen! ? shown.settings.rule : null,
              hide: own(latest) && !chosen!,
            ),
          );
        } on FriendsException catch (error) {
          // Then there is nobody to see it.
          if (error.code != FriendsException.notFriends) rethrow;
        }
      }
      _failure = null;
    } on Object catch (error) {
      _failure = error;
      notifyListeners();
      rethrow;
    }
  }
}

/// Turns sharing the new event on and off, for each friend.
class NewEventSharingField extends StatelessWidget {
  const NewEventSharingField({
    required this.sharing,
    required this.category,
    super.key,
  });

  final NewEventSharing sharing;
  final EventCategory category;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sharing,
    builder: (context, _) {
      final failure = sharing._failure;
      final friends = sharing._shown;
      if (friends.isEmpty && failure == null) return const SizedBox.shrink();
      final shown = [
        for (final (friend, grant) in friends)
          if (sharing._shares(grant, category)) (friend, grant),
      ];
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: DailyFieldGroup(
          children: [
            if (failure != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(friendsFailureText(context, failure)),
                trailing: friends.isEmpty
                    ? TextButton(
                        onPressed: () => unawaited(sharing._load()),
                        child: Text(context.tr('다시 시도')),
                      )
                    : null,
              ),
            if (friends.isNotEmpty)
              SwitchListTile(
                key: const ValueKey('event-sharing'),
                value: shown.isNotEmpty,
                onChanged: (value) => sharing._chooseAll(category, value),
                title: Text(context.tr('친구에게 공유')),
                subtitle: Text(
                  shown.isEmpty
                      ? context.tr('공유 안 함')
                      : friends.length == 1
                      ? '${shown.single.$1.nickname} · '
                            '${shareRuleLabel(context, shown.single.$2.settings.rule)}'
                      : shown.map((friend) => friend.$1.nickname).join(', '),
                ),
                contentPadding: EdgeInsets.zero,
              ),
            if (friends.length > 1 && shown.isNotEmpty)
              for (final (friend, grant) in friends)
                CheckboxListTile(
                  key: ValueKey('event-sharing-${friend.uid}'),
                  value: sharing._shares(grant, category),
                  onChanged: (value) => sharing._choose(friend.uid, value!),
                  title: Text(friend.nickname),
                  subtitle: Text(shareRuleLabel(context, grant.settings.rule)),
                  contentPadding: EdgeInsets.zero,
                ),
          ],
        ),
      );
    },
  );
}
