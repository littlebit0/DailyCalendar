import { afterEach, describe, expect, it, vi } from 'vitest';
import { applyChange, buildNewEvent, EditError } from '../src/edit.js';
import { callTool, eventFile, fakeDrive } from './helpers.js';

afterEach(() => vi.unstubAllGlobals());

const NOW = new Date('2026-12-24T00:00:00Z');
const many = (n: number) =>
  Object.assign({}, ...Array.from({ length: n }, (_, i) => {
    // 파일 순서와 시작 순서를 다르게 둔다.
    const day = (i * 37) % n;
    const at = Date.UTC(2026, 0, 1 + day, 1);
    return eventFile(`e${i}`, { title: `회의 ${day}`, startAt: new Date(at).toISOString(), endAt: new Date(at + 3_600_000).toISOString() });
  })) as Record<string, unknown>;

describe('search_events', () => {
  it('50건을 넘으면 시작이 늦은 50건과 전체 건수를 돌려준다', async () => {
    fakeDrive(many(70));
    const { body } = await callTool('search_events', { query: '회의' });
    expect(body).toMatchObject({ total: 70, count: 50, truncated: true });
    expect(body.events.map((e: { title: string }) => e.title)).toEqual(Array.from({ length: 50 }, (_, i) => `회의 ${i + 20}`));
  });

  it('50건 이하면 시작 시각순으로 모두 돌려준다', async () => {
    fakeDrive(many(50));
    const { body } = await callTool('search_events', { query: '회의' });
    expect(body).toMatchObject({ total: 50, count: 50, truncated: false });
    expect(body.events.map((e: { title: string }) => e.title)).toEqual(Array.from({ length: 50 }, (_, i) => `회의 ${i}`));
  });
});

describe('list_events 구간', () => {
  const list = (from: string, to: string) => callTool('list_events', { from, to, timeZone: 'Asia/Seoul' });

  it.each([['2026-13-01', '2026-13-05'], ['2026-02-30', '2026-03-05'], ['2027-02-01', '2027-02-29']])('없는 날짜를 거절한다: %s ~ %s', async (from, to) => {
    fakeDrive({});
    const { isError, body } = await list(from, to);
    expect(isError).toBe(true);
    expect(body).toContain('실제로 있는 날짜');
  });

  it('거꾸로 된 구간과 빈 구간을 거절한다', async () => {
    fakeDrive({});
    for (const to of ['2026-12-01', '2026-12-24']) {
      const { isError, body } = await list('2026-12-24', to);
      expect(isError).toBe(true);
      expect(body.error).toContain('to는 from보다 뒤');
    }
  });

  it('윤년 한 해까지 조회하고 더 길면 줄여 달라고 안내한다', async () => {
    fakeDrive({});
    expect((await list('2028-01-01', '2029-01-01')).isError).toBe(false);
    const { isError, body } = await list('2028-01-01', '2029-01-02');
    expect(isError).toBe(true);
    expect(body.error).toContain('366일까지');
  });
});

describe('없는 날짜로 저장', () => {
  const input = (start: string) => ({ title: 'x', category: '기본', start, end: '2028-12-31T00:00:00+09:00' });

  it.each(['2026-02-30', '2026-04-31', '2026-02-29'])('시각 일정을 만들지도 고치지도 않는다: %s', async (day) => {
    const start = `${day}T10:00:00+09:00`;
    const writes = fakeDrive(eventFile('e1'));
    for (const res of [
      await callTool('create_event', input(start)),
      await callTool('create_event', { title: 'x', category: '기본', start: '2026-01-01T00:00:00+09:00', end: start }),
      await callTool('update_event', { id: 'e1', start }),
    ]) {
      expect(res.isError).toBe(true);
      expect(res.body.error).toContain('없는 날짜입니다');
    }
    expect(writes).toEqual([]);
  });

  it('종일 일정도 없는 날짜를 안내와 함께 거절한다', async () => {
    const writes = fakeDrive(eventFile('e1'));
    for (const start of ['2026-13-01', '2026-02-30']) {
      const res = await callTool('create_event', { title: 'x', category: '기본', start, allDay: true });
      expect(res.isError).toBe(true);
      expect(res.body.error).toContain('실제로 있는 날짜');
    }
    expect(writes).toEqual([]);
  });

  it('윤년의 2월 29일은 저장한다', () => {
    const created = buildNewEvent('e1', { title: 'x', start: '2028-02-29T10:00:00+09:00' }, NOW);
    expect(created.startAt).toBe('2028-02-29T01:00:00.000Z');
    expect(applyChange(created, { kind: 'update', input: { start: '2028-02-29T12:00:00+09:00' } }, NOW).startAt).toBe('2028-02-29T03:00:00.000Z');
    expect(() => buildNewEvent('e1', { title: 'x', start: '2027-02-29T10:00:00+09:00' }, NOW)).toThrow(EditError);
  });
});
