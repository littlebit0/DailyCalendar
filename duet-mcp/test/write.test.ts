import { createHash } from 'node:crypto';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { changeEvent, createEvent } from '../src/drive.js';
import { applyChange, buildNewEvent, resolveCategory, usableCategories } from '../src/edit.js';
import { decodeEventFile } from '../src/events.js';

const NOW = new Date('2026-12-19T00:00:00.000Z');
const timed = () => buildNewEvent('e1', { title: '회의', start: '2026-12-21T10:00:00+09:00' }, NOW);

describe('buildNewEvent', () => {
  it('시각 일정은 UTC로 저장하고 기본 1시간', () => {
    expect(timed()).toMatchObject({ allDay: false, startAt: '2026-12-21T01:00:00.000Z', endAt: '2026-12-21T02:00:00.000Z' });
  });
  it('종일 일정의 end는 마지막 날 + 1로 저장한다', () => {
    const e = buildNewEvent('e1', { title: 't', start: '2026-12-31' }, NOW);
    expect(e).toMatchObject({ allDay: true, startDate: '2026-12-31', endDate: '2027-01-01' });
  });
  it('만든 일정은 앱 형식으로 다시 읽힌다', () => {
    const d = decodeEventFile('daily-sync-v2-event-e1.json', { schemaVersion: 2, type: 'event', event: timed() });
    expect(d?.event?.title).toBe('회의');
  });
  it('오프셋 없는 시각, 없는 날짜, 거꾸로 된 구간, 빈 제목을 거부한다', () => {
    for (const bad of [
      { title: 't', start: '2026-12-21T10:00:00' },
      { title: 't', start: '2026-02-30' },
      { title: 't', start: '2026-12-21', end: '2026-12-20' },
      { title: ' ', start: '2026-12-21' },
    ]) expect(() => buildNewEvent('x', bad, NOW)).toThrow();
  });
});

describe('applyChange', () => {
  it('모르는 필드를 보존하고 시계가 빠른 기기보다 늦은 시각을 쓴다', () => {
    const prev = { ...timed(), futureField: 1, updatedAt: '2027-01-01T00:00:00.000Z' };
    const next = applyChange(prev, { kind: 'complete', completed: true }, NOW);
    expect(next).toMatchObject({ futureField: 1, completed: true, updatedAt: '2027-01-01T00:00:00.001Z' });
  });
  it('삭제는 tombstone', () => {
    const next = applyChange(timed(), { kind: 'delete' }, NOW);
    expect(next.deletedAt).toBe(next.updatedAt);
    expect(next.title).toBe('회의');
  });
  it('start만 옮기면 길이를 유지한다', () => {
    const t = applyChange(timed(), { kind: 'update', input: { start: '2026-12-22T15:00:00+09:00' } }, NOW);
    expect(t).toMatchObject({ startAt: '2026-12-22T06:00:00.000Z', endAt: '2026-12-22T07:00:00.000Z' });
    const days = buildNewEvent('d', { title: 't', start: '2026-12-01', end: '2026-12-03' }, NOW);
    const moved = applyChange(days, { kind: 'update', input: { start: '2026-12-10' } }, NOW);
    expect(moved).toMatchObject({ startDate: '2026-12-10', endDate: '2026-12-13' });
  });
  it('반복 일정과 삭제된 일정은 거부한다', () => {
    expect(() => applyChange({ ...timed(), recurrenceFrequency: 'weekly' }, { kind: 'delete' }, NOW)).toThrow();
    expect(() => applyChange({ ...timed(), deletedAt: NOW.toISOString() }, { kind: 'delete' }, NOW)).toThrow();
  });
});

