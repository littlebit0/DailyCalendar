// 반복 회차 계산. 기준: lib/features/events/data/recurrence_expander.dart, lib/features/events/domain/recurrence_rule.dart.
// 앱과 같은 예시(test/fixtures/recurrence_*_cases.json)로 시험한다. 앱 규칙을 바꾸면 여기도 바꾼다.

const DAY_MS = 86_400_000;
const WEEKDAYS = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

export interface RecurrenceDetails {
  /** RFC 5545 BYDAY. 예: MO, 2TU, -1FR */
  byDay: string[];
  byMonthDay: number[];
  byMonth: number[];
  bySetPos: number[];
  /** 주간 반복의 주가 시작하는 요일. 없으면 시작일의 요일. */
  weekStart: string | null;
}

export interface Recurrence {
  frequency: 'none' | 'daily' | 'weekly' | 'monthly' | 'yearly';
  interval: number;
  until: string | null;
  count: number | null;
  /** 매월·매년 반복의 기준일. 없으면 시작일의 날짜. */
  anchorDay: number | null;
  excludedDates: string[];
  details: RecurrenceDetails | null;
}

/** 저장된 recurrenceDetails(JSON 문자열)를 읽는다. 읽을 수 없거나 조건이 없으면 null(앱과 같다). */
export function parseDetails(raw: unknown): RecurrenceDetails | null {
  let v = raw;
  if (typeof v === 'string') {
    try {
      v = JSON.parse(v);
    } catch {
      return null;
    }
  }
  if (!v || typeof v !== 'object' || Array.isArray(v)) return null;
  const d = v as Record<string, unknown>;
  const ints = (x: unknown): number[] =>
    Array.isArray(x) ? x.filter((n): n is number => typeof n === 'number').map(Math.trunc) : [];
  const weekStart = typeof d.weekStart === 'string' ? d.weekStart.toUpperCase() : '';
  const details: RecurrenceDetails = {
    byDay: Array.isArray(d.byDay)
      ? d.byDay
          .filter((x): x is string => typeof x === 'string')
          .map((x) => x.toUpperCase())
          .filter((x) => /^[+-]?\d{0,2}(MO|TU|WE|TH|FR|SA|SU)$/.test(x))
      : [],
    byMonthDay: ints(d.byMonthDay),
    byMonth: ints(d.byMonth),
    bySetPos: ints(d.bySetPos),
    weekStart: WEEKDAYS.includes(weekStart) ? weekStart : null,
  };
  return details.byDay.length || details.byMonthDay.length || details.byMonth.length || details.bySetPos.length ? details : null;
}

// 날짜는 1970-01-01부터 센 날수로 계산해 시간대의 영향을 받지 않는다.
export const toDayNumber = (ymd: string): number => Math.round(Date.parse(`${ymd}T00:00:00Z`) / DAY_MS);
export const fromDayNumber = (day: number): string => new Date(day * DAY_MS).toISOString().slice(0, 10);

interface Ymd {
  y: number;
  /** 1~12 */
  m: number;
  d: number;
}
const split = (day: number): Ymd => {
  const t = new Date(day * DAY_MS);
  return { y: t.getUTCFullYear(), m: t.getUTCMonth() + 1, d: t.getUTCDate() };
};
/** m과 d가 범위를 넘으면 이어지는 달·날로 넘긴다. */
const dayNumber = (y: number, m: number, d: number): number => Math.round(Date.UTC(y, m - 1, d) / DAY_MS);
const daysInMonth = (y: number, m: number): number => split(dayNumber(y, m + 1, 0)).d;
/** 0=월 … 6=일 */
const weekdayOf = (day: number): number => mod(day + 3, 7);
const mod = (a: number, b: number): number => ((a % b) + b) % b;

/**
 * [fromDay, toDay)에 시작하는 회차의 시작일을 날짜순으로 돌려준다. 제외한 날짜는 빠지지만 횟수에는 들어간다.
 * 하루보다 긴 일정이 구간에 걸치는지 보려면 부르는 쪽이 fromDay를 앞당긴다.
 */
