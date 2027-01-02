import { createHash } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import type { Server } from 'node:http';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import { MemoryDb } from '../src/db.js';
import { ApiError } from '../src/errors.js';
import { SocialService } from '../src/service.js';
import { SharingService } from '../src/sharing.js';

let server: Server;
let service: SocialService;

beforeEach(async () => {
  const db = new MemoryDb();
  service = new SocialService(db);
  const app = createApp(service, new SharingService(db), async (c) => {
    if (c.provider !== 'google' || c.accessToken === 'bad') throw new ApiError(401, 'invalid_credential');
    return { provider: 'google', subject: c.accessToken };
  });
  server = await new Promise((resolve) => {
    const s = app.listen(0, '127.0.0.1', () => resolve(s));
  });
});
afterEach(() => {
  server.close();
  vi.restoreAllMocks();
});

async function call(method: string, path: string, token?: string, body?: unknown, headers: Record<string, string> = {}) {
  const res = await fetch(`http://127.0.0.1:${(server.address() as AddressInfo).port}${path}`, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers },
    body: body === undefined ? undefined : typeof body === 'string' ? body : JSON.stringify(body),
  });
  const text = await res.text();
  return { status: res.status, body: text ? JSON.parse(text) : undefined };
}
async function join(name: string) {
  const { body } = await call('POST', '/v1/session', undefined, { provider: 'google', accessToken: name });
  const me = await call('PUT', '/v1/me', body.token, { nickname: name });
  return { token: body.token as string, uid: me.body.uid as string, code: me.body.friendCode as string };
}

it('로그인부터 친구, 탈퇴까지 HTTP로 이어진다', async () => {
  const [a, b] = [await join('a'), await join('b')];
  expect((await call('POST', '/v1/friend-requests', a.token, { code: b.code })).body.status).toBe('pending');
  expect((await call('POST', `/v1/friend-requests/${a.uid}/accept`, b.token)).status).toBe(204);
  expect((await call('GET', '/v1/friends', a.token)).body.friends).toEqual([{ uid: b.uid, nickname: 'b' }]);
  expect((await call('DELETE', `/v1/friends/${a.uid}`, b.token)).status).toBe(204);
  expect((await call('DELETE', '/v1/me', a.token)).status).toBe(204);
  expect((await call('GET', '/v1/me', a.token)).status).toBe(401);
  expect((await call('DELETE', '/v1/session', b.token)).status).toBe(204);
  expect((await call('GET', '/v1/me', b.token)).status).toBe(401);
});

it('공유 설정과 일정을 HTTP로 저장하고, 모르는 필드는 거절한다', async () => {
  const [a, b] = [await join('a'), await join('b')];
  await call('POST', '/v1/friend-requests', a.token, { code: b.code });
  await call('POST', `/v1/friend-requests/${a.uid}/accept`, b.token);
  const grant = { base: 0, salt: 'a'.repeat(64), settings: { categories: ['c'.repeat(32)], rule: { level: 'busy', location: true, memo: false, url: false }, included: {}, hidden: [] } };
  const saved = await call('PUT', `/v1/grants/${b.uid}`, a.token, grant);
  expect(saved.status).toBe(200);
  const item = (content: object) => ({ version: saved.body.version, put: [{ id: '1'.repeat(32), time: 1, hash: 'f'.repeat(32), content }], remove: [] });
  const busy = { startAt: '2026-12-28T00:00:00.000Z', endAt: '2026-12-28T01:00:00.000Z' };
  expect((await call('POST', `/v1/grants/${b.uid}/items`, a.token, item({ ...busy, eventId: 'x' }))).status).toBe(400);
  expect((await call('POST', `/v1/grants/${b.uid}/items`, a.token, item({ ...busy, title: 'x' }))).body).toEqual({ error: 'not_shared' });
  expect((await call('POST', `/v1/grants/${b.uid}/items`, a.token, item(busy))).status).toBe(200);
  expect((await call('GET', `/v1/grants/${b.uid}/items`, a.token)).body.items).toHaveLength(1);
  expect((await call('GET', '/v1/grants', a.token)).body.grants).toHaveLength(1);
  expect((await call('GET', '/v1/grants', b.token)).body.grants).toEqual([]);
  expect((await call('GET', '/v1/shared', b.token)).body.shares).toMatchObject([{ uid: a.uid }]);
  expect((await call('GET', `/v1/shared/${a.uid}`, b.token)).body.items).toHaveLength(1);
  // 로그인하지 않은 쪽의 큰 본문은 읽기 전에 거절한다.
  expect((await call('POST', `/v1/grants/${b.uid}/items`, undefined, 'x'.repeat(600_000))).status).toBe(401);
  expect((await call('POST', `/v1/grants/${b.uid}/items`, a.token, JSON.stringify('x'.repeat(600_000)))).status).toBe(413);
});

