import express, { type ErrorRequestHandler, type Express, type Request, type RequestHandler } from 'express';
import { z } from 'zod';
import { credentialSchema, type Verify } from './credentials.js';
import { ApiError } from './errors.js';
import { invitePage, invitePageCsp } from './invite-page.js';
import type { SocialService } from './service.js';
import { grantSchema, uploadSchema, type SharingService } from './sharing.js';

const SIGN_INS_PER_MINUTE = 30;
const uidSchema = z.string().regex(/^[0-9a-f]{32}$/);

function parse<T>(schema: z.ZodType<T>, value: unknown): T {
  const result = schema.safeParse(value);
  if (!result.success) throw new ApiError(400, 'invalid_request');
  return result.data;
}

/** 같은 주소의 로그인 시도를 1분에 30번으로 막는다. 주소는 저장하지 않고 메모리에만 1분 둔다. */
// shortcut: 인스턴스마다 따로 센다, 인스턴스가 여럿으로 늘면 앞단(Cloud Armor)의 제한으로 옮긴다
function signInLimiter(now: () => number): (address: string) => void {
  let counts = new Map<string, number>();
  let resetAtMs = 0;
  return (address) => {
    if (now() >= resetAtMs) {
      counts = new Map();
      resetAtMs = now() + 60_000;
    }
    const count = (counts.get(address) ?? 0) + 1;
    counts.set(address, count);
    if (count > SIGN_INS_PER_MINUTE) throw new ApiError(429, 'too_many_requests');
  };
}

