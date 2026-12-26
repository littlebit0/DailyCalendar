import { readFileSync } from 'node:fs';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { callTool, eventFile, fakeDrive } from './helpers.js';

afterEach(() => vi.unstubAllGlobals());

// 앱의 test/core/lms/mcp_lms_completion_test.dart가 after를 LMS 가져오기에 넣어 본다.
interface Case {
  name: string;
  completed: boolean;
  before: { completed: boolean; lms: Record<string, unknown> };
  after: { completed: boolean; lms: Record<string, unknown> };
}
const cases: Case[] = JSON.parse(readFileSync(new URL('../../test/fixtures/mcp_lms_completion_cases.json', import.meta.url), 'utf8'));
const ID = 'lms:abc';
const file = (over: Record<string, unknown> = {}) => eventFile(ID, { title: '[수업] 과제', ...cases[0]!.before, ...over });
const written = (writes: string[]) => JSON.parse(writes[0]!).event;

describe('LMS 일정', () => {
  it.each(cases)('$name: 사용자가 정한 완료 표시를 함께 쓴다', async (c) => {
    const writes = fakeDrive(file(c.before));
    expect((await callTool('set_completed', { id: ID, completed: c.completed })).isError).toBe(false);
    expect(written(writes)).toMatchObject({ completed: c.after.completed });
    expect(written(writes).lms).toEqual(c.after.lms);
  });

  it.each([
    ['delete_event', {}],
    ['update_event', { title: '새 제목' }],
    ['update_event', { memo: '메모', start: '2026-12-31T10:00:00+09:00' }],
    ['update_event', { location: null }],
  ])('%s %j은 거절하고 파일을 바꾸지 않는다', async (tool, args) => {
    const writes = fakeDrive(file());
    const res = await callTool(tool, { id: ID, ...args });
    expect(res).toMatchObject({ isError: true, body: { error: expect.stringContaining('LMS에서 가져온 일정') } });
    expect(writes).toHaveLength(0);
  });

  it('메모는 바꿀 수 있고 학교 정보는 그대로다', async () => {
    const writes = fakeDrive(file());
    await callTool('update_event', { id: ID, memo: '메모' });
    expect(written(writes)).toMatchObject({ memo: '메모', title: '[수업] 과제', lms: cases[0]!.before.lms });
  });

  it('학교 정보가 빠진 LMS 일정은 바꾸지 않는다', async () => {
    const writes = fakeDrive(file({ lms: undefined }));
    expect((await callTool('set_completed', { id: ID, completed: true })).isError).toBe(true);
    expect(writes).toHaveLength(0);
  });

  it('조회·검색 결과에 LMS 표시만 넣고 학교 계정 값은 넣지 않는다', async () => {
    fakeDrive({ ...file(), ...eventFile('plain') });
    const list = await callTool('list_events', { from: '2026-12-22', to: '2026-12-23', timeZone: 'Asia/Seoul' });
    expect(Object.fromEntries(list.body.events.map((e: { id: string; isLms: boolean }) => [e.id, e.isLms]))).toEqual({ [ID]: true, plain: false });
    const search = await callTool('search_events', { query: '과제' });
    expect(search.body.events[0]).toMatchObject({ isLms: true });
    for (const r of [list, search]) expect(JSON.stringify(r.body)).not.toMatch(/student@example|lmsUserId|ownerId/);
  });

  it('일반 일정의 완료·수정·삭제는 그대로 된다', async () => {
    for (const [tool, args] of [['set_completed', { completed: true }], ['update_event', { title: 'a' }], ['delete_event', {}]] as const) {
      const writes = fakeDrive(eventFile('plain'));
      expect((await callTool(tool, { id: 'plain', ...args })).isError).toBe(false);
      expect(written(writes).lms).toBeUndefined();
    }
  });
});
