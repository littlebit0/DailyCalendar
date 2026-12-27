import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { z } from 'zod';
import { decodeEventFile, occurrencesInRange } from '../src/events.js';
import { registerTools } from '../src/tools.js';

// 앱의 test/features/events/recurrence_expander_test.dart와 같은 예시를 읽는다.
interface Case {
  name: string;
  start: string;
  frequency: string;
  interval: number;
  count?: number;
  until?: string;
  anchorDay?: number;
  excluded?: string[];
  rangeStart?: string;
  rangeEnd?: string;
  expected: string[];
  [detail: string]: unknown;
}
const cases = (name: string): Case[] =>
  JSON.parse(readFileSync(new URL(`../../test/fixtures/recurrence_${name}_cases.json`, import.meta.url), 'utf8'));

/** 앱이 저장하는 형식(recurrenceDetails는 JSON 문자열)의 파일을 만들어 읽는다. */
function event(c: Omit<Case, 'name' | 'expected'>, allDay: boolean) {
  const details = Object.fromEntries(
    ['byDay', 'byMonthDay', 'byMonth', 'bySetPos', 'weekStart'].filter((k) => c[k] !== undefined).map((k) => [k, c[k]]),
  );
  const nextDay = new Date(Date.parse(`${c.start}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);
  return decodeEventFile('daily-sync-v2-event-r.json', {
    schemaVersion: 2,
    type: 'event',
    event: {
      id: 'r', title: 'r', allDay,
      ...(allDay ? { startDate: c.start, endDate: nextDay } : { startAt: `${c.start}T09:00:00.000Z`, endAt: `${c.start}T10:00:00.000Z` }),
      recurrenceFrequency: c.frequency, recurrenceInterval: c.interval,
      recurrenceUntilDate: c.until ?? null, recurrenceCount: c.count ?? null, recurrenceAnchorDay: c.anchorDay ?? null,
      recurrenceExcludedDatesOnly: c.excluded ?? [],
      recurrenceDetails: Object.keys(details).length ? JSON.stringify(details) : null,
      createdAt: '2020-01-01T00:00:00.000Z', updatedAt: '2020-01-01T00:00:00.000Z',
    },
  })!.event!;
}
const days = (c: Omit<Case, 'name' | 'expected'>, from: string, to: string, allDay = true) =>
  occurrencesInRange(event(c, allDay), from, to, 'UTC').map((o) => o.start.slice(0, 10));

describe('앱과 같은 반복 예시', () => {
  for (const c of [...cases('anchor'), ...cases('detail')]) {
    it.each([true, false])(`${c.name} (종일 %s)`, (allDay) => {
      expect(days(c, c.rangeStart ?? '2020-01-01', c.rangeEnd ?? '2040-01-01', allDay)).toEqual(c.expected);
    });
  }
});

describe('조회 구간', () => {
  const monWed = { start: '2026-10-05', frequency: 'weekly', interval: 1, byDay: ['MO', 'WE'] };
  it('월·수 반복을 수요일 하루만 조회해도 나온다', () => {
    expect(days(monWed, '2026-10-07', '2026-10-08')).toEqual(['2026-10-07']);
  });
  it('하루씩 조회한 합이 한 번에 조회한 결과와 같다', () => {
    const all = [...cases('anchor'), ...cases('detail')];
    for (const c of all) {
      const from = Date.parse('2026-01-01');
      const each = Array.from({ length: 120 }, (_, i) => {
        const [a, b] = [from + i * 86_400_000, from + (i + 1) * 86_400_000].map((t) => new Date(t).toISOString().slice(0, 10));
        return days(c, a!, b!);
      }).flat();
      expect(each, c.name).toEqual(days(c, '2026-01-01', '2026-05-01'));
    }
  });
  it('오래전에 시작한 매일 반복도 나온다', () => {
    expect(days({ start: '2000-01-01', frequency: 'daily', interval: 1 }, '2026-12-21', '2026-12-23')).toEqual(['2026-12-21', '2026-12-22']);
  });
  it('여러 날 일정의 회차는 걸치는 날 조회에도 나온다', () => {
    const e = { ...event(monWed, true), end: '2026-10-07' };
    expect(occurrencesInRange(e, '2026-10-08', '2026-10-09', 'UTC').map((o) => [o.start, o.end])).toEqual([['2026-10-07', '2026-10-09']]);
  });
  it('읽을 수 없는 상세 규칙은 앱처럼 무시한다', () => {
    const e = event({ start: '2026-10-05', frequency: 'weekly', interval: 1 }, true);
    const raw = decodeEventFile('daily-sync-v2-event-r.json', {
      schemaVersion: 2, type: 'event',
      event: { ...e, startDate: e.start, endDate: e.end, recurrenceFrequency: 'weekly', recurrenceDetails: '{broken', createdAt: e.updatedAt },
    })!.event!;
    expect(raw.recurrence.details).toBeNull();
    expect(occurrencesInRange(raw, '2026-10-05', '2026-10-20', 'UTC')).toHaveLength(3);
  });
});

describe('없는 날짜', () => {
  it('list_events는 달력에 없는 날짜를 받지 않는다', () => {
    let schema: z.ZodRawShape = {};
    const server = { registerTool: (name: string, config: { inputSchema: z.ZodRawShape }) => { if (name === 'list_events') schema = config.inputSchema; } };
    registerTools(server as unknown as Parameters<typeof registerTools>[0], async () => '');
    const from = z.object({ from: schema.from! });
    for (const bad of ['2026-13-01', '2026-02-30', '2026-1-1']) expect(from.safeParse({ from: bad }).success, bad).toBe(false);
    expect(from.safeParse({ from: '2028-02-29' }).success).toBe(true);
  });
  // 멈추지 않으면 이 테스트는 실패 표시 없이 끝나지 않는다.
  it('조회 날짜나 저장된 날짜를 계산할 수 없어도 끝난다', () => {
    for (const frequency of ['daily', 'weekly', 'monthly', 'yearly']) {
      for (const detail of [{}, { byMonth: [1] }]) {
        const good = event({ start: '2026-01-01', frequency, interval: 1, ...detail }, true);
        expect(occurrencesInRange(good, '2026-13-01', '2026-13-02', 'UTC')).toEqual([]);
        expect(occurrencesInRange({ ...good, start: '2026-13-01' }, '2026-01-01', '2026-02-01', 'UTC')).toEqual([]);
      }
    }
  });
});
