import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { callTool, eventFile, fakeDrive } from './helpers.js';

beforeEach(() => vi.useFakeTimers({ shouldAdvanceTime: true, advanceTimeDelta: 500 }));
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

const BAD = 'daily-sync-v2-event-bad.json';
const list = () => callTool('list_events', { from: '2026-12-22', to: '2026-12-23', timeZone: 'Asia/Seoul' });

describe('읽을 수 없는 일정 파일', () => {
  it.each([
    ['JSON이 아닌 내용', { [BAD]: '{broken' }],
    ['빈 파일', { [BAD]: '' }],
    ['잘못된 startAt', eventFile('bad', { startAt: 'x' })],
    ['잘못된 endAt', eventFile('bad', { endAt: 'x' })],
    ['반복 일정의 잘못된 startAt', eventFile('bad', { startAt: 'x', recurrenceFrequency: 'weekly' })],
    ['없는 날짜 2026-00-10', eventFile('bad', { allDay: true, startDate: '2026-00-10', endDate: '2026-12-23' })],
    ['없는 날짜 2026-13-45', eventFile('bad', { allDay: true, startDate: '2026-13-45', endDate: '2026-13-46' })],
    ['잘못된 updatedAt', eventFile('bad', { updatedAt: 'x' })],
  ])('%s: 나머지를 돌려주고 건너뛴 수를 센다', async (_name, bad) => {
    fakeDrive({ ...eventFile('good'), ...(bad as Record<string, unknown>) });
    expect((await list()).body).toMatchObject({ count: 1, skippedUnreadableFiles: 1 });
    expect((await callTool('search_events', { query: 'good' })).body).toMatchObject({ count: 1, skippedUnreadableFiles: 1 });
    expect((await callTool('get_event', { id: 'good' })).body).toMatchObject({ id: 'good', skippedUnreadableFiles: 1 });
    expect(await callTool('get_event', { id: 'bad' })).toMatchObject({ isError: true, body: { skippedUnreadableFiles: 1 } });
  });

  it('조회 중 지워진 파일은 세지 않고 뺀다', async () => {
    fakeDrive({ ...eventFile('good'), [BAD]: 404 });
    expect((await list()).body).toMatchObject({ count: 1, skippedUnreadableFiles: 0 });
  });

  it.each([401, 403, 429, 503])('HTTP %i은 일부만 읽은 결과로 답하지 않는다', async (status) => {
    fakeDrive({ ...eventFile('good'), [BAD]: status });
    expect((await list()).isError).toBe(true);
  });

  it('수정·삭제는 안내하고 파일을 바꾸지 않는다', async () => {
    const writes = fakeDrive({ [BAD]: '{broken' });
    for (const [tool, args] of [['delete_event', {}], ['update_event', { title: '새 제목' }]] as const) {
      const res = await callTool(tool, { id: 'bad', ...args });
      expect(res).toEqual({ isError: true, body: { error: '읽을 수 없는 일정 파일이 있어 변경하지 않았습니다.' } });
    }
    expect(writes).toHaveLength(0);
  });
});

describe('읽을 수 없는 설정 파일', () => {
  const SETTINGS = 'daily-sync-v2-settings.json';
  const settings = { updatedAt: '2026-12-01T00:00:00Z', settings: { categories: [{ id: 'a', label: '학교', colorValue: 1 }] } };
  it('읽을 수 있는 설정 파일의 분류를 쓴다', async () => {
    fakeDrive({ [SETTINGS]: '{broken', [`${SETTINGS}#2`]: settings });
    expect((await callTool('list_categories', {})).body).toEqual({ categories: ['학교'] });
  });
  it('하나도 읽을 수 없으면 기본 분류로 답하지 않는다', async () => {
    fakeDrive({ [SETTINGS]: '{broken' });
    const res = await callTool('list_categories', {});
    expect(res.isError).toBe(true);
    expect(res.body).toContain('분류 설정 파일을 읽을 수 없습니다');
  });
  it('설정 파일이 없으면 기본 분류다', async () => {
    fakeDrive({});
    expect((await callTool('list_categories', {})).body.categories).toContain('기본');
  });
});
