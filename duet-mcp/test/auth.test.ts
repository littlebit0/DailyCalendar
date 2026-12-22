import { describe, expect, it } from 'vitest';
import { createHash } from 'node:crypto';
import { InvalidGrantError, InvalidTokenError } from '@modelcontextprotocol/sdk/server/auth/errors.js';
import { DailyOAuthProvider, DRIVE_APPDATA_SCOPE } from '../src/auth.js';
import { decrypt, encrypt } from '../src/crypto.js';
import { MemoryStore } from '../src/store.js';

const KEY = Buffer.alloc(32, 7).toString('base64');
const idToken = (sub: string) => `h.${Buffer.from(JSON.stringify({ sub })).toString('base64url')}.s`;

function make(opts: { subs?: string[]; scope?: string } = {}) {
  const calls: URLSearchParams[] = [];
  const fetchImpl = (async (_u: unknown, init: { body: URLSearchParams }) => {
    calls.push(init.body);
    const grant = init.body.get('grant_type');
    const body = grant === 'authorization_code'
      ? { refresh_token: 'g-refresh', id_token: idToken('sub-1'), scope: opts.scope ?? `openid ${DRIVE_APPDATA_SCOPE}` }
      : { access_token: 'g-access', expires_in: 3600 };
    return new Response(JSON.stringify(body), { status: 200 });
  }) as unknown as typeof fetch;
  const store = new MemoryStore();
  const p = new DailyOAuthProvider(
    { baseUrl: 'https://x.test', googleClientId: 'cid', googleClientSecret: 'sec', tokenEncKey: KEY,
      allowedGoogleSubs: opts.subs ?? [], allowedRedirectHosts: ['claude.ai'], fetchImpl },
    store,
  );
  return { p, store, calls };
}

async function register(p: DailyOAuthProvider) {
  return p.clientsStore.registerClient!({ redirect_uris: ['https://claude.ai/api/mcp/auth_callback'] } as never);
}

describe('crypto', () => {
  it('암호화 왕복', () => expect(decrypt(encrypt('비밀', KEY), KEY)).toBe('비밀'));
  it('변조하면 실패', () => {
    const b = Buffer.from(encrypt('x', KEY), 'base64url');
    b[b.length - 1] ^= 1;
    expect(() => decrypt(b.toString('base64url'), KEY)).toThrow();
  });
});

describe('DailyOAuthProvider', () => {
  it('허용되지 않은 redirect URI 등록을 거부한다', async () => {
    const { p } = make();
    await expect(p.clientsStore.registerClient!({ redirect_uris: ['https://evil.test/cb'] } as never)).rejects.toThrow();
  });

  it('전체 흐름: authorize → callback → code 교환 → 접근 → Drive 토큰', async () => {
    const { p } = make();
    const client = await register(p);
    let loc = '';
    await p.authorize(client, { codeChallenge: 'ch', redirectUri: 'https://claude.ai/api/mcp/auth_callback', state: 'st' },
      { redirect: (u: string) => { loc = u; } } as never);
    const state = new URL(loc).searchParams.get('state')!;
    expect(new URL(loc).searchParams.get('scope')).toContain(DRIVE_APPDATA_SCOPE);

    const back = new URL(await p.handleGoogleCallback('gcode', state));
    expect(back.searchParams.get('state')).toBe('st');
    const code = back.searchParams.get('code')!;
    expect(await p.challengeForAuthorizationCode(client, code)).toBe('ch');

    const tokens = await p.exchangeAuthorizationCode(client, code);
    await expect(p.exchangeAuthorizationCode(client, code)).rejects.toThrow(); // 1회용
    const info = await p.verifyAccessToken(tokens.access_token);
    expect(info.extra?.sub).toBe('sub-1');
    expect(await p.driveAccessToken('sub-1')).toBe('g-access');

    const next = await p.exchangeRefreshToken(client, tokens.refresh_token!);
    await expect(p.exchangeRefreshToken(client, tokens.refresh_token!)).rejects.toThrow(); // 회전
    expect((await p.verifyAccessToken(next.access_token)).extra?.sub).toBe('sub-1');
  });

  it('Google refresh token은 평문으로 저장되지 않는다', async () => {
    const { p, store } = make();
    const client = await register(p);
    let loc = '';
    await p.authorize(client, { codeChallenge: 'c', redirectUri: 'https://claude.ai/api/mcp/auth_callback' }, { redirect: (u: string) => { loc = u; } } as never);
    await p.handleGoogleCallback('g', new URL(loc).searchParams.get('state')!);
    const rec = await store.get<{ refreshTokenEnc: string }>('google', createHash('sha256').update('sub-1').digest('base64url'));
    expect(JSON.stringify(rec)).not.toContain('g-refresh');
  });

  it('허용 목록 밖 계정과 Drive 권한 거부를 막는다', async () => {
    for (const opts of [{ subs: ['other'] }, { scope: 'openid' }]) {
      const { p } = make(opts);
      const client = await register(p);
      let loc = '';
      await p.authorize(client, { codeChallenge: 'c', redirectUri: 'https://claude.ai/api/mcp/auth_callback' }, { redirect: (u: string) => { loc = u; } } as never);
      await expect(p.handleGoogleCallback('g', new URL(loc).searchParams.get('state')!)).rejects.toThrow();
    }
  });

  it('모르는 state와 모르는 토큰을 거부한다', async () => {
    const { p } = make();
    await expect(p.handleGoogleCallback('g', 'nope')).rejects.toThrow();
    await expect(p.verifyAccessToken('nope')).rejects.toThrow();
  });
});