export function createApp(service: SocialService, sharing: SharingService, verify: Verify, now: () => number = Date.now): Express {
  const app = express();
  app.disable('x-powered-by');
  // Cloud Run 앞단이 붙인 마지막 주소만 믿는다.
  app.set('trust proxy', 1);
  app.use((_req, res, next) => {
    res.set('Cache-Control', 'no-store');
    next();
  });
  // 공유 요청의 큰 본문은 로그인을 확인한 뒤에 읽는다.
  const small = express.json({ limit: '16kb' });
  app.use((req, res, next) => (req.path.startsWith('/v1/grants') ? next() : small(req, res, next)));
  const limitSignIn = signInLimiter(now);

  const token = (req: Request): string => {
    const found = /^Bearer ([\w-]{20,128})$/.exec(req.get('authorization') ?? '')?.[1];
    if (!found) throw new ApiError(401, 'unauthorized');
    return found;
  };
  const user = (req: Request) => service.authenticate(token(req));
  const target = (req: Request) => parse(uidSchema, req.params.uid);

  app.get('/v1/health', (_req, res) => void res.json({ ok: true }));

  app.get('/invite', (_req, res) => void res.set('Content-Security-Policy', invitePageCsp).type('html').send(invitePage));

  app.post('/v1/session', async (req, res) => {
    limitSignIn(req.ip ?? '');
    const { existingOnly } = parse(z.object({ existingOnly: z.boolean().optional() }), req.body);
    res.status(201).json(await service.signIn(await verify(parse(credentialSchema, req.body)), existingOnly));
  });
  app.delete('/v1/session', async (req, res) => {
    await service.signOut(token(req));
    res.status(204).end();
  });

  app.get('/v1/me', async (req, res) => void res.json(await service.me(await user(req))));
  app.put('/v1/me', async (req, res) => {
    const uid = await user(req);
    const { nickname } = parse(z.object({ nickname: z.string().max(200) }), req.body);
    res.json(await service.setNickname(uid, nickname));
  });
  app.delete('/v1/me', async (req, res) => {
    await service.deleteAccount(await user(req));
    res.status(204).end();
  });
  app.post('/v1/me/code', async (req, res) => void res.json(await service.renewCode(await user(req))));
  app.post('/v1/me/identities', async (req, res) => {
    const uid = await user(req);
    limitSignIn(req.ip ?? '');
    res.json(await service.linkIdentity(uid, await verify(parse(credentialSchema, req.body))));
  });

  app.get('/v1/friends', async (req, res) => void res.json(await service.friends(await user(req))));
  app.delete('/v1/friends/:uid', async (req, res) => {
    await service.removeFriend(await user(req), target(req));
    res.status(204).end();
  });
  app.post('/v1/friend-requests', async (req, res) => {
    const uid = await user(req);
    const { code } = parse(z.object({ code: z.string().max(40) }), req.body);
    res.json(await service.requestFriend(uid, code));
  });
  app.post('/v1/invites', async (req, res) => void res.status(201).json(await service.createInvite(await user(req))));
  app.post('/v1/invites/accept', async (req, res) => {
    const uid = await user(req);
    const { token: invite } = parse(z.object({ token: z.string().max(64) }), req.body);
    res.json({ person: await service.acceptInvite(uid, invite) });
  });
  app.post('/v1/friend-requests/:uid/accept', async (req, res) => {
    await service.acceptRequest(await user(req), target(req));
    res.status(204).end();
  });
  app.delete('/v1/friend-requests/:uid', async (req, res) => {
    await service.removeRequest(await user(req), target(req));
    res.status(204).end();
  });

  app.get('/v1/blocks', async (req, res) => void res.json({ blocked: await service.blocked(await user(req)) }));
  app.put('/v1/blocks/:uid', async (req, res) => {
    await service.block(await user(req), target(req));
    res.status(204).end();
  });
  app.delete('/v1/blocks/:uid', async (req, res) => {
    await service.unblock(await user(req), target(req));
    res.status(204).end();
  });

  const signedIn: RequestHandler = async (req, res, next) => {
    res.locals.uid = await user(req);
    next();
  };
  app.use('/v1/grants', signedIn, express.json({ limit: '512kb' }));
  app.get('/v1/grants', async (_req, res) => void res.json({ grants: await sharing.grants(res.locals.uid) }));
  app.put('/v1/grants/:uid', async (req, res) => {
    res.json(await sharing.saveGrant(res.locals.uid, target(req), parse(grantSchema, req.body)));
  });
  app.get('/v1/grants/:uid/items', async (req, res) => {
    res.json(await sharing.items(res.locals.uid, target(req)));
  });
  app.post('/v1/grants/:uid/items', async (req, res) => {
    res.json(await sharing.upload(res.locals.uid, target(req), parse(uploadSchema, req.body)));
  });
  app.get('/v1/shared', signedIn, async (_req, res) => void res.json({ shares: await sharing.received(res.locals.uid) }));
  app.get('/v1/shared/:uid', signedIn, async (req, res) => {
    res.json(await sharing.receivedItems(res.locals.uid, target(req)));
  });

  app.use(() => {
    throw new ApiError(404, 'not_found');
  });
  const onError: ErrorRequestHandler = (error, _req, res, _next) => {
    const known = toApiError(error);
    // 원문에는 토큰이나 문서 내용이 섞일 수 있어 종류만 남긴다.
    if (known.status === 500) console.error(`request failed kind=${error instanceof Error ? error.name : typeof error}`);
    res.status(known.status).json({ error: known.code });
  };
  app.use(onError);
  return app;
}

function toApiError(error: unknown): ApiError {
  if (error instanceof ApiError) return error;
  const { status, code } = (error ?? {}) as { status?: unknown; code?: unknown };
  // express가 만든 오류: 깨진 JSON, 너무 큰 본문, 잘못된 주소.
  if (typeof status === 'number' && status >= 400 && status < 500) return new ApiError(status, 'invalid_request');
  // gRPC의 DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED, ABORTED, UNAVAILABLE은 다시 시도하면 된다.
  if (typeof code === 'number' && [4, 8, 10, 14].includes(code)) return new ApiError(503, 'try_again');
  return new ApiError(500, 'internal');
}
