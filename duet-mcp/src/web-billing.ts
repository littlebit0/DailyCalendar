import { createHash, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import express from 'express';
import { z } from 'zod';
import { randomToken, sha256 } from './crypto.js';
import {
  accountKey, KST_MS, linkToAccount, monthsLater, productOf, refundWebPurchase, semesterEnd, semesterMonthsLeft, stopWebRenewal, webPlanOf,
  type PurchaseState,
} from './entitlement.js';
import { HttpError, postRetrying } from './http.js';
import type { Store } from './store.js';

const DAY_MS = 86_400_000;
const PAYAPP_API = 'https://api.payapp.kr/oapi/v2';
const UNPAID_TTL_MS = 30 * DAY_MS;
/** 페이앱이 매달 말일을 가리키는 값. */
const LAST_DAY = 90;
const MONTHLY = 'daily_premium_monthly';

export interface WebBillingConfig {
  userId: string;
  linkKey: string;
  linkVal: string;
  requestKey: string;
  baseUrl: string;
  googleClientId: string;
  supportEmail: string;
  /** 상품 ID별 금액(원). 여기 없는 상품은 팔지 않는다. */
  prices: Record<string, number>;
  fetchImpl?: typeof fetch;
}

interface Order {
  /** 계정의 해시. */
  account: string;
  productId: string;
  price: number;
  /** 정기결제의 페이앱 등록번호와 매달 결제일. */
  rebillNo?: string;
  cycleDay?: number;
  canceled?: boolean;
}

/** 최소 결제 금액은 페이앱 기준 1,000원이다. */
export function parsePrices(text: string): Record<string, number> {
  return z.record(z.string().refine((id) => productOf(id) !== undefined), z.number().int().min(1000)).parse(JSON.parse(text));
}

const same = (a: unknown, b: string): boolean => typeof a === 'string' && timingSafeEqual(Buffer.from(sha256(a)), Buffer.from(sha256(b)));
/** 페이앱의 해시는 16진수다. */
const hex = (value: string): string => createHash('sha256').update(value).digest('hex');
/** 한국 시간 yyyymmddhhiiss. */
const stamp = (at: number): string => new Date(at + KST_MS).toISOString().replace(/\D/g, '').slice(0, 14);

/** 페이앱이 알려 준 한국 시각. 읽을 수 없거나 미래면 지금으로 본다. */
function paidTime(text: string | undefined): number {
  const m = /^(\d{4})\D?(\d\d)\D?(\d\d)\D?(\d\d)\D?(\d\d)\D?(\d\d)$/.exec(text ?? '');
  const at = m ? Date.parse(`${m[1]}-${m[2]}-${m[3]}T${m[4]}:${m[5]}:${m[6]}+09:00`) : NaN;
  return at <= Date.now() ? at : Date.now();
}

/** 다음 달 결제일의 다음 날이 끝나는 시각. 결제가 늦게 처리돼도 하루 동안은 끊기지 않게 한다. */
function monthlyEnd(paidAt: number, cycleDay: number): number {
  const kst = new Date(paidAt + KST_MS);
  const year = kst.getUTCFullYear();
  const month = kst.getUTCMonth() + 1;
  const lastDay = new Date(Date.UTC(year, month + 1, 0)).getUTCDate();
  return Date.UTC(year, month, Math.min(cycleDay, lastDay) + 2) - KST_MS - 1000;
}

export class WebBilling {
  constructor(
    private readonly store: Store,
    readonly cfg: WebBillingConfig,
  ) {}

  /** 지금 살 수 있는 상품. 학기권은 학기 중에 남은 개월 것만 판다. */
  products(): { productId: string; price: number; endsAt: string | null }[] {
    const now = Date.now();
    const left = semesterMonthsLeft(now);
    return Object.entries(this.cfg.prices).flatMap(([productId, price]) => {
      const product = productOf(productId)!;
      if (product.plan === 'semester' && product.months !== left) return [];
      return [{ productId, price, endsAt: product.plan === 'monthly' ? null : new Date(this.end(productId, now)).toISOString() }];
    });
  }

  private end(productId: string, paidAt: number, cycleDay = 1): number {
    const product = productOf(productId)!;
    if (product.plan === 'semester') return semesterEnd(paidAt, product.months);
    return product.plan === 'yearly' ? monthsLater(paidAt, 12) : monthlyEnd(paidAt, cycleDay);
  }

  async status(account: string) {
    const { active, renewingOrders } = await webPlanOf(this.store, account);
    const nextPayment = active?.platform === 'web' && active.renews;
    return {
      plan: active?.plan ?? null,
      platform: active?.platform ?? null,
      expiresAt: active ? new Date(active.expiresAt).toISOString() : null,
      nextPaymentAt: nextPayment ? new Date(active.expiresAt - DAY_MS).toISOString() : null,
      cancelable: renewingOrders.length > 0,
    };
  }

  /** 결제창 주소를 만든다. 돈은 페이앱의 결제 통보를 받은 뒤에만 받은 것으로 본다. */
  async checkout(account: string, productId: string, phone: string): Promise<string> {
    const product = this.products().find((p) => p.productId === productId);
    if (!product) throw new HttpError(400, 'not_for_sale');
    if ((await webPlanOf(this.store, account)).active) throw new HttpError(409, 'already_active');
    // 결제에 실패해 끝난 정기결제가 나중에 다시 결제되지 않게 한다.
    await this.cancel(account);

    const id = randomToken(16);
    const today = new Date(Date.now() + KST_MS);
    const monthly = productId === MONTHLY;
    const cycleDay = today.getUTCDate() > 28 ? LAST_DAY : today.getUTCDate();
    const order: Order = { account, productId, price: product.price, ...(monthly && { cycleDay }) };
    // 통보가 응답보다 먼저 와도 주문을 찾을 수 있게 먼저 저장한다.
    await this.store.set('orders', id, order, Date.now() + UNPAID_TTL_MS);
    const res = await this.call({
      ...(monthly
        ? {
            cmd: 'rebillRegist', goodprice: String(product.price), rebillCycleType: 'Month', rebillCycleMonth: String(cycleDay),
            rebillExpire: `${today.getUTCFullYear() + 10}-12-31`,
          }
        : { cmd: 'payrequest', price: String(product.price), checkretry: 'y' }),
      goodname: 'Daily 프리미엄',
      recvphone: phone,
      smsuse: 'n',
      openpaytype: 'card',
      feedbackurl: `${this.cfg.baseUrl}/v1/webhooks/payapp`,
      returnurl: `${this.cfg.baseUrl}/subscribe`,
      var1: id,
    });
    const payUrl = URL.parse(res.get('payurl') ?? '');
    const rebillNo = res.get('rebill_no');
    if (!payUrl || !/(^|\.)payapp\.kr$/.test(payUrl.hostname) || (monthly && !rebillNo)) throw new HttpError(502, 'payment_unavailable');
    payUrl.protocol = 'https:';
    if (rebillNo) await this.store.update<Order>('orders', id, (cur) => cur && { ...cur, rebillNo }, Date.now() + UNPAID_TTL_MS);
    return payUrl.toString();
  }

  /** 이 계정의 웹 정기결제를 모두 해지한다. */
  async cancel(account: string): Promise<void> {
    for (const id of (await webPlanOf(this.store, account)).renewingOrders) await this.stop(id);
  }

  private async stop(id: string): Promise<void> {
    const order = await this.store.get<Order>('orders', id);
    if (!order?.canceled) {
      // 등록번호를 모르면 해지할 수 없다. 해지된 것처럼 답하지 않는다.
      if (!order?.rebillNo) throw new HttpError(502, 'payment_unavailable');
      await this.call({ cmd: 'rebillCancel', rebill_no: order.rebillNo, ...this.signature() });
      await this.store.update<Order>('orders', id, (cur) => cur && { ...cur, canceled: true });
    }
    await stopWebRenewal(this.store, id);
  }

  /** 계정을 지우기 전에 정기결제를 해지하고 주문을 지운다. */
  async forget(account: string): Promise<void> {
    await this.cancel(account);
    for (const id of (await webPlanOf(this.store, account)).orders) await this.store.delete('orders', id);
  }

  /** 페이앱의 결제·환불 통보. 같은 통보가 여러 번 와도 결과가 같다. */
  async notified(body: Record<string, unknown>): Promise<void> {
    const text = (name: string): string | undefined => (typeof body[name] === 'string' ? body[name] : undefined);
    const { userId, linkKey, linkVal, requestKey } = this.cfg;
    if (!same(body.userid, userId) || !same(body.linkkey, linkKey) || !same(body.linkval, linkVal)) throw new HttpError(401, 'invalid_signature');
    const state = text('pay_state');
    const paid = state === '4';
    // 4 결제완료, 9·64 승인취소. 요청·대기·부분취소는 이용권을 바꾸지 않는다.
    if (!paid && state !== '9' && state !== '64') return;
    if (!same(text('hash')?.toLowerCase(), hex(`${userId}${text('responsedate') ?? ''}${requestKey}`))) throw new HttpError(401, 'invalid_signature');

    const id = text('var1');
    const payment = text('mul_no');
    const order = id ? await this.store.get<Order>('orders', id) : undefined;
    if (!id || !payment || !order || Number(text('price')) !== order.price) {
      // 200을 주지 않으면 페이앱이 다시 보낸다. 돈을 받고도 이용권을 주지 못한 것이라 로그에 남긴다.
      console.error(`payapp notification rejected order=${order ? 'found' : 'missing'} state=${state}`);
      throw new HttpError(400, 'invalid_purchase');
    }
    const paidAt = paidTime(text('pay_date') ?? text('responsedate'));
    const purchase: PurchaseState = {
      platform: 'web', id, order: id, productId: order.productId, transactionId: payment,
      expiresAt: this.end(order.productId, paidAt, order.cycleDay),
      renews: order.cycleDay !== undefined && !order.canceled,
      trial: false, sandbox: false, refunded: false, boughtByUser: true,
    };
    if (!paid) {
      await refundWebPurchase(this.store, order.account, purchase);
      // 환불한 사람에게 다음 달에 다시 결제하지 않는다. 해지에 실패하면 페이앱이 통보를 다시 보낸다.
      if (order.rebillNo) await this.stop(id);
      return;
    }
    // 결제한 주문은 만료 없이 남긴다. 다음 달 결제와 환불 통보가 이 주문을 찾는다.
    await this.store.update<Order>('orders', id, (cur) => cur ?? order);
    await linkToAccount(this.store, order.account, purchase, paidAt);
  }

  private signature(): Record<string, string> {
    const requestdate = stamp(Date.now());
    return { linkkey: this.cfg.linkKey, requestdate, hash: hex(`${this.cfg.userId}${requestdate}${this.cfg.requestKey}`) };
  }

  private async call(params: Record<string, string>): Promise<URLSearchParams> {
    const res = await postRetrying(this.cfg.fetchImpl ?? fetch, PAYAPP_API, { body: new URLSearchParams({ userid: this.cfg.userId, ...params }) }, 10_000);
    const body = new URLSearchParams(res?.ok ? await res.text() : '');
    if (body.get('state') === '1') return body;
    const code = body.get('errno') ?? '';
    // 전화번호는 사용자가 고칠 수 있다. 나머지는 원인 문구 없이 코드만 남긴다.
    if (code === '40018') throw new HttpError(400, 'invalid_phone');
    console.error(`payapp ${params.cmd} failed status=${res?.status ?? 0} errno=${/^\d+$/.test(code) ? code : '?'}`);
    throw new HttpError(502, 'payment_unavailable');
  }
}

const checkoutRequest = z.strictObject({ productId: z.string(), phone: z.string().regex(/^01\d{8,9}$/) });
const page = (name: string): string => fileURLToPath(new URL(`../web/${name}`, import.meta.url));

export function webRoutes(web: WebBilling, signIn: express.RequestHandler): express.Router {
  const router = express.Router();
  const account = (res: express.Response): string => accountKey(res.locals.sub as string);

  router.get('/subscribe', (_req, res) => {
    res.set({
      'content-security-policy':
        "default-src 'none'; script-src 'self' https://accounts.google.com/gsi/client; style-src 'self' 'unsafe-inline' https://accounts.google.com/gsi/style; " +
        "connect-src 'self' https://accounts.google.com/gsi/; frame-src https://accounts.google.com/gsi/; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
      'referrer-policy': 'strict-origin-when-cross-origin',
      'x-content-type-options': 'nosniff',
      'cache-control': 'no-cache',
    });
    res.sendFile(page('subscribe.html'));
  });
  // 결제창이 결과를 POST로 넘기며 돌아올 수 있다. 내용은 믿지 않고 페이지만 다시 연다.
  router.post('/subscribe', (_req, res) => res.redirect(303, '/subscribe'));
  router.get('/subscribe.js', (_req, res) => {
    res.set({ 'x-content-type-options': 'nosniff', 'cache-control': 'no-cache' });
    res.sendFile(page('subscribe.js'));
  });

  router.get('/v1/web/products', (_req, res) => {
    res.json({ googleClientId: web.cfg.googleClientId, supportEmail: web.cfg.supportEmail, products: web.products() });
  });
  router.get('/v1/web/plan', signIn, async (_req, res) => {
    res.json(await web.status(account(res)));
  });
  router.post('/v1/web/checkout', signIn, express.json({ limit: '4kb' }), async (req, res) => {
    const body = checkoutRequest.safeParse(req.body);
    if (!body.success) throw new HttpError(400, body.error.issues.some((i) => i.path[0] === 'phone') ? 'invalid_phone' : 'invalid_request');
    res.json({ payUrl: await web.checkout(account(res), body.data.productId, body.data.phone) });
  });
  router.post('/v1/web/cancel', signIn, async (_req, res) => {
    await web.cancel(account(res));
    res.json(await web.status(account(res)));
  });
  router.post('/v1/webhooks/payapp', express.urlencoded({ extended: false, limit: '64kb' }), async (req, res) => {
    await web.notified((req.body ?? {}) as Record<string, unknown>);
    // 페이앱은 본문이 SUCCESS인 200만 성공으로 본다.
    res.type('text/plain').send('SUCCESS');
  });
  return router;
}