export function* occurrenceStartDays(startDay: number, rule: Recurrence, fromDay: number, toDay: number): Generator<number> {
  const until = rule.until === null ? Infinity : toDayNumber(rule.until);
  const excluded = new Set(rule.excludedDates.map(toDayNumber));
  let generated = 0;
  const starts = rule.details
    ? detailedStarts(startDay, rule, rule.details, excluded, fromDay, Math.min(until, toDay))
    : simpleStarts(startDay, rule, fromDay, (skipped) => {
        generated = skipped;
      });
  for (const day of starts) {
    generated += 1;
    if (rule.count !== null && generated > rule.count) return;
    // 날짜를 계산할 수 없으면(NaN) 비교가 늘 거짓이라, 거꾸로 견줘 멈춘다.
    if (day > until || !(day < toDay)) return;
    if (day >= fromDay && !excluded.has(day)) yield day;
  }
}

/** 요일·위치 조건이 없는 반복. 그 달에 없는 날짜는 말일로 맞춘다. */
function* simpleStarts(startDay: number, rule: Recurrence, fromDay: number, onSkip: (count: number) => void): Generator<number> {
  const step = rule.frequency === 'daily' ? rule.interval : rule.frequency === 'weekly' ? 7 * rule.interval : null;
  if (step !== null) {
    const skipped = Math.max(0, Math.floor((fromDay - startDay) / step));
    onSkip(skipped);
    for (let i = skipped; ; i += 1) yield startDay + i * step;
  }
  yield startDay;
  const start = split(startDay);
  const months = rule.interval * (rule.frequency === 'yearly' ? 12 : 1);
  for (let i = 1; ; i += 1) {
    const { y, m } = split(dayNumber(start.y, start.m + i * months, 1));
    yield dayNumber(y, m, Math.min(Math.max(rule.anchorDay ?? start.d, 1), daysInMonth(y, m)));
  }
}

interface DayToken {
  weekday: number;
  ordinal: number | null;
}

function dayTokens(byDay: string[]): DayToken[] {
  return byDay.flatMap((v) => {
    const m = /^([+-]?\d{1,2})?(MO|TU|WE|TH|FR|SA|SU)$/.exec(v);
    return m ? [{ weekday: WEEKDAYS.indexOf(m[2]!), ordinal: m[1] === undefined ? null : Number(m[1]) }] : [];
  });
}

const sortedUnique = (values: Iterable<number>): number[] => [...new Set(values)].sort((a, b) => a - b);

/** BYSETPOS: 정렬된 후보에서 앞(양수)·뒤(음수) 순번만 남긴다. */
function atPositions(sorted: number[], positions: number[]): number[] {
  if (positions.length === 0) return sorted;
  return sortedUnique(
    positions.flatMap((p) => {
      const hit = p > 0 ? sorted[p - 1] : p < 0 ? sorted[sorted.length + p] : undefined;
      return hit === undefined ? [] : [hit];
    }),
  );
}

/** 한 달에서 BYMONTHDAY·BYDAY 조건에 맞는 날짜(1~31). */
function monthDays(y: number, m: number, byDay: string[], byMonthDay: number[], anchorDay: number): number[] {
  const length = daysInMonth(y, m);
  const fromMonthDay = byMonthDay.length
    ? new Set(byMonthDay.map((d) => (d < 0 ? length + d + 1 : d)).filter((d) => d >= 1 && d <= length))
    : null;
  const tokens = dayTokens(byDay);
  let fromWeekday: Set<number> | null = null;
  if (tokens.length) {
    fromWeekday = new Set();
    const first = weekdayOf(dayNumber(y, m, 1));
    for (const { weekday, ordinal } of tokens) {
      const matching: number[] = [];
      for (let d = 1 + mod(weekday - first, 7); d <= length; d += 7) matching.push(d);
      for (const d of ordinal === null ? matching : ordinal === 0 ? [] : atPositions(matching, [ordinal])) fromWeekday.add(d);
    }
  }
  if (fromMonthDay && fromWeekday) return sortedUnique([...fromMonthDay].filter((d) => fromWeekday.has(d)));
  if (fromMonthDay || fromWeekday) return sortedUnique((fromMonthDay ?? fromWeekday)!);
  return anchorDay <= length ? [anchorDay] : [];
}

