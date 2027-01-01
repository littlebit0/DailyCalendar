import express from 'express';
import { z } from 'zod';
import type { AppleStore } from './apple.js';
import { accountKey, deleteAccount, entitlementOf, isLinked, linkPurchase, productOf, refreshPurchase, refundGooglePurchase } from './entitlement.js';
import type { GooglePlayStore } from './google-play.js';
import { bearerToken, errorHandler, googleSub, HttpError } from './http.js';
import type { Store } from './store.js';
import { webRoutes, type WebBilling } from './web-billing.js';

const productId = z.string().refine((id) => productOf(id) !== undefined);
const purchaseRequest = z.discriminatedUnion('platform', [
  z.strictObject({ platform: z.literal('apple'), productId, signedTransaction: z.string().min(1) }),
  z.strictObject({ platform: z.literal('google'), productId, purchaseToken: z.string().min(1) }),
]);
const appleNotification = z.object({ signedPayload: z.string().min(1) });
const pubsubPush = z.object({ message: z.object({ data: z.string().min(1) }) });

function parse<T>(schema: z.ZodType<T>, body: unknown): T {
  const parsed = schema.safeParse(body);
  if (!parsed.success) throw new HttpError(400, 'invalid_request');
  return parsed.data;
}

export interface BillingOptions {
  store: Store;
  apple: AppleStore;
  google: GooglePlayStore;
  /** 없으면 웹에서 팔지 않는다. */
  web?: WebBilling;
  fetchImpl?: typeof fetch;
}

export function billingApp({ store, apple, google, web, fetchImpl = fetch }: BillingOptions): express.Express {
  const app = express();
  app.disable('x-powered-by');
  const json = express.json({ limit: '256kb' });
  const signIn: express.RequestHandler = async (req, res, next) => {
    res.locals.sub = await googleSub(req.headers.authorization, fetchImpl);
    next();
  };
  const entitlement: express.RequestHandler = async (req, res) => {
    const token = bearerToken(req.headers.authorization);
    res.json(await entitlementOf(store, res.locals.sub as string, async () => token));
  };

  app.get('/v1/entitlement', signIn, entitlement);

  app.delete('/v1/entitlement', signIn, async (_req, res) => {
    // 웹 정기결제는 사용자가 해지할 스토어가 없어 여기서 해지한다. 실패하면 연결을 지우지 않는다.
    await web?.forget(accountKey(res.locals.sub as string));
    res.json({ deleted: true, storeCancellationRequired: await deleteAccount(store, res.locals.sub as string) });
  });

  app.post(
    '/v1/purchases',
    signIn,
    json,
    async (req, res, next) => {
      const body = parse(purchaseRequest, req.body);
      const sub = res.locals.sub as string;
      const checkedAt = Date.now();
      if (body.platform === 'apple') {
        await linkPurchase(store, sub, await apple.purchase(body.signedTransaction, body.productId), checkedAt);
      } else {
        const { state, confirm } = await google.purchase(body.purchaseToken, body.productId);
        await linkPurchase(store, sub, state, checkedAt);
        // 저장한 뒤에 확인한다. 실패하면 502라 앱이 다시 보내고, 그때 다시 확인한다.
        await confirm();
      }
      next();
    },
    entitlement,
  );

  // 알림은 순서가 뒤바뀌어 올 수 있어 내용을 그대로 믿지 않고, 가리키는 구매의 지금 상태를 스토어에서 다시 읽는다.
  // 200이 아니면 스토어가 나중에 다시 보낸다.
  app.post('/v1/webhooks/apple', json, async (req, res) => {
    const { signedPayload } = parse(appleNotification, req.body);
    const checkedAt = Date.now();
    const target = await apple.notification(signedPayload).catch((e: unknown) => {
      throw e instanceof HttpError && e.status === 400 ? new HttpError(401, 'invalid_signature') : e;
    });
    if (target && (await isLinked(store, 'apple', target.id))) await refreshPurchase(store, await target.current(), checkedAt);
    res.json({});
  });

  app.post(
    '/v1/webhooks/google',
    async (req, _res, next) => {
      await google.verifyPush(bearerToken(req.headers.authorization));
      next();
    },
    json,
    async (req, res) => {
      const target = google.target(parse(pubsubPush, req.body).message.data);
      if (target?.refunded) {
        await refundGooglePurchase(store, target.token);
      } else if (target && (!target.semester || (await isLinked(store, 'google', target.token)))) {
        // 구독은 연결되지 않은 토큰도 조회한다. Play 스토어에서 재구독하면 앱을 거치지 않고 새 토큰이 온다.
        const checkedAt = Date.now();
        const found = await google.current(target.token, target.semester).catch((e: unknown) => {
          // Google이 더는 모르는 구매다. 다시 받아도 결과가 같으므로 끝낸다.
          if (e instanceof HttpError && e.status === 400) return undefined;
          throw e;
        });
        if (found && (await refreshPurchase(store, found.state, checkedAt))) await found.confirm();
      }
      res.json({});
    },
  );

  if (web) app.use(webRoutes(web, signIn));
  app.use(errorHandler);
  return app;
}