describe('Drive 쓰기', () => {
  afterEach(() => vi.unstubAllGlobals());

  function fakeDrive(opts: { conflicts?: number; content?: string } = {}) {
    let content = opts.content ?? JSON.stringify({ schemaVersion: 2, type: 'event', event: timed() });
    let conflicts = opts.conflicts ?? 0;
    const writes: { method: string; headers: Record<string, string>; body: string }[] = [];
    vi.stubGlobal('fetch', async (url: string, init: { method?: string; headers: Record<string, string>; body?: string }) => {
      if (init.method) {
        writes.push({ method: init.method, headers: init.headers, body: init.body! });
        if (conflicts-- > 0) return new Response('', { status: 412 });
        content = init.body!;
        return new Response('{}');
      }
      if (url.includes('/drive/v2/')) {
        return Response.json({ etag: '"v1"', md5Checksum: createHash('md5').update(content).digest('hex') });
      }
      if (url.includes('alt=media')) return new Response(content);
      return Response.json({ files: [{ id: 'f1', name: 'daily-sync-v2-event-e1.json' }] });
    });
    return writes;
  }

  it('If-Match로 쓰고, 412면 다시 읽어 재시도한다', async () => {
    const writes = fakeDrive({ conflicts: 1 });
    await changeEvent(async () => 't', 'e1', { kind: 'complete', completed: true });
    expect(writes).toHaveLength(2);
    expect(writes[1]!.headers['if-match']).toBe('"v1"');
    expect(JSON.parse(writes[1]!.body).event.completed).toBe(true);
  });
  it('계속 충돌하면 실패한다', async () => {
    fakeDrive({ conflicts: 9 });
    await expect(changeEvent(async () => 't', 'e1', { kind: 'delete' })).rejects.toThrow('동시에');
  });
  it('읽을 수 없는 파일은 덮어쓰지 않는다', async () => {
    const writes = fakeDrive({ content: '{"schemaVersion":3}' });
    await expect(changeEvent(async () => 't', 'e1', { kind: 'delete' })).rejects.toThrow();
    expect(writes).toHaveLength(0);
  });
  it('생성은 appDataFolder에 POST 한 번', async () => {
    const writes = fakeDrive();
    await createEvent(async () => 't', { title: '새 일정', start: '2026-12-25' });
    expect(writes).toHaveLength(1);
    expect(writes[0]!.body).toContain('appDataFolder');
  });
});

describe('분류', () => {
  afterEach(() => vi.unstubAllGlobals());
  const settings = { updatedAt: '2026-12-01T00:00:00Z', settings: { categories: [{ id: 'basic', label: '개인', colorValue: 123, locked: false }] } };
  function fake() {
    const writes: string[] = [];
    vi.stubGlobal('fetch', async (url: string, init: { method?: string; body?: string }) => {
      if (init.method) {
        writes.push(init.body!);
        return new Response('{}');
      }
      if (url.includes('alt=media')) return Response.json(settings);
      return Response.json({ files: [{ id: 's', name: 'daily-sync-v2-settings.json' }] });
    });
    return writes;
  }
  it('설정의 이름과 색을 쓴다', async () => {
    fake();
    const e = await createEvent(async () => 't', { title: 't', start: '2026-12-25', category: '개인' });
    expect(e).toMatchObject({ category: 'basic', categoryLabel: '개인', colorValue: 123 });
  });
  it('없는 분류는 만들지 않는다', async () => {
    const writes = fake();
    await expect(createEvent(async () => 't', { title: 't', start: '2026-12-25', category: '없음' })).rejects.toThrow('개인');
    expect(writes).toHaveLength(0);
  });
  it('잠긴 공휴일 분류는 이름과 id 모두 쓰지 못한다', async () => {
    const holiday = { id: 'holiday', label: '쉬는 날', colorValue: 1, locked: true };
    const basic = { id: 'basic', label: '기본', colorValue: 2, locked: false };
    expect(usableCategories([holiday, basic])).toEqual([basic]);
    for (const name of ['쉬는 날', 'holiday']) {
      expect(() => resolveCategory([holiday, basic], name)).toThrow('가능한 분류: 기본');
    }
    const writes = fake();
    settings.settings.categories.push(holiday);
    await expect(createEvent(async () => 't', { title: 't', start: '2026-12-25', category: '쉬는 날' })).rejects.toThrow('개인');
    settings.settings.categories.pop();
    expect(writes).toHaveLength(0);
  });
  it('수정에서 분류를 바꾸면 색도 바뀐다', () => {
    const next = applyChange(timed(), { kind: 'update', input: {}, category: { id: 'custom_a', label: 'a', colorValue: 5, locked: false } }, NOW);
    expect(next).toMatchObject({ category: 'custom_a', categoryLabel: 'a', colorValue: 5 });
  });
});
