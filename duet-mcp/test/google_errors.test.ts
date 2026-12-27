import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { DailyOAuthProvider } from '../src/auth.js';
import { encrypt, sha256 } from '../src/crypto.js';
import { MemoryStore } from '../src/store.js';
import { callTool, fakeDrive } from './helpers.js';

const KEY = Buffer.alloc(32, 7).toString('base64');
const SECRET = 'raw-google-detail';
const ok = () => Response.json({ access_token: 'g-access', expires_in: 3600 });

/** 연결은 돼 있고 기억한 접근 토큰은 없는 서버. */
async function connected(google: () => Response | Promise<Response>) {
  const store = new MemoryStore();
  await store.set('google', sha256('sub-1'), { refreshTokenEnc: encrypt('g-refresh', KEY) });
  const state = { google };
  const p = new DailyOAuthProvider(
    { baseUrl: 'https://x.test', googleClientId: 'cid', googleClientSecret: 'sec', tokenEncKey: KEY, allowedGoogleSubs: [], allowedRedirectHosts: [],
      fetchImpl: (async () => state.google()) as typeof fetch },
    store,
  );
  return { state, list: () => callTool('list_categories', {}, () => p.driveAccessToken('sub-1')) };
}

let logs: ReturnType<typeof vi.spyOn>;
beforeEach(() => {
  fakeDrive({});
  logs = vi.spyOn(console, 'error').mockImplementation(() => {});
});
afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('Google 토큰 갱신 실패', () => {
  it.each([
    ['429', () => Response.json({ error: SECRET }, { status: 429 })],
    ['503', () => new Response(`<html>${SECRET}</html>`, { status: 503 })],
    ['시간 초과', () => Promise.reject(new DOMException(SECRET, 'TimeoutError'))],
    ['연결 실패', () => Promise.reject(new TypeError(SECRET))],
    ['invalid_grant가 아닌 400', () => Response.json({ error: 'invalid_request', error_description: SECRET }, { status: 400 })],
  ] as [string, () => Response | Promise<Response>][])('%s: 잠시 뒤 다시 하라고 안내하고, 풀리면 그대로 조회된다', async (_name, google) => {
    const { state, list } = await connected(google);
    const failed = await list();
    expect(failed.isError).toBe(true);
    expect(failed.body).toContain('잠시 뒤 다시 시도하세요');
    expect(failed.body).not.toContain('커넥터를 다시 연결하세요');
    expect(failed.body).not.toContain(SECRET);
    expect(JSON.stringify(logs.mock.calls)).not.toContain(SECRET);

    state.google = ok;
    expect((await list()).isError).toBe(false);
  });

  it('invalid_grant면 커넥터를 다시 연결하라고 안내한다', async () => {
    const { list } = await connected(() => Response.json({ error: 'invalid_grant', error_description: SECRET }, { status: 400 }));
    const { isError, body } = await list();
    expect(isError).toBe(true);
    expect(body).toContain('커넥터를 다시 연결하세요');
    expect(body).not.toContain(SECRET);
  });
});
