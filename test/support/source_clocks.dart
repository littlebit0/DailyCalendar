/// Weekday and clock each school prints for a course, read without the
/// import tools so a conversion mistake cannot agree with itself.
///
/// A slot includes the break after the period. Periods that follow each other
/// form one span, as in the assets.
library;

typedef Span = (int start, int end);
typedef SourceClock =
    Map<int, List<Span>> Function(String schedule, String classroom);

const _days = '월화수목금토일';

int _weekday(String day) => _days.indexOf(day) + 1;

/// Joins spans at most [gap] minutes apart.
List<Span> joinSpans(Iterable<Span> spans, [int gap = 0]) {
  final sorted = spans.toList()
    ..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  final joined = <Span>[];
  for (final (start, end) in sorted) {
    if (joined.isNotEmpty && start - joined.last.$2 <= gap) {
      final (from, to) = joined.removeLast();
      joined.add((from, end > to ? end : to));
    } else {
      joined.add((start, end));
    }
  }
  return joined;
}

Map<int, List<Span>> _collect(
  Iterable<(String day, Span span)> slots, [
  int gap = 0,
]) {
  final result = <int, List<Span>>{};
  for (final (day, (start, end)) in slots) {
    final weekday = _weekday(day);
    // Periods past midnight belong to the next day.
    if (start >= 1440) {
      (result[weekday % 7 + 1] ??= []).add((start - 1440, end - 1440));
    } else {
      (result[weekday] ??= []).add((start, end));
    }
  }
  return result.map((day, spans) => MapEntry(day, joinSpans(spans, gap)));
}

/// `2~4`, `2,3,4` and `-1,0,1`.
Iterable<int> _numbers(String list) sync* {
  for (final m in RegExp(r'(\d+)\s*~\s*(\d+)|(-?\d+)').allMatches(list)) {
    if (m[3] != null) {
      yield int.parse(m[3]!);
    } else {
      for (var n = int.parse(m[1]!); n <= int.parse(m[2]!); n++) {
        yield n;
      }
    }
  }
}

final _numbered = RegExp(
  '([$_days])'
  r'\s*(-?\d+(?:\s*[~,/]\s*-?\d+)*)',
);

Iterable<(String, Span)> _periods(String text, Span Function(int) clock) => [
  for (final m in _numbered.allMatches(text))
    for (final n in _numbers(m[2]!)) (m[1]!, clock(n)),
];

Span Function(int) _hourly(int first) =>
    (n) => (first + 60 * (n - 1), first + 60 * n);

final _printed = RegExp(
  '([$_days])'
  r'(?:요일)?\s*((?:\(?\d{1,2}:?\d\d\s*[~-]\s*\d{1,2}:?\d\d\)?)+)',
);
final _range = RegExp(r'(\d{1,2}):?(\d\d)\s*[~-]\s*(\d{1,2}):?(\d\d)');

/// Schools that print the clock itself.
Map<int, List<Span>> _clocks(String schedule, String _) => _collect([
  for (final m in _printed.allMatches(schedule))
    for (final r in _range.allMatches(m[2]!))
      (
        m[1]!,
        (
          int.parse(r[1]!) * 60 + int.parse(r[2]!),
          int.parse(r[3]!) * 60 + int.parse(r[4]!),
        ),
      ),
]);

/// 단국대: 30분 교시, 19교시(18:00)부터 50분 수업과 5분 쉬는 시간.
Map<int, List<Span>> _dku(String schedule, String _) => _collect(
  _periods(
    schedule.replaceAll(RegExp(r'\((?:[^()]|\([^()]*\))*\)'), ''),
    (n) => n < 19
        ? (540 + 30 * (n - 1), 540 + 30 * n)
        : (1080 + 55 * (n - 19), 1130 + 55 * (n - 19)),
  ),
  5,
);

/// 인하대: 09:00부터 30분 교시.
Map<int, List<Span>> _inha(String schedule, String _) => _collect(
  _periods(
    schedule.replaceAll(RegExp(r'\([^)]*\)'), ''),
    (n) => (540 + 30 * (n - 1), 540 + 30 * n),
  ),
);

