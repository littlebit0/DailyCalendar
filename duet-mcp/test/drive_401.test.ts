import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { DailyOAuthProvider, DRIVE_APPDATA_SCOPE } from '../src/auth.js';
import { MemoryStore } from '../src/store.js';
import { callTool, eventFile, fakeDrive } from './helpers.js';

const idToken = `h.${Buffer.from(JSON.stringify({ sub: 'sub-1' })).toString('base64url')}.s`;

/** 접근 토큰을 발급·해제하는 가짜 Google과, 유효한 토큰만 받는 가짜 Drive. */
function google(files: Record<string, unknown>) {
  const writes = fakeDrive(files);
  const drive = globalThis.fetch;
  const valid = new Set<string>();
  const g = { valid, writes, issued: 0, driveCalls: 0, revoke: () => valid.clear(), rejectAll: false };
  vi.stubGlobal('fetch', async (url: string, init: { headers: Record<string, string> }) => {
    g.driveCalls += 1;
    const token = init.headers.authorization!.replace('Bearer ', '');
    await new Promise((r) => setTimeout(r, 1));
    if (g.rejectAll || !valid.has(token)) return new Response('', { status: 401 });
    return drive(url, init as never);
  });
  const tokenEndpoint = (async (_url: string, init: { body: URLSearchParams }) => {
    if (init.body.get('grant_type') === 'authorization_code') {
      return Response.json({ refresh_token: 'r', id_token: idToken, scope: DRIVE_APPDATA_SCOPE });
    }
    g.issued += 1;
    valid.add(`access-${g.issued}`);
    return Response.json({ access_token: `access-${g.issued}`, expires_in: 3600 });
  }) as unknown as typeof fetch;
  return { g, tokenEndpoint };
}

function instance(store: MemoryStore, fetchImpl: typeof fetch) {
  const p = new DailyOAuthProvider(
    { baseUrl: 'https://x.test', googleClientId: 'cid', googleClientSecret: 'sec', tokenEncKey: Buffer.alloc(32, 7).toString('base64'),
      allowedGoogleSubs: [], allowedRedirectHosts: ['claude.ai'], fetchImpl },
    store,
  );
  return {
    connect: async () => {
      let to = '';
      await p.authorize({ client_id: 'c1', redirect_uris: [] }, { codeChallenge: 'c', redirectUri: 'https://claude.ai/cb' }, { redirect: (u: string) => { to = u; } } as never);
      await p.handleGoogleCallback('code', new URL(to).searchParams.get('state')!);
    },
    call: (name: string, args: Record<string, unknown> = {}) => callTool(name, args, (rejected) => p.driveAccessToken('sub-1', rejected)),
  };
}

const range = { from: '2026-12-22', to: '2026-12-23', timeZone: 'Asia/Seoul' };
beforeEach(() => vi.spyOn(console, 'log').mockImplementation(() => {}));
afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

async function setup(files: Record<string, unknown> = eventFile('e1')) {
  const { g, tokenEndpoint } = google(files);
  const store = new MemoryStore();
  const first = instance(store, tokenEndpoint);
  await first.connect();
  expect((await first.call('list_events', range)).isError).toBe(false);
  return { g, first, second: instance(store, tokenEndpoint) };
}

describe('Drive가 접근 토큰을 401로 거절할 때', () => {
  it.each([
    ['list_events', range, 0],
    ['search_events', { query: 'e1' }, 0],
    ['get_event', { id: 'e1' }, 0],
    ['create_event', { title: '새 일정', start: '2026-12-25', category: '기본' }, 1],
    ['update_event', { id: 'e1', title: '바뀜' }, 1],
    ['set_completed', { id: 'e1', completed: true }, 1],
    ['delete_event', { id: 'e1' }, 1],
  ])('권한을 해제하고 다시 연결한 직후 된다: %s', async (name, args, writes) => {
    const { g, first } = await setup();
    g.revoke();
    await first.connect();
    expect((await first.call(name, args)).isError).toBe(false);
    expect(g.writes).toHaveLength(writes);
  });

  it('다른 인스턴스가 다시 연결을 처리했어도 다음 요청이 된다', async () => {
    const { g, first, second } = await setup();
    g.revoke();
    await second.connect();
    expect((await first.call('list_events', range)).isError).toBe(false);
  });

  it('쓰기 요청만 거절돼도 일정은 한 번만 만들어진다', async () => {
    const { g, first } = await setup();
    const inner = globalThis.fetch;
    vi.stubGlobal('fetch', async (url: string, init: { method?: string }) => {
      if (init.method && g.writes.length === 0 && g.issued === 1) g.revoke();
      return inner(url, init as never);
    });
    expect((await first.call('create_event', { title: '새 일정', start: '2026-12-25', category: '기본' })).isError).toBe(false);
    expect(g.issued).toBe(2);
    expect(g.writes).toHaveLength(1);
  });

  it('여러 파일에서 동시에 401이 나도 새 토큰은 한 번만 받는다', async () => {
    const files = Object.assign({}, ...Array.from({ length: 20 }, (_, i) => eventFile(`many-${i}`)));
    const { g, first } = await setup();
    fakeInto(files, g);
    const res = await first.call('list_events', range);
    expect(res.body.count).toBe(20);
    expect(g.issued).toBe(2);
  });

  it('새 토큰도 거절되면 한 번만 다시 시도하고 재연결을 안내한다', async () => {
    const { g, first } = await setup();
    g.rejectAll = true;
    g.driveCalls = 0;
    const { isError, body } = await first.call('list_events', range);
    expect(isError).toBe(true);
    expect(body).toContain('커넥터를 다시 연결하세요');
    expect(g.driveCalls).toBe(2);
    expect(g.issued).toBe(2);
  });

  it('쓰기는 5xx에서 다시 보내지 않는다', async () => {
    const { first } = await setup();
    const inner = globalThis.fetch;
    let posts = 0;
    vi.stubGlobal('fetch', async (url: string, init: { method?: string }) => {
      if (!init.method) return inner(url, init as never);
      posts += 1;
      return new Response('', { status: 503 });
    });
    expect((await first.call('create_event', { title: '새 일정', start: '2026-12-25', category: '기본' })).isError).toBe(true);
    expect(posts).toBe(1);
  });
});

/** 목록을 받은 뒤 내용을 받을 때 권한이 해제된 상황. */
function fakeInto(files: Record<string, unknown>, g: { valid: Set<string> }) {
  fakeDrive(files);
  const drive = globalThis.fetch;
  let listed = false;
  vi.stubGlobal('fetch', async (url: string, init: { headers: Record<string, string> }) => {
    const token = init.headers.authorization!.replace('Bearer ', '');
    await new Promise((r) => setTimeout(r, 1));
    if (!g.valid.has(token)) return new Response('', { status: 401 });
    const res = await drive(url, init as never);
    if (!listed) {
      listed = true;
      g.valid.clear();
    }
    return res;
  });
}
