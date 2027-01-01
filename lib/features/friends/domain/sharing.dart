import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../../core/calendar/detached_occurrence_id.dart';
import '../../../core/sync/sync_version.dart';
import '../../events/data/recurrence_expander.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/domain/event_category.dart';
import '../../events/domain/event_deletion.dart';
import '../../events/domain/recurrence_rule.dart';

/// The most excluded dates the server takes for one event.
const _maxExcluded = 20000;

/// How long after its end an event stays shared.
const _keptAfterEnd = Duration(days: 30);

/// What a friend sees of an event: only its time, or its title and the
/// selected fields too.
class ShareRule {
  const ShareRule({
    this.detail = false,
    this.location = true,
    this.memo = false,
    this.url = false,
  });

  final bool detail;
  final bool location;
  final bool memo;
  final bool url;

  static ShareRule fromJson(Object? value) {
    final json = value! as Map<String, Object?>;
    return ShareRule(
      detail: json['level'] == 'detail',
      location: json['location']! as bool,
      memo: json['memo']! as bool,
      url: json['url']! as bool,
    );
  }

  Map<String, Object?> toJson() => {
    'level': detail ? 'detail' : 'busy',
    'location': location,
    'memo': memo,
    'url': url,
  };

  ShareRule copyWith({bool? detail, bool? location, bool? memo, bool? url}) =>
      ShareRule(
        detail: detail ?? this.detail,
        location: location ?? this.location,
        memo: memo ?? this.memo,
        url: url ?? this.url,
      );
}

/// What one friend sees. Categories and events are named by [ShareGrant.key].
class ShareSettings {
  const ShareSettings({
    this.categories = const {},
    this.rule = const ShareRule(),
    this.included = const {},
    this.hidden = const {},
  });

  /// Every event in these is shared under [rule], future ones too.
  final Set<String> categories;
  final ShareRule rule;

  /// Events shared one by one, each under its own rule.
  final Map<String, ShareRule> included;

  /// Events that this friend never sees.
  final Set<String> hidden;

  bool get sharesNothing => categories.isEmpty && included.isEmpty;

  static ShareSettings fromJson(Object? value) {
    final json = value! as Map<String, Object?>;
    return ShareSettings(
      categories: (json['categories']! as List).cast<String>().toSet(),
      rule: ShareRule.fromJson(json['rule']),
      included: {
        for (final MapEntry(:key, :value)
            in (json['included']! as Map<String, Object?>).entries)
          key: ShareRule.fromJson(value),
      },
      hidden: (json['hidden']! as List).cast<String>().toSet(),
    );
  }

  Map<String, Object?> toJson() => {
    'categories': categories.toList(),
    'rule': rule.toJson(),
    'included': {
      for (final MapEntry(:key, :value) in included.entries)
        key: value.toJson(),
    },
    'hidden': hidden.toList(),
  };

  /// What is set for the event [key] itself, to tell whether it changed.
  String ownSetting(String key) =>
      hidden.contains(key) ? 'hidden' : jsonEncode(included[key]?.toJson());

  ShareSettings copyWith({Set<String>? categories, ShareRule? rule}) =>
      ShareSettings(
        categories: categories ?? this.categories,
        rule: rule ?? this.rule,
        included: included,
        hidden: hidden,
      );

  /// With [key] shared under [rule], hidden, or, with neither, left to its
  /// category.
  ShareSettings withEvent(String key, {ShareRule? rule, bool hide = false}) =>
      ShareSettings(
        categories: categories,
        rule: this.rule,
        included: {
          for (final entry in included.entries)
            if (entry.key != key) entry.key: entry.value,
          key: ?rule,
        },
        hidden: {...hidden.where((other) => other != key), if (hide) key},
      );
}

/// The settings for one friend as the server has them.
class ShareGrant {
  const ShareGrant({
    required this.uid,
    required this.salt,
    this.version = 0,
    this.rev = 0,
    this.settings = const ShareSettings(),
  });