/** 요일·위치 조건이 있는 반복. 시작일이 늘 첫 회차이고, 기간(일·주·월·년)마다 후보를 만든다. */
function* detailedStarts(
  startDay: number,
  rule: Recurrence,
  details: RecurrenceDetails,
  excluded: Set<number>,
  fromDay: number,
  lastDay: number,
): Generator<number> {
  const { interval, frequency } = rule;
  const { byDay, byMonthDay, byMonth, bySetPos } = details;
  const start = split(startDay);
  const anchorDay = rule.anchorDay ?? start.d;
  const weekdays = new Set(dayTokens(byDay).map((t) => t.weekday));
  const inMonth = (m: number): boolean => byMonth.length === 0 || byMonth.includes(m);
  const firstWeekDay = startDay - mod(weekdayOf(startDay) - weekStartOf(startDay, details, excluded), 7);

  let period = 0;
  // 횟수가 있으면 처음부터 세야 한다. 없으면 구간 바로 앞 기간으로 건너뛴다.
  if (rule.count === null && fromDay > startDay) {
    const from = split(fromDay - 1);
    const passed = {
      daily: fromDay - 1 - startDay,
      weekly: Math.floor((fromDay - 1 - startDay) / 7),
      monthly: (from.y - start.y) * 12 + from.m - start.m,
      yearly: from.y - start.y,
      none: 0,
    }[frequency];
    period = Math.max(0, Math.floor(passed / interval) - 1);
  }
  if (period === 0) yield startDay;

  for (; ; period += 1) {
    const step = period * interval;
    let periodStart: number;
    let candidates: number[] = [];
    if (frequency === 'daily') {
      periodStart = startDay + step;
      const day = split(periodStart);
      if (
        (weekdays.size === 0 || weekdays.has(weekdayOf(periodStart))) &&
        inMonth(day.m) &&
        (byMonthDay.length === 0 || monthDays(day.y, day.m, [], byMonthDay, day.d).includes(day.d))
      ) {
        candidates = [periodStart];
      }
    } else if (frequency === 'weekly') {
      periodStart = firstWeekDay + 7 * step;
      const wanted = weekdays.size ? weekdays : new Set([weekdayOf(startDay)]);
      for (let day = periodStart; day < periodStart + 7; day += 1) {
        if (wanted.has(weekdayOf(day)) && inMonth(split(day).m)) candidates.push(day);
      }
      candidates = atPositions(candidates, bySetPos);
    } else if (frequency === 'monthly') {
      periodStart = dayNumber(start.y, start.m + step, 1);
      const { y, m } = split(periodStart);
      if (inMonth(m)) {
        candidates = atPositions(monthDays(y, m, byDay, byMonthDay, anchorDay), bySetPos).map((d) => dayNumber(y, m, d));
      }
    } else {
      const y = start.y + step;
      periodStart = dayNumber(y, 1, 1);
      // BYMONTHDAY만 있으면 모든 달에 적용한다(RFC 5545).
      const months = byMonth.length
        ? byMonth.filter((m) => m >= 1 && m <= 12).sort((a, b) => a - b)
        : byMonthDay.length
          ? Array.from({ length: 12 }, (_, i) => i + 1)
          : [start.m];
      candidates = months.flatMap((m) => monthDays(y, m, byDay, byMonthDay, anchorDay).map((d) => dayNumber(y, m, d)));
      candidates = atPositions(candidates, bySetPos);
    }
    if (!(periodStart <= lastDay) || split(periodStart).y > 9999) return;
    for (const day of candidates) if (day > startDay) yield day;
  }
}

/** 4.1.0 이하 앱은 weekStart를 저장하지 않아, 나눈 반복은 시작일 앞 7일 안의 제외 날짜로 주의 시작을 표시한다. */
function weekStartOf(startDay: number, details: RecurrenceDetails, excluded: Set<number>): number {
  if (details.weekStart) return WEEKDAYS.indexOf(details.weekStart);
  for (let back = 1; back < 7; back += 1) if (excluded.has(startDay - back)) return weekdayOf(startDay - back);
  return weekdayOf(startDay);
}
