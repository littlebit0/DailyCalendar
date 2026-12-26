import type { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { z } from 'zod';
import { BRIEFING_PLAN } from './briefing.js';
import { changeEvent, createEvent, loadCategories, loadEntries } from './drive.js';
import { EditError, usableCategories } from './edit.js';
import { isDate, occurrencesInRange, type DailyEvent } from './events.js';
import { isTimeZone } from './timezone.js';

const ymd = z.string().refine(isDate, { error: '실제로 있는 날짜를 YYYY-MM-DD로 줘야 합니다.' });
const MAX_RANGE_DAYS = 366;
const MAX_SEARCH_RESULTS = 50;
const TIME_ZONE_HELP = 'timeZone에 사용자가 있는 곳의 시간대 이름을 넣는다. 예: Asia/Seoul, America/New_York';
const timeZone = z.string({ error: TIME_ZONE_HELP }).refine(isTimeZone, { error: TIME_ZONE_HELP }).describe('사용자가 있는 곳의 시간대 이름(IANA). 예: Asia/Seoul');

function text(value: unknown) {
  return { content: [{ type: 'text' as const, text: JSON.stringify(value, null, 2) }] };
}

const failed = (error: string) => ({ ...text({ error }), isError: true });

function describe(e: DailyEvent) {
  const { recurrence: r, ...rest } = e;
  return { ...rest, recurrence: r.frequency === 'none' ? null : r };
}

const fields = {
  memo: z.string().max(5000).nullable().optional(),
  location: z.string().max(500).nullable().optional(),
  start: z.string().optional(),
  end: z.string().optional(),
};

const TIME_HELP =
  '종일 일정은 start/end를 YYYY-MM-DD(end는 마지막 날, 포함)로, 시각 일정은 오프셋 있는 ISO 8601(예: 2026-12-21T10:00:00+09:00)로 준다.';

/** 저장 결과의 핵심만 돌려준다. 종일 end는 저장 형식(배타적)이다. */
function saved(e: Record<string, unknown>) {
  const { id, title, allDay, startAt, endAt, startDate, endDate, completed, deletedAt } = e;
  return text({ ok: true, event: { id, title, allDay, start: startDate ?? startAt, end: endDate ?? endAt, completed, deletedAt } });
}

async function write(run: () => Promise<Record<string, unknown>>) {
  try {
    return saved(await run());
  } catch (e) {
    if (e instanceof EditError) return failed(e.message);
    throw e;
  }
}

/** getToken: 현재 요청 사용자의 Drive 접근 토큰을 돌려준다. */
export function registerTools(server: McpServer, getToken: () => Promise<string>): void {
  server.registerTool(
    'setup_briefing',
    {
      description: '사용자가 일정·할 일 알림, 브리핑, 먼저 메시지 보내기를 원하면 호출한다. 돌려주는 계획대로 예약 작업을 만든다.',
      inputSchema: {},
      annotations: { readOnlyHint: true },
    },
    async () => ({ content: [{ type: 'text' as const, text: BRIEFING_PLAN }] }),
  );

  server.registerTool(
    'list_events',
    {
      description:
        'Daily 일정 조회. from 이상 to 미만(YYYY-MM-DD, timeZone의 날짜) 구간에 걸치는 일정과 반복 발생분. 종일 일정은 날짜(end는 다음 날, 배타적), 시각 일정은 UTC. ' +
        `한 번에 ${MAX_RANGE_DAYS}일까지 조회한다.`,
      inputSchema: { from: ymd, to: ymd, timeZone },
      annotations: { readOnlyHint: true },
    },
    async ({ from, to, timeZone }) => {
      const days = (Date.parse(to) - Date.parse(from)) / 86_400_000;
      if (days <= 0) return failed('to는 from보다 뒤여야 합니다. to 날짜는 결과에 들어가지 않습니다.');
      if (days > MAX_RANGE_DAYS) return failed(`한 번에 ${MAX_RANGE_DAYS}일까지 조회할 수 있습니다. 기간을 나눠 다시 조회하세요.`);
      const { entries, skipped } = await loadEntries(await getToken());
      const items = entries
        .flatMap((en) => (en.event ? occurrencesInRange(en.event, from, to, timeZone) : []))
        .sort((a, b) => a.start.localeCompare(b.start))
        .map((o) => ({ ...describe(o.event), start: o.start, end: o.end }));
      return text({ timeZone, count: items.length, skippedUnreadableFiles: skipped, events: items });
    },
  );

  server.registerTool(
    'get_event',
    { description: 'Daily 일정 한 건 조회(ID).', inputSchema: { id: z.string().min(1) }, annotations: { readOnlyHint: true } },
    async ({ id }) => {
      const { entries, skipped } = await loadEntries(await getToken());
      const hit = entries.find((e) => e.id === id && e.event);
      return hit?.event
        ? text({ ...describe(hit.event), skippedUnreadableFiles: skipped })
        : { ...text({ error: '일정을 찾지 못했습니다.', skippedUnreadableFiles: skipped }), isError: true };
    },
  );

  server.registerTool(
    'search_events',
    {
      description:
        'Daily 일정 제목·메모·장소 검색. 반복 일정은 원본 한 건만 돌려준다. ' +
        `시작 시각순이며, ${MAX_SEARCH_RESULTS}건을 넘으면 시작이 늦은 ${MAX_SEARCH_RESULTS}건만 돌려준다. total은 찾은 전체 건수이고, truncated가 true면 검색어를 더 자세히 해서 다시 찾는다.`,
      inputSchema: { query: z.string().min(1).max(100) },
      annotations: { readOnlyHint: true },
    },
    async ({ query }) => {
      const q = query.toLowerCase();
      const { entries, skipped } = await loadEntries(await getToken());
      const hits = entries
        .map((e) => e.event)
        .filter((e): e is DailyEvent => e !== null)
        .filter((e) => [e.title, e.memo, e.location].some((f) => f?.toLowerCase().includes(q)))
        .sort((a, b) => a.start.localeCompare(b.start) || a.id.localeCompare(b.id));
      const shown = hits.slice(-MAX_SEARCH_RESULTS);
      return text({ total: hits.length, count: shown.length, truncated: shown.length < hits.length, skippedUnreadableFiles: skipped, events: shown.map(describe) });
    },
  );

  server.registerTool(
    'list_categories',
    { description: 'Daily 앱의 일정 분류 목록. 일정을 만들기 전에 사용자에게 분류를 물을 때 쓴다.', inputSchema: {}, annotations: { readOnlyHint: true } },
    async () => text({ categories: usableCategories(await loadCategories(await getToken())).map((c) => c.label) }),
  );

  server.registerTool(
    'create_event',
    {
      description: `Daily에 비반복 일정을 새로 만든다. 사용자가 분류를 말하지 않았으면 만들기 전에 list_categories로 목록을 보여 주고 어느 분류로 할지 묻는다. 임의로 고르지 않는다. ${TIME_HELP} 응답을 못 받았으면 다시 만들기 전에 list_events로 확인한다.`,
      inputSchema: { ...fields, title: z.string().min(1).max(300), start: z.string(), allDay: z.boolean().optional(), category: z.string().min(1) },
      annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false },
    },
    async (input) => write(async () => createEvent(await getToken(), input)),
  );

  server.registerTool(
    'update_event',
    {
      description: `비반복 일정 수정. 준 필드만 바뀐다. ${TIME_HELP} isLms가 true인 일정은 memo와 category만 바꿀 수 있다.`,
      inputSchema: { ...fields, id: z.string().min(1), title: z.string().min(1).max(300).optional(), allDay: z.boolean().optional(), category: z.string().min(1).optional() },
      annotations: { readOnlyHint: false, destructiveHint: true },
    },
    async ({ id, ...input }) => write(async () => changeEvent(await getToken(), id, { kind: 'update', input })),
  );

  server.registerTool(
    'delete_event',
    {
      description: '비반복 일정 삭제. isLms가 true인 일정은 지울 수 없다. 모든 기기에 반영된다. 실행 전에 사용자에게 어떤 일정인지 확인받는다.',
      inputSchema: { id: z.string().min(1) },
      annotations: { readOnlyHint: false, destructiveHint: true },
    },
    async ({ id }) => write(async () => changeEvent(await getToken(), id, { kind: 'delete' })),
  );

  server.registerTool(
    'set_completed',
    {
      description: '비반복 일정의 완료 표시를 켜거나 끈다.',
      inputSchema: { id: z.string().min(1), completed: z.boolean() },
      annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true },
    },
    async ({ id, completed }) => write(async () => changeEvent(await getToken(), id, { kind: 'complete', completed })),
  );
}