async function login(p: DailyOAuthProvider) {
  const client = await register(p);
  let loc = '';
  await p.authorize(client, { codeChallenge: 'c', redirectUri: 'https://claude.ai/api/mcp/auth_callback' }, { redirect: (u: string) => { loc = u; } } as never);
  const back = new URL(await p.handleGoogleCallback('g', new URL(loc).searchParams.get('state')!));
  return { client, code: back.searchParams.get('code')! };
}
const fulfilled = (r: PromiseSettledResult<unknown>[]) => r.filter((x) => x.status === 'fulfilled').length;

describe('동시 요청', () => {
  it('같은 code와 refresh token은 한 번만 쓰인다', async () => {
    const { p } = make();
    const { client, code } = await login(p);
    const codes = await Promise.allSettled([p.exchangeAuthorizationCode(client, code), p.exchangeAuthorizationCode(client, code)]);
    expect(fulfilled(codes)).toBe(1);
    const tokens = (codes.find((r) => r.status === 'fulfilled') as PromiseFulfilledResult<{ refresh_token?: string }>).value;
    const refreshed = await Promise.allSettled([
      p.exchangeRefreshToken(client, tokens.refresh_token!),
      p.exchangeRefreshToken(client, tokens.refresh_token!),
    ]);
    expect(fulfilled(refreshed)).toBe(1);
  });
});

describe('허용 목록 변경', () => {
  it('빠진 계정은 기존 접근·갱신 토큰도 거부한다', async () => {
    const subs = ['sub-1'];
    const { p } = make({ subs });
    const { client, code } = await login(p);
    const tokens = await p.exchangeAuthorizationCode(client, code);
    subs[0] = 'other';
    await expect(p.verifyAccessToken(tokens.access_token)).rejects.toBeInstanceOf(InvalidTokenError);
    await expect(p.exchangeRefreshToken(client, tokens.refresh_token!)).rejects.toBeInstanceOf(InvalidGrantError);
  });
  it('모르는 토큰은 401이 되는 오류 형식이다', async () => {
    const { p } = make();
    await expect(p.verifyAccessToken('nope')).rejects.toBeInstanceOf(InvalidTokenError);
    // 메시지는 WWW-Authenticate 헤더에 실리므로 ASCII여야 한다(아니면 500).
    const error = await p.verifyAccessToken('nope').catch((e: Error) => e);
    expect((error as Error).message).toMatch(/^[\x20-\x7e]+$/);
  });
});