  /// Not on the server yet: nothing is shared with a new friend.
  factory ShareGrant.none(String uid) {
    final random = Random.secure();
    return ShareGrant(
      uid: uid,
      salt: [
        for (var i = 0; i < 32; i++)
          random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join(),
    );
  }

  final String uid;

  /// Another one for each friend, so two friends cannot find out by comparing
  /// what they received that it is the same event.
  final String salt;
  final int version;
  final int rev;
  final ShareSettings settings;

  static ShareGrant fromJson(Object? value) {
    final json = value! as Map<String, Object?>;
    return ShareGrant(
      uid: json['uid']! as String,
      salt: json['salt']! as String,
      version: json['version']! as int,
      rev: json['rev']! as int,
      settings: ShareSettings.fromJson(json['settings']),
    );
  }

  /// The names the server knows an event and a category by.
  String eventKey(String id) => _key('event:$id');
  String categoryKey(String id) => _key('category:$id');

  /// Stands among the categories for every one of them, future ones too.
  String get allCategoriesKey => _key('all');

  bool sharesCategory(String id) =>
      settings.categories.contains(allCategoriesKey) ||
      settings.categories.contains(categoryKey(id));

  String _key(String name) => Hmac(
    sha256,
    utf8.encode(salt),
  ).convert(utf8.encode(name)).toString().substring(0, 32);
}

/// Times are in microseconds: a change can be just one after the change before
/// it, when a clock is behind.
typedef UploadedItem = ({int time, String hash});

/// What the server has of a grant. It takes no version of an item in [gone] that
/// is as old as the time there: the item was deleted, or is not shared any more.
typedef UploadedShare = ({
  int version,
  int rev,
  Map<String, UploadedItem> items,
  Map<String, int> gone,
});

/// School and system events are not the user's own to share.
bool isShareable(CalendarEvent event) =>
    !event.isDeleted &&
    event.lms == null &&
    !event.id.startsWith('lms:') &&
    !event.holiday &&
    !event.systemEvent &&
    event.category.id != EventCategory.holiday.id;

/// Whether [event] still has a date that a friend gets.
bool isInSharedPeriod(CalendarEvent event, DateTime now) {
  final rule = event.recurrence;
  var end = event.endAt;
  if (rule.isRepeating) {
    if (rule.until == null && rule.count == null) return true;
    end = RecurrenceExpander().lastPlannedEnd(event);
  }
  return end.isAfter(now.subtract(_keptAfterEnd));
}

/// Finds the rule for each event of [grant].
class ShareResolver {
  ShareResolver(this.grant, this._parents, this._events);

  final ShareGrant grant;

  /// From [splitParents].
  final Map<String, String> _parents;
  final List<CalendarEvent> _events;

  /// Whether a hidden event can be one that repeats.
  late final bool _hidesSeries = () {
    if (grant.settings.hidden.isEmpty) return false;
    final single = {
      for (final event in _events)
        if (!event.recurrence.isRepeating) grant.eventKey(event.id),
    };
    return !single.containsAll(grant.settings.hidden);
  }();

  /// Null when the friend does not see [event]. [inherited] leaves out what is
  /// set for [event] itself.
  ({ShareRule rule, List<String> of})? resolve(
    CalendarEvent event, {
    bool inherited = false,
  }) {
    if (!isShareable(event)) return null;
    final settings = grant.settings;
    final ancestors = _ancestors(event.id);
    final of = [for (final id in ancestors) grant.eventKey(id)];
    for (final key in [if (!inherited) grant.eventKey(event.id), ...of]) {
      if (settings.hidden.contains(key)) return null;
      final rule = settings.included[key];
      if (rule != null) return (rule: rule, of: of);
    }
    // Split off a series that is not known any more. It can be a hidden one, so
    // its category alone does not show it.
    if (_hidesSeries && isDetachedId(ancestors.lastOrNull ?? event.id)) {
      return null;
    }
    return grant.sharesCategory(event.category.id)
        ? (rule: settings.rule, of: of)
        : null;
  }