/// 배재대: 숫자는 09:00부터 60분, 글자는 90분 교시.
const _pcuLetters = {
  'Z': (490, 570),
  'A': (570, 660),
  'B': (660, 750),
  'C': (810, 900),
  'D': (900, 990),
  'E': (990, 1080),
  'F': (1080, 1170),
  'G': (1170, 1260),
  'H': (1260, 1350),
};
final _pcuSlot = RegExp(
  '(?<![가-힣])([$_days])'
  r'\(?([A-HZ](?:,[A-HZ])*(?![A-Z0-9])|\d+(?:[,~]\d+)*)',
);

Map<int, List<Span>> _pcu(String schedule, String _) => _collect([
  for (final m in _pcuSlot.allMatches(
    // Some rows use full-width letters.
    schedule.replaceAllMapped(
      RegExp('[Ａ-Ｚ]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0),
    ),
  ))
    if (_pcuLetters.containsKey(m[2]![0]))
      for (final letter in m[2]!.split(',')) (m[1]!, _pcuLetters[letter]!)
    else
      for (final n in _numbers(m[2]!)) (m[1]!, _hourly(540)(n)),
]);

/// 수원대: 강의실(요일과 교시). 1교시 09:30, 60분 교시.
Map<int, List<Span>> _suwon(String schedule, String _) => _collect(
  _periods(
    RegExp(
      '\\((?=[$_days]\\d)[^)]*\\)',
    ).allMatches(schedule).map((m) => m[0]!).join(' '),
    _hourly(570),
  ),
);

/// 연세대: 09:00부터 60분 교시이고 0교시와 -1교시는 그 앞이다. 강의실이
/// 동영상인 묶음은 출석 시각이 아니다.
Map<int, List<Span>> _yonsei(String schedule, String classroom) {
  final groups = schedule.split('/');
  final rooms = classroom.split('/');
  final attended = groups.length != rooms.length
      ? groups
      : [
          for (final (index, group) in groups.indexed)
            if (!rooms[index].contains('동영상')) group,
        ];
  return _collect(_periods(attended.join(' '), _hourly(540)));
}

/// 을지대: 주간 60분 교시. 야간은 18:00부터 45분 교시이고 3교시 뒤 10분 쉰다.
Map<int, List<Span>> _eulji(String schedule, String _) => _collect(
  schedule.contains('야')
      ? _periods(
          schedule.replaceAll('야', ''),
          (n) => (
            1080 + 45 * (n - 1) + (n > 3 ? 10 : 0),
            1080 + 45 * n + (n >= 3 ? 10 : 0),
          ),
        )
      : _periods(schedule.replaceAll('주', ''), _hourly(540)),
);

/// 인제대: 09:00부터 60분, 10교시(18:00)부터 45분. 뒤에 강의실이 붙는다.
Map<int, List<Span>> _inje(String schedule, String classroom) =>
    schedule.contains(':')
    ? _clocks(schedule, classroom)
    : _collect(
        _periods(
          schedule.replaceAll(RegExp(r'\s(?:[A-Z]동|개금).*$'), ''),
          (n) => n < 10
              ? _hourly(540)(n)
              : (1080 + 45 * (n - 10), 1125 + 45 * (n - 10)),
        ),
      );

/// 제주대: 60분 교시, A·B가 붙으면 90분, 10교시(18:30)부터 50분. S는
/// 블렌디드강좌의 온라인 시간이다.
final _jejuSlot = RegExp(
  '([$_days])'
  r'(-?\d+)(\.\d)?([ABS]?)',
);

Map<int, List<Span>> _jeju(String schedule, String _) => _collect([
  for (final m in _jejuSlot.allMatches(
    schedule.replaceAll(RegExp(r'\[[^\]]*\]'), ' '),
  ))
    if (m[4] != 'S')
      (
        m[1]!,
        switch ((int.parse(m[2]!), m[4]!)) {
          (final n, 'A') => (540 + 60 * (n - 1), 630 + 60 * (n - 1)),
          (final n, 'B') => (570 + 60 * (n - 1), 660 + 60 * (n - 1)),
          (final n, _) when n >= 10 => (
            1110 + 50 * (n - 10),
            1160 + 50 * (n - 10),
          ),
          (final n, _) => _hourly(540)(n),
        },
      ),
], 30);

/// 홍익대: 09:00부터 60분 교시를 `월8910`처럼 붙여 적는다. 교시는 차례로
/// 이어지므로 앞 교시가 9 이상일 때만 두 자리로 읽는다.
Map<int, List<Span>> _hongik(String schedule, String _) => _collect([
  for (final m
      in RegExp(
        '([$_days])'
        r'(\d+)',
      ).allMatches(
        // `화1011,화12` splits one run over two items.
        schedule.replaceAllMapped(
          RegExp(
            '([$_days])'
            r'(\d*11),\1(?=12)',
          ),
          (m) => '${m[1]}${m[2]}',
        ),
      ))
    for (final n in _joinedPeriods(m[2]!)) (m[1]!, _hourly(540)(n)),
]);

Iterable<int> _joinedPeriods(String digits) sync* {
  int? previous;
  for (var rest = digits; rest.isNotEmpty;) {
    final two = rest.length < 2 ? null : int.parse(rest.substring(0, 2));
    final wide = previous == null
        ? two == 10 || two == 11 || (two == 12 && rest.startsWith('1213'))
        : previous >= 9 && two == previous + 1;
    previous = int.parse(rest.substring(0, wide ? 2 : 1));
    rest = rest.substring(wide ? 2 : 1);
    yield previous;
  }
}

/// 상명대: 숫자는 0교시 08:00부터 60분 간격의 50분 수업, 글자는 A교시 08:00부터
/// 90분 간격의 75분 수업이다.
/// https://www.smu.ac.kr/kor/life/notice.do?articleNo=762549&attachNo=555819&mode=download
final _smuSlot = RegExp(
  '([$_days])'
  r'((?:\d+|[A-I])(?:,(?:\d+|[A-I]))*)',
);

Map<int, List<Span>> _smu(String schedule, String _) => _collect([
  for (final m in _smuSlot.allMatches(
    schedule.replaceAll(RegExp(r'\([^)]*\)'), ' '),
  ))
    for (final period in m[2]!.split(','))
      (
        m[1]!,
        switch (int.tryParse(period)) {
          final n? => (480 + 60 * n, 530 + 60 * n),
          null => (
            480 + 90 * 'ABCDEFGHI'.indexOf(period),
            555 + 90 * 'ABCDEFGHI'.indexOf(period),
          ),
        },
      ),
], 10);

const Map<String, SourceClock> sourceClocks = {
  'dku': _dku,
  'inha': _inha,
  'inu': _clocks,
  'mju': _clocks,
  'pcu': _pcu,
  'suwon': _suwon,
  'yonsei': _yonsei,
  'eulji': _eulji,
  'inje': _inje,
  'jeju': _jeju,
  'hongik': _hongik,
  'smu': _smu,
};

/// Minutes between periods that an asset joins into one meeting.
const _joinGaps = {'dku': 5, 'jeju': 30, 'smu': 10};

/// What the meetings of [course] get wrong, or null.
///
/// [confirmed] replaces the printed clock of a reviewed course.
String? sourceClockMismatch(
  String school,
  Map<String, dynamic> course, [
  Map<int, List<Span>>? confirmed,
]) {
  final expected =
      confirmed ??
      sourceClocks[school]!(
        course['sourceSchedule'] as String? ?? '',
        course['sourceClassroom'] as String? ?? '',
      );
  final held = <(String, int), List<Span>>{};
  for (final m in course['schedules'] as List) {
    final date = m['date'] as String? ?? '';
    final weekday = m['weekday'] as int;
    if (date.isNotEmpty && DateTime.parse('${date}T12:00').weekday != weekday) {
      return '$date is not weekday $weekday';
    }
    (held[(date, weekday)] ??= []).add((
      m['startMinute'] as int,
      m['endMinute'] as int,
    ));
  }
  final weekdays = {for (final (_, weekday) in held.keys) weekday};
  if (weekdays.length != expected.length ||
      !weekdays.containsAll(expected.keys)) {
    return 'weekdays $weekdays, source ${expected.keys}';
  }
  for (final MapEntry(key: (date, weekday), value: spans) in held.entries) {
    final actual = joinSpans(spans, _joinGaps[school] ?? 0);
    if (actual.join() != expected[weekday]!.join()) {
      return '$date weekday $weekday $actual, source ${expected[weekday]}';
    }
  }
  return null;
}
