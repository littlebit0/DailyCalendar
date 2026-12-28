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

  String _key(String name) => Hmac(
    sha256,
    utf8.encode(salt),
  ).convert(utf8.encode(name)).toString().substring(0, 32);
}

typedef UploadedItem = ({int time, String hash});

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

/// Finds the rule for each event of [grant], the ones that were split off a
/// repeating event included.
class ShareResolver {
  ShareResolver._(this.grant, this._origins);

  final ShareGrant grant;

  /// The listed event that an event was split off, by the ids of both.
  final Map<String, String> _origins;

  /// Completing or moving one day of a series makes it an event with an id of
  /// its own. Without its origin a hidden series would show that day through
  /// its category, and one shared by itself would lose it.
  static Future<ShareResolver> of(
    ShareGrant grant,
    List<CalendarEvent> events,
  ) async {
    final settings = grant.settings;
    final origins = <String, String>{};
    if (settings.included.isEmpty && settings.hidden.isEmpty) {
      return ShareResolver._(grant, origins);
    }
    final byId = {for (final event in events) event.id: event};
    for (final root in events) {
      final key = grant.eventKey(root.id);
      if (!settings.included.containsKey(key) &&
          !settings.hidden.contains(key)) {
        continue;
      }
      // A split series can be split again.
      final series = [root];
      while (series.isNotEmpty) {
        for (final id in await _splitIds(series.removeLast())) {
          final split = byId[id];
          if (split == null || id == root.id || origins.containsKey(id)) {
            continue;
          }
          origins[id] = root.id;
          series.add(split);
        }
      }
    }
    return ShareResolver._(grant, origins);
  }

  /// Null when the friend does not see [event]. [inherited] leaves out what is
  /// set for [event] itself.
  ({ShareRule rule, String? of})? resolve(
    CalendarEvent event, {
    bool inherited = false,
  }) {
    if (!isShareable(event)) return null;
    final settings = grant.settings;
    final origin = _origins[event.id];
    for (final id in [if (!inherited) event.id, ?origin]) {
      final key = grant.eventKey(id);
      if (settings.hidden.contains(key)) return null;
      final rule = settings.included[key];
      if (rule != null) return (rule: rule, of: id == event.id ? null : key);
    }
    return settings.categories.contains(grant.categoryKey(event.category.id))
        ? (rule: settings.rule, of: null)
        : null;
  }
}

final _splitIdsOfDay = <(String, DateTime), List<String>>{};

/// Every id that an event split off [series] can have.
Future<List<String>> _splitIds(CalendarEvent series) async {
  final rule = series.recurrence;
  if (!rule.isRepeating) return const [];
  final start = series.startAt;
  final expander = RecurrenceExpander();
  final until = rule.until;
  final days = {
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
  final ids = <String>[];
  for (final day in days) {
    var found = _splitIdsOfDay[(series.id, day)];
    if (found == null) {
      // Hundreds of hashes a day: a long series must not hold up a frame.
      await Future<void>.delayed(Duration.zero);
      final split = [
        for (final number in const [1, 2]) ...[
          ...detachedOccurrenceIds(
            series.id,
            day,
            seriesStart: start,
            number: number,
          ),
          legacyCompletionId(series.id, day, number: number),
        ],
      ];
      found = _splitIdsOfDay[(series.id, day)] = [
        ...split,
        ...split.map(shiftedDayId),
      ];
    }
    ids.addAll(found);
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
  final excluded = [...rule.excludedDates]..sort();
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
    if (excluded.isNotEmpty)
      'excluded': [
        for (final day in excluded.skip(max(0, excluded.length - 2000)))
          _date(day),
      ],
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
  String? of,
  Map<String, Object?> content,
});

/// What this device knows about [ShareResolver.grant]: the items the friend
/// should have, and for each other event known here the time it was last
/// changed and whether it was deleted.
class ShareState {
  ShareState(
    ShareResolver resolver,
    Iterable<CalendarEvent> events,
    Iterable<EventDeletion> deletions, {
    required DateTime now,
    required String? timeZone,
  }) {
    final grant = resolver.grant;
    for (final deletion in deletions) {
      _absent[grant.eventKey(deletion.id)] = (
        time: deletion.deletedAt.millisecondsSinceEpoch,
        gone: true,
      );
    }
    for (final event in events) {
      final key = grant.eventKey(event.id);
      final time = eventChangedAt(event).millisecondsSinceEpoch;
      final shared = resolver.resolve(event);
      if (shared == null || !isInSharedPeriod(event, now)) {
        _absent[key] = (time: time, gone: event.isDeleted);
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

  final items = <String, SharedItem>{};
  final _absent = <String, ({int time, bool gone})>{};

  /// Equal for two states that would upload the same.
  late final String fingerprint = _hash([
    for (final key in items.keys.toList()..sort())
      [key, items[key]!.time, items[key]!.hash],
    for (final key in _absent.keys.toList()..sort())
      [key, _absent[key]!.time, _absent[key]!.gone],
  ]);

  /// The items to upload over what the server has. An older one here is left
  /// alone: another device already uploaded a newer change.
  List<Map<String, Object?>> putOver(Map<String, UploadedItem> uploaded) => [
    for (final MapEntry(:key, value: item) in items.entries)
      if (uploaded[key] case final known
          when known == null ||
              known.hash != item.hash && known.time <= item.time)
        {
          'id': key,
          'of': ?item.of,
          'time': item.time,
          'hash': item.hash,
          'content': item.content,
        },
  ];

  /// The items to take away. One that this device does not know is not
  /// deleted: it can come from a device that has not synchronized with this
  /// one.
  List<Map<String, Object?>> removeFrom(Map<String, UploadedItem> uploaded) => [
    for (final MapEntry(:key, value: known) in uploaded.entries)
      if (_absent[key] case final absent? when known.time <= absent.time)
        {'id': key, 'time': absent.time, 'gone': absent.gone},
  ];
}

String _hash(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString().substring(0, 32);