it('초대를 HTTP로 만들고 쓰며, 초대 화면은 로그인 없이 열린다', async () => {
  const [a, b] = [await join('a'), await join('b')];
  const made = await call('POST', '/v1/invites', a.token);
  expect(made.status).toBe(201);
  expect(made.body.token).toMatch(/^[\w-]{22}$/);
  expect((await call('POST', '/v1/invites/accept', b.token, { token: 3 })).status).toBe(400);
  expect((await call('POST', '/v1/invites/accept', b.token, { token: made.body.token })).body).toEqual({
    person: { uid: a.uid, nickname: 'a' },
  });
  const page = await fetch(`http://127.0.0.1:${(server.address() as AddressInfo).port}/invite`);
  expect(page.headers.get('content-type')).toContain('text/html');
  const html = await page.text();
  // 허용한 해시와 실제 스크립트가 다르면 브라우저가 실행하지 않는다.
  const script = /<script>([\s\S]*)<\/script>/.exec(html)![1]!;
  expect(page.headers.get('content-security-policy')).toContain(createHash('sha256').update(script).digest('base64'));
  const opened = { hash: `#${made.body.token}`, href: '', reload: vi.fn() };
  const element = { remove() {} };
  new Function('document', 'navigator', 'location', script)(
    { getElementById: () => element, documentElement: {} },
    { language: 'ko-KR' },
    opened,
  );
  expect(opened.href).toBe(`dailycalendar://invite/${made.body.token}`);
  (globalThis as unknown as { onhashchange(): void }).onhashchange();
  expect(opened.reload).toHaveBeenCalled();
});

it('초대 링크를 열 앱을 휴대폰에 JSON으로 알려 준다', async () => {
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}/.well-known`;
  const [apple, android] = await Promise.all(['apple-app-site-association', 'assetlinks.json'].map((name) => fetch(`${base}/${name}`)));
  expect(apple!.headers.get('content-type')).toContain('application/json');
  expect(await apple!.json()).toMatchObject({ applinks: { details: [{ components: [{ '/': '/invite' }] }] } });
  expect(android!.headers.get('content-type')).toContain('application/json');
  const [app] = (await android!.json()) as [{ target: { package_name: string; sha256_cert_fingerprints: string[] } }];
  expect(app.target.package_name).toBe('com.littlebit0.dailycalendar');
  for (const print of app.target.sha256_cert_fingerprints) expect(print).toMatch(/^([0-9A-F]{2}:){31}[0-9A-F]{2}$/);
});

it('existingOnly를 서비스까지 넘긴다', async () => {
  const body = { provider: 'google', accessToken: 'new', existingOnly: true };
  expect(await call('POST', '/v1/session', undefined, body)).toEqual({ status: 404, body: { error: 'account_not_found' } });
});

it('로그인하지 않으면 상태 확인 말고는 모두 401이다', async () => {
  const uid = '0'.repeat(32);
  const routes = [
    'GET /v1/me', 'PUT /v1/me', 'DELETE /v1/me', 'POST /v1/me/code', 'POST /v1/me/identities', 'DELETE /v1/session',
    'GET /v1/friends', `DELETE /v1/friends/${uid}`, 'POST /v1/friend-requests', `POST /v1/friend-requests/${uid}/accept`,
    'GET /v1/grants', `PUT /v1/grants/${uid}`, `GET /v1/grants/${uid}/items`, `POST /v1/grants/${uid}/items`,
    'POST /v1/invites', 'POST /v1/invites/accept',
    'GET /v1/shared', `GET /v1/shared/${uid}`,
    `DELETE /v1/friend-requests/${uid}`,
  ];
  for (const route of routes) {
    const [method, path] = route.split(' ') as [string, string];
    expect((await call(method, path)).status, route).toBe(401);
  }
  expect((await call('GET', '/v1/health')).status).toBe(200);
  expect((await call('GET', '/v1/me', 'x'.repeat(43))).status).toBe(401);
});

it('잘못된 요청은 400대이고, 내부 오류의 원문은 응답과 로그에 나오지 않는다', async () => {
  const a = await join('a');
  expect((await call('PUT', '/v1/me', a.token, '{')).status).toBe(400);
  expect((await call('PUT', '/v1/me', a.token, { nickname: 3 })).status).toBe(400);
  expect((await call('PUT', '/v1/me', a.token, { nickname: 'x'.repeat(20_000) })).status).toBe(413);
  expect((await call('DELETE', '/v1/friends/not-an-id', a.token)).status).toBe(400);
  expect((await call('GET', '/v1/none', a.token)).status).toBe(404);
  const log = vi.spyOn(console, 'error').mockImplementation(() => {});
  vi.spyOn(service, 'friends').mockRejectedValue(new Error('secret'));
  expect(await call('GET', '/v1/friends', a.token)).toEqual({ status: 500, body: { error: 'internal' } });
  expect(JSON.stringify(log.mock.calls)).not.toContain('secret');
  vi.spyOn(service, 'friends').mockRejectedValue(Object.assign(new Error('busy'), { code: 10 }));
  expect((await call('GET', '/v1/friends', a.token)).status).toBe(503);
});

it('로그인 시도를 주소마다 제한하고, 보낸 쪽이 꾸민 주소는 믿지 않는다', async () => {
  const attempt = (forwarded: string) =>
    call('POST', '/v1/session', undefined, { provider: 'google', accessToken: 'bad' }, { 'x-forwarded-for': forwarded });
  for (let i = 0; i < 30; i++) expect((await attempt(`fake${i}, 203.0.113.1`)).status).toBe(401);
  expect((await attempt('fake, 203.0.113.1')).status).toBe(429);
  expect((await attempt('203.0.113.2')).status).toBe(401);
});
