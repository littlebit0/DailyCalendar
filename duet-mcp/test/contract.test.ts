import { readFileSync } from 'node:fs';
import { expect, it } from 'vitest';
import { buildNewEvent, type Category, type EventInput } from '../src/edit.js';
import { decodeEventFile } from '../src/events.js';

// 앱의 test/core/sync/mcp_event_file_contract_test.dart가 같은 파일로 앱 쪽 읽기·쓰기를 확인한다.
type Json = Record<string, unknown>;
const fixture: {
  app: { name: string; event: Json; read: Json }[];
  connector: { name: string; now: string; input: EventInput; category: Category; event: Json }[];
} = JSON.parse(readFileSync(new URL('../../test/fixtures/mcp_event_files.json', import.meta.url), 'utf8'));

it.each(fixture.app)('앱이 쓴 파일을 읽는다: $name', ({ event, read }) => {
  const entry = decodeEventFile(`daily-sync-v2-event-${event.id}.json`, { schemaVersion: 2, type: 'event', event });
  expect(entry).toMatchObject({ id: event.id, deleted: false });
  expect(entry!.event).toEqual(read);
});

it.each(fixture.connector)('앱이 읽는 파일을 쓴다: $name', ({ now, input, category, event }) => {
  expect(buildNewEvent(String(event.id), input, new Date(now), category)).toEqual(event);
});

it('새 일정은 앱이 쓰는 필드만 쓴다', () => {
  // 뒤의 둘은 앱도 쓰지만, 값이 기기 시간대에 따라 달라 예시 파일에서 뺐다.
  const appKeys = new Set([...fixture.app.flatMap((c) => Object.keys(c.event)), 'recurrenceUntil', 'recurrenceExcludedDates']);
  for (const c of fixture.connector) expect(Object.keys(c.event).filter((k) => !appKeys.has(k))).toEqual([]);
});
