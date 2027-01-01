import type { AddressInfo } from 'node:net';
import type { Server } from 'node:http';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import { MemoryDb } from '../src/db.js';
import { ApiError } from '../src/errors.js';
import { SocialService } from '../src/service.js';

let server: Server;
let service: SocialService;

beforeEach(async () => {
  service = new SocialService(new MemoryDb());
  const app = createApp(service, async (c) => {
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

it('로그인부터 친구, 차단, 탈퇴까지 HTTP로 이어진다', async () => {
  const [a, b] = [await join('a'), await join('b')];
  expect((await call('POST', '/v1/friend-requests', a.token, { code: b.code })).body.status).toBe('pending');
  expect((await call('POST', `/v1/friend-requests/${a.uid}/accept`, b.token)).status).toBe(204);
  expect((await call('GET', '/v1/friends', a.token)).body.friends).toEqual([{ uid: b.uid, nickname: 'b' }]);
  expect((await call('PUT', `/v1/blocks/${a.uid}`, b.token)).status).toBe(204);
  expect((await call('GET', '/v1/blocks', b.token)).body.blocked).toHaveLength(1);
  expect((await call('DELETE', `/v1/blocks/${a.uid}`, b.token)).status).toBe(204);
  expect((await call('DELETE', '/v1/me', a.token)).status).toBe(204);
  expect((await call('GET', '/v1/me', a.token)).status).toBe(401);
  expect((await call('DELETE', '/v1/session', b.token)).status).toBe(204);
  expect((await call('GET', '/v1/me', b.token)).status).toBe(401);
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
    `DELETE /v1/friend-requests/${uid}`, 'GET /v1/blocks', `PUT /v1/blocks/${uid}`, `DELETE /v1/blocks/${uid}`,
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
  expect((await call('PUT', '/v1/blocks/not-an-id', a.token)).status).toBe(400);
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
