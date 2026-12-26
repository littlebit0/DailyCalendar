import { afterEach, describe, expect, it, vi } from 'vitest';
import { decodeEventFile, occurrencesInRange } from '../src/events.js';
import { fromWallMs } from '../src/timezone.js';
import { callTool, eventFile, fakeDrive } from './helpers.js';

afterEach(() => vi.unstubAllGlobals());

const NAME = 'daily-sync-v2-event-e.json';
const event = (over: Record<string, unknown>) => decodeEventFile(NAME, eventFile('e', over)[NAME])!.event!;
const kst = (start: string, end: string, over: Record<string, unknown> = {}) =>
  event({ startAt: new Date(`${start}:00+09:00`).toISOString(), endAt: new Date(`${end}:00+09:00`).toISOString(), ...over });
const count = (e: ReturnType<typeof event>, day: string, zone = 'Asia/Seoul') => {
  const next = new Date(Date.parse(day) + 86_400_000).toISOString().slice(0, 10);
  return occurrencesInRange(e, day, next, zone).length;
};

describe('list_events의 시간대', () => {
  const files = { ...eventFile('dawn', { startAt: '2026-12-21T22:00:00.000Z', endAt: '2026-12-21T23:00:00.000Z' }) };
  it('시간대가 없거나 모르는 이름이면 필요한 값을 알려 준다', async () => {
    fakeDrive(files);
    for (const extra of [{}, { timeZone: 'KST9' }]) {
      const res = await callTool('list_events', { from: '2026-12-22', to: '2026-12-23', ...extra });
      expect(res.isError).toBe(true);
      expect(res.body).toContain('timeZone에 사용자가 있는 곳의 시간대 이름을 넣는다. 예: Asia/Seoul');
    }
  });
  it('한국의 아침 일정이 그날 조회에 나오고 적용한 시간대를 알려 준다', async () => {
    fakeDrive(files);
    const list = (from: string, to: string) => callTool('list_events', { from, to, timeZone: 'Asia/Seoul' });
    expect((await list('2026-12-22', '2026-12-23')).body).toMatchObject({ timeZone: 'Asia/Seoul', count: 1 });
    expect((await list('2026-12-21', '2026-12-22')).body.count).toBe(0);
  });
});

describe('날짜 경계', () => {
  it('00:00과 08:59 일정은 그날에만 나온다', () => {
    for (const at of ['00:00', '08:59']) {
      const e = kst(`2026-12-22T${at}`, '2026-12-22T10:00');
      expect([count(e, '2026-12-21'), count(e, '2026-12-22')]).toEqual([0, 1]);
    }
  });
  it.each([
    ['22:00~24:00', kst('2026-12-24T22:00', '2026-12-25T00:00'), 1, 0],
    ['00:00~24:00 시각 일정', kst('2026-12-24T00:00', '2026-12-25T00:00'), 1, 0],
    ['매주 22:00~24:00', kst('2026-12-17T22:00', '2026-12-18T00:00', { recurrenceFrequency: 'weekly' }), 1, 0],
    ['22:00~23:59', kst('2026-12-24T22:00', '2026-12-24T23:59'), 1, 0],
    ['23:00~01:00', kst('2026-12-24T23:00', '2026-12-25T01:00'), 1, 1],
    ['시작과 종료가 같음', kst('2026-12-24T10:00', '2026-12-24T10:00'), 1, 0],
    ['자정에 시작하고 끝남', kst('2026-12-25T00:00', '2026-12-25T00:00'), 0, 1],
    ['종일', event({ allDay: true, startDate: '2026-12-24', endDate: '2026-12-25' }), 1, 0],
  ])('%s', (_name, e, on24, on25) => {
    expect([count(e, '2026-12-24'), count(e, '2026-12-25')]).toEqual([on24, on25]);
  });
  it('UTC보다 늦은 시간대도 그곳의 자정으로 나눈다', () => {
    const e = event({ startAt: '2026-12-25T03:00:00.000Z', endAt: '2026-12-25T05:00:00.000Z' }); // 뉴욕 24일 22:00~24:00
    expect([count(e, '2026-12-24', 'America/New_York'), count(e, '2026-12-25', 'America/New_York')]).toEqual([1, 0]);
  });
  it('종일 일정의 날짜는 시간대와 관계없다', () => {
    const e = event({ allDay: true, startDate: '2026-12-24', endDate: '2026-12-25' });
    for (const zone of ['Asia/Seoul', 'UTC', 'America/New_York']) {
      expect(occurrencesInRange(e, '2026-12-24', '2026-12-25', zone).map((o) => o.start)).toEqual(['2026-12-24']);
      expect(count(e, '2026-12-25', zone)).toBe(0);
    }
  });
});

describe('서머타임', () => {
  const ny = (over: Record<string, unknown>, from: string, to: string) => occurrencesInRange(event(over), from, to, 'America/New_York');
  it('전환 앞뒤로 현지 시각과 길이를 지킨다', () => {
    const at9 = { startAt: '2026-10-25T13:00:00.000Z', endAt: '2026-10-25T14:00:00.000Z', recurrenceFrequency: 'weekly' };
    expect(ny(at9, '2026-10-25', '2026-11-09').map((o) => [o.start, o.end])).toEqual([
      ['2026-10-25T13:00:00.000Z', '2026-10-25T14:00:00.000Z'],
      ['2026-11-01T14:00:00.000Z', '2026-11-01T15:00:00.000Z'],
      ['2026-11-08T14:00:00.000Z', '2026-11-08T15:00:00.000Z'],
    ]);
    expect(ny({ ...at9, startAt: '2027-03-07T14:00:00.000Z', endAt: '2027-03-07T15:00:00.000Z' }, '2027-03-14', '2027-03-15')[0]?.start)
      .toBe('2027-03-14T13:00:00.000Z');
  });
  it('자정을 넘는 회차는 전환 뒤에도 걸치는 날 조회에 나온다', () => {
    const late = { startAt: '2026-10-31T02:30:00.000Z', endAt: '2026-10-31T05:00:00.000Z', recurrenceFrequency: 'daily' }; // 22:30~01:00
    expect(ny(late, '2026-11-02', '2026-11-03').map((o) => o.start)).toEqual(['2026-11-02T03:30:00.000Z', '2026-11-03T03:30:00.000Z']);
  });
  it('없는 시각은 한 시간 뒤로, 두 번 있는 시각은 앞의 것으로 본다', () => {
    expect(new Date(fromWallMs(Date.parse('2027-03-14T02:30:00Z'), 'America/New_York')).toISOString()).toBe('2027-03-14T07:30:00.000Z');
    expect(new Date(fromWallMs(Date.parse('2026-11-01T01:30:00Z'), 'America/New_York')).toISOString()).toBe('2026-11-01T05:30:00.000Z');
  });
});

it('날짜 전용 필드가 없는 옛 파일의 종료일과 제외 날짜는 사용자 시간대의 날짜로 읽는다', () => {
  const e = kst('2026-12-01T10:00', '2026-12-01T11:00', {
    recurrenceFrequency: 'daily',
    recurrenceUntil: '2026-12-03T15:00:00.000Z', // 한국 12월 4일 00:00
    recurrenceExcludedDates: ['2026-12-01T15:00:00.000Z'], // 한국 12월 2일 00:00
  });
  expect(occurrencesInRange(e, '2026-12-01', '2026-12-10', 'Asia/Seoul').map((o) => o.start.slice(0, 10))).toEqual(['2026-12-01', '2026-12-03', '2026-12-04']);
});