  /// Nearest first; as many as the server takes.
  List<String> _ancestors(String id) {
    final found = <String>{};
    var parent = _parents[id];
    while (parent != null &&
        parent != id &&
        found.length < 100 &&
        found.add(parent)) {
      parent = _parents[parent];
    }
    return found.toList();
  }
}

/// The repeating event that each event was split off, by the ids of both.
///
/// Completing or moving one day of a series makes it an event with an id of
/// its own. Without its series, a hidden one would show that day through its
/// category, and one shared by itself would lose it.
///
/// The ids follow from the dates the series leaves out, and moving the series
/// changes those. So what was found before goes in as [remembered] and stays.
Future<Map<String, String>> splitParents(
  List<CalendarEvent> events,
  Iterable<EventDeletion> deletions, {
  Map<String, String> remembered = const {},
}) async {
  final known = {
    for (final event in events) event.id,
    for (final deletion in deletions) deletion.id,
  };
  final parents = {
    for (final MapEntry(:key, :value) in remembered.entries)
      if (known.contains(key)) key: value,
  };
  for (final series in events) {
    if (!series.recurrence.isRepeating) continue;
    for (final day in _splitDays(series)) {
      final ids = await _firstSplitIds(series, day);
      for (final (index, first) in ids.indexed) {
        // Later splits of the same day are numbered without a gap (#1355).
        var id = first;
        for (var number = 2; known.contains(id); number++) {
          if (id != series.id) parents.putIfAbsent(id, () => series.id);
          id = _splitIds(series, day, number).elementAt(index);
        }
      }
    }
  }
  // Moving a series can split off one more day of it (#1504).
  for (final id in [
    for (final event in events)
      if (event.recurrence.isRepeating) event.id,
    ...parents.keys,
  ]) {
    final shifted = shiftedDayId(id);
    if (known.contains(shifted)) parents.putIfAbsent(shifted, () => id);
  }
  return parents;
}

/// The occurrences of [series] that can have become events of their own.
Set<DateTime> _splitDays(CalendarEvent series) {
  final rule = series.recurrence;
  final start = series.startAt;
  final expander = RecurrenceExpander();
  final until = rule.until;
  return {
    for (final day in rule.excludedDates)
      DateTime(
        day.year,
        day.month,
        day.day,
        start.hour,
        start.minute,
        start.second,
        start.millisecond,
        start.microsecond,
      ),
    // '이후 일정' from the first occurrence deletes the series it replaces.
    if (series.isDeleted) expander.atNextOccurrence(series, start).startAt,
    // Otherwise it ends the series before the day that goes on elsewhere.
    if (until != null)
      expander
          .atNextOccurrence(
            series.copyWith(
              recurrence: rule.copyWith(clearUntil: true, clearCount: true),
            ),
            DateTime(until.year, until.month, until.day + 1),
          )
          .startAt,
  };
}

Iterable<String> _splitIds(CalendarEvent series, DateTime day, int number) =>
    legacyCompletionIds(
      series.id,
      day,
      seriesStart: series.startAt,
      number: number,
    ).followedBy(
      detachedOccurrenceIds(
        series.id,
        day,
        seriesStart: series.startAt,
        number: number,
      ),
    );

final _firstSplitIdsOf = <(String, DateTime, DateTime), List<String>>{};

/// The ids of the first split. They are kept, and made a day at a time: two
/// hundred hashes for each day of a long series must not hold up a frame.
Future<List<String>> _firstSplitIds(CalendarEvent series, DateTime day) async {
  final key = (series.id, series.startAt, day);
  var ids = _firstSplitIdsOf[key];
  if (ids == null) {
    await Future<void>.delayed(Duration.zero);
    ids = _firstSplitIdsOf[key] = _splitIds(series, day, 1).toList();
  }
  return ids;
}

/// What the friend gets of [event]. Only what [rule] allows is put in; the
/// category, reminders, completion and ids never are.
Map<String, Object?> sharedContent(
  CalendarEvent event,
  ShareRule rule, {
  required String? timeZone,
}) {
  final normalized = event.normalizeAllDayBounds();
  final recurrence = normalized.recurrence;
  String? text(bool shown, String? value, int limit) {
    final trimmed = value?.trim() ?? '';
    if (!rule.detail || !shown || trimmed.isEmpty) return null;
    return trimmed.substring(0, min(limit, trimmed.length));
  }

  // Half an address opens something else.
  final url = text(rule.url, normalized.url, 1 << 20);
  return {
    if (normalized.allDay) ...{
      'startDate': _date(normalized.startAt),
      'endDate': _date(normalized.endAt),
    } else ...{
      'startAt': normalized.startAt.toUtc().toIso8601String(),
      'endAt': normalized.endAt.toUtc().toIso8601String(),
      // Repeats follow the owner's clock through daylight saving.
      if (recurrence.isRepeating) 'timeZone': ?timeZone,
    },
    if (recurrence.isRepeating) 'recurrence': _recurrence(recurrence),
    if (rule.detail) 'title': text(true, normalized.title, 300) ?? '',
    'location': ?text(rule.location, normalized.location, 300),
    'memo': ?text(rule.memo, normalized.memo, 2000),
    if (url != null && url.length <= 2000) 'url': url,
  };
}

Map<String, Object?> _recurrence(RecurrenceRule rule) {
  // The original text of an imported rule can hold what is not shown here.
  final details = RecurrenceRule(
    byDay: rule.byDay,
    byMonthDay: rule.byMonthDay,
    byMonth: rule.byMonth,
    bySetPos: rule.bySetPos,
    weekStart: rule.weekStart,
  ).detailsJson;
  return {
    'frequency': rule.frequency.name,
    'interval': max(1, rule.interval),
    if (rule.until case final until?) 'until': _date(until),
    'count': ?rule.count,
    'anchorDay': ?rule.anchorDay,
    if (rule.excludedDates.isNotEmpty)
      'excluded': [for (final day in rule.excludedDates) _date(day)]..sort(),
    'details': ?details,
  };
}

String _date(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

typedef SharedItem = ({
  int time,
  String hash,
  List<String> of,
  Map<String, Object?> content,
});

/// What this device knows about [ShareResolver.grant]: the items the friend
/// should have, and for each other event known here the time it was last
/// changed, whether it was deleted, and whether another device may still have
/// an older version of it that is shared.
class ShareState {
  ShareState(
    ShareResolver resolver,
    Iterable<CalendarEvent> events,
    Iterable<EventDeletion> deletions, {
    required this.now,
    required String? timeZone,
  }) {
    final grant = resolver.grant;
    for (final deletion in deletions) {
      _absent[grant.eventKey(deletion.id)] = (
        time: deletion.deletedAt.microsecondsSinceEpoch,
        gone: deletion.lmsOwnerId == null,
        told: deletion.lmsOwnerId == null,
      );
    }
    for (final event in events) {
      final key = grant.eventKey(event.id);
      final time = eventChangedAt(event).microsecondsSinceEpoch;
      final shared = resolver.resolve(event);
      if (shared == null || !isInSharedPeriod(event, now)) {
        final gone = event.isDeleted && event.lms == null;
        _absent[key] = (time: time, gone: gone, told: gone || _hadOlder(event));
        continue;
      }
      if (event.recurrence.excludedDates.length > _maxExcluded) {
        // Without all of them the friend would see dates that are not there.
        incomplete = true;
        _absent[key] = (time: time, gone: false, told: _hadOlder(event));
        continue;
      }
      _absent.remove(key);
      final content = sharedContent(event, shared.rule, timeZone: timeZone);
      items[key] = (
        time: time,
        hash: _hash([shared.of, content]),
        of: shared.of,
        content: content,
      );
    }
  }

  final DateTime now;

  /// Not for school and system events, which were never shared, nor for one
  /// that did not change since it was made: an import has many of those.
  static bool _hadOlder(CalendarEvent event) =>
      event.lms == null &&
      !event.id.startsWith('lms:') &&
      !event.holiday &&
      !event.systemEvent &&
      eventChangedAt(event).isAfter(event.createdAt);

  /// Whether an event could not be shared as it is, and so is left out.
  var incomplete = false;

  final items = <String, SharedItem>{};
  final _absent = <String, ({int time, bool gone, bool told})>{};

  /// Equal for two states that would upload the same.
  late final String fingerprint = _hash([
    for (final key in items.keys.toList()..sort())
      [key, items[key]!.time, items[key]!.hash],
    for (final key in _absent.keys.toList()..sort())
      [key, _absent[key]!.time, _absent[key]!.gone],
  ]);

  /// The items to upload over what the server has. An older one here is left
  /// alone: another device already uploaded a newer change. A newer one goes up
  /// even when the friend sees no difference: its time keeps out older ones.
  List<Map<String, Object?>> putOver(Map<String, UploadedItem> uploaded) => [
    for (final MapEntry(:key, value: item) in items.entries)
      if (uploaded[key] case final known
          when known == null ||
              known.time < item.time ||
              known.time == item.time && known.hash != item.hash)
        {
          'id': key,
          if (item.of.isNotEmpty) 'of': item.of,
          'time': item.time,
          'hash': item.hash,
          'content': item.content,
        },
  ];

  /// The items to take away. One that this device does not know is not
  /// deleted: it can come from a device that has not synchronized with this
  /// one. A deletion, or a change that ended the sharing, is told even when the
  /// item is not there: such a device could still upload it.
  List<Map<String, Object?>> removeFrom(
    Map<String, UploadedItem> uploaded, [
    Map<String, int> gone = const {},
  ]) => [
    for (final MapEntry(:key, value: known) in uploaded.entries)
      if (_absent[key] case final absent? when known.time <= absent.time)
        {'id': key, 'time': absent.time, 'gone': absent.gone},
    for (final MapEntry(:key, value: absent) in _absent.entries)
      if (absent.told &&
          !uploaded.containsKey(key) &&
          // The server keeps out only what is older than an unshared version.
          (gone[key] ?? -1) < absent.time - (absent.gone ? 0 : 1) &&
          absent.time > _oldestDeletion)
        {'id': key, 'time': absent.time, 'gone': absent.gone},
  ];

  /// The server forgets these after 60 days.
  late final _oldestDeletion = now
      .subtract(const Duration(days: 59))
      .microsecondsSinceEpoch;
}

String _hash(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString().substring(0, 32);
