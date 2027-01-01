import 'package:timezone/timezone.dart' as tz;

import '../../../core/calendar_import/imported_recurrence.dart';
import '../../events/data/recurrence_expander.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/domain/event_category.dart';
import '../../events/domain/recurrence_rule.dart';

const _idPrefix = 'friend/';

/// Whether [event] is one that a friend shares; it is never stored.
bool isFriendEvent(CalendarEvent event) => event.id.startsWith(_idPrefix);

const _colors = [
  0xff0891b2,
  0xff9333ea,
  0xffd97706,
  0xff059669,
  0xffdb2777,
  0xff4f46e5,
];

/// What one friend shares, as the server last gave it.
class FriendCalendar {
  FriendCalendar({
    required this.uid,
    required this.nickname,
    required this.tag,
    required this.items,
  });

  final String uid;
  final String nickname;

  /// Another one means that [items] changed.
  final String tag;
  final List<Map<String, Object?>> items;

  static FriendCalendar fromJson(Object? value) {
    final json = value! as Map<String, Object?>;
    return FriendCalendar(
      uid: json['uid']! as String,
      nickname: json['nickname']! as String,
      tag: json['tag']! as String,
      items: (json['items']! as List).cast<Map<String, Object?>>().toList(),
    );
  }

  Map<String, Object?> toJson() => {
    'uid': uid,
    'nickname': nickname,
    'tag': tag,
    'items': items,
  };

  /// Hides and names the friend's events like a category of the user.
  late final category = EventCategory(
    id: 'friend_$uid',
    label: nickname,
    colorValue:
        _colors[uid.codeUnits.fold(0, (sum, unit) => sum + unit) %
            _colors.length],
    locked: true,
  );

  late final List<FriendEvent> events = [
    for (final item in items) ?FriendEvent._read(this, item),
  ];
}

class FriendEvent {
  const FriendEvent._(this._event, this._startAt, this._zone, this._title);

  /// One that this version cannot read must not hide the others.
  static FriendEvent? _read(FriendCalendar from, Map<String, Object?> item) {
    try {
      return FriendEvent._parse(from, item);
    } on Object {
      return null;
    }
  }

  static FriendEvent _parse(FriendCalendar from, Map<String, Object?> item) {
    final allDay = item.containsKey('startDate');
    final recurrence = _recurrence(item['recurrence']);
    final zone = recurrence.isRepeating && !allDay
        ? calendarImportZone(item['timeZone'] as String?)
        : null;
    DateTime at(String name) {
      if (allDay) return DateTime.parse(item['${name}Date']! as String);
      final instant = DateTime.parse(item['${name}At']! as String);
      return zone == null ? instant.toLocal() : _wallClock(zone, instant);
    }

    final start = at('start');
    // Its real length, which the clock of [zone] does not show on a day that
    // the clock changes.
    final end = zone == null
        ? at('end')
        : start.add(
            DateTime.parse(
              item['endAt']! as String,
            ).difference(DateTime.parse(item['startAt']! as String)),
          );
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    return FriendEvent._(
      CalendarEvent(
        id: '$_idPrefix${from.uid}/${item['id']! as String}',
        title: '',
        startAt: start,
        endAt: end,
        allDay: allDay,
        category: from.category,
        colorValue: from.category.colorValue,
        recurrence: recurrence,
        location: item['location'] as String?,
        memo: item['memo'] as String?,
        url: item['url'] as String?,
        createdAt: epoch,
        updatedAt: epoch,
        readOnly: true,
        systemEvent: true,
      ),
      zone == null ? start : DateTime.parse(item['startAt']! as String),
      zone,
      item['title'] as String?,
    );
  }

  /// With the wall clock of [_zone] when there is one.
  final CalendarEvent _event;

  /// When [_event] really starts. Its wall clock does not tell on a day that
  /// has that time twice.
  final DateTime _startAt;

  /// The friend's, whose clock a repeating event follows.
  final tz.Location? _zone;

  /// Null when only the time is shared.
  final String? _title;

  /// Its occurrences in the range, named after the friend. [busy] stands for a
  /// title that is not shared.
  Iterable<CalendarEvent> inRange(
    DateTime start,
    DateTime end, {
    required String busy,
  }) {
    final title = _title ?? busy;
    final named = _event.copyWith(
      title: [_event.category.label, if (title.isNotEmpty) title].join(' · '),
    );
    final zone = _zone;
    if (zone == null) return RecurrenceExpander().expand(named, start, end);
    // A day more on both sides: the expander also compares with local dates.
    const day = Duration(days: 1);
    return RecurrenceExpander()
        .expand(
          named,
          _wallClock(zone, start).subtract(day),
          _wallClock(zone, end).add(day),
        )
        .map((event) {
          final startAt = event.startAt == _event.startAt
              ? _startAt.toLocal()
              : _instant(zone, event.startAt);
          return event.copyWith(
            startAt: startAt,
            endAt: startAt.add(event.duration),
          );
        })
        .where(
          (event) => event.startAt.isBefore(end) && event.endAt.isAfter(start),
        );
  }
}

/// [instant] on the clock of [zone], marked as UTC so that the clock changes of
/// this device do not move it.
DateTime _wallClock(tz.Location zone, DateTime instant) {
  final at = tz.TZDateTime.from(instant, zone);
  return DateTime.utc(
    at.year,
    at.month,
    at.day,
    at.hour,
    at.minute,
    at.second,
    at.millisecond,
    at.microsecond,
  );
}

DateTime _instant(tz.Location zone, DateTime wall) =>
    DateTime.fromMicrosecondsSinceEpoch(
      tz.TZDateTime(
        zone,
        wall.year,
        wall.month,
        wall.day,
        wall.hour,
        wall.minute,
        wall.second,
        wall.millisecond,
        wall.microsecond,
      ).microsecondsSinceEpoch,
    );

RecurrenceRule _recurrence(Object? value) {
  if (value == null) return const RecurrenceRule();
  final json = value as Map<String, Object?>;
  final until = json['until'] as String?;
  return RecurrenceRule.withDetailsJson(
    RecurrenceRule(
      frequency: RecurrenceFrequency.values.byName(
        json['frequency']! as String,
      ),
      interval: json['interval']! as int,
      until: until == null ? null : DateTime.parse(until),
      count: json['count'] as int?,
      anchorDay: json['anchorDay'] as int?,
      excludedDates: [
        for (final day in json['excluded'] as List? ?? const [])
          DateTime.parse(day as String),
      ],
    ),
    json['details'],
  );
}
