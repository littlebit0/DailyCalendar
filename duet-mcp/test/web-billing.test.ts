import { createHash } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import type { Server } from 'node:http';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { AppleStore } from '../src/apple.js';
import { billingApp } from '../src/billing.js';
import type { GooglePlayStore } from '../src/google-play.js';
import { hasPaidPlan, linkPurchase } from '../src/entitlement.js';
import { MemoryStore } from '../src/store.js';
import { parsePrices, WebBilling } from '../src/web-billing.js';

const kst = (s: string) => Date.parse(`${s}+09:00`);
const hex = (s: string) => createHash('sha256').update(s).digest('hex');
const PHONE = '01000000000';
const PRICES = { daily_premium_monthly: 1100, daily_premium_yearly: 1200, daily_semester_4: 1400, daily_semester_3: 1300 };

let server: Server | undefined;
beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'], now: kst('2027-03-10T12:00:00') });
  vi.spyOn(console, 'error').mockImplementation(() => {});
});
afterEach(() => {
  server?.close();
  server = undefined;
  vi.useRealTimers();
  vi.restoreAllMocks();
});

/** 가짜 페이앱에 붙인 실제 HTTP 서버. */
async function start({ web = true } = {}) {
  const calls: Record<string, string>[] = [];
  const payapp = { fail: undefined as string | undefined, delayMs: 0 };
  const store = new MemoryStore();
  const fetchImpl = (async (url: string, init: { body: URLSearchParams }) => {
    if (url.startsWith('https://oauth2.googleapis.com/')) return Response.json({ aud: '234127810480-abc.apps.googleusercontent.com', sub: init.body.get('access_token') });
    const sent = Object.fromEntries(init.body);
    calls.push(sent);
    if (payapp.delayMs) await new Promise((done) => setTimeout(done, payapp.delayMs));
    if (payapp.fail) return new Response(`state=0&errorMessage=x&errno=${payapp.fail}`);
    return new Response(`state=1&errorMessage=&payurl=${encodeURIComponent('http://www.payapp.kr/pay')}${sent.cmd === 'rebillRegist' ? '&rebill_no=77' : '&mul_no=1'}`);
  }) as unknown as typeof fetch;
  const app = billingApp({
    store, fetchImpl, apple: {} as AppleStore, google: {} as GooglePlayStore,
    ...(web && {
      web: new WebBilling(store, {
        userId: 'seller', linkKey: 'key', linkVal: 'val', requestKey: 'secret', baseUrl: 'https://pay.example', googleClientId: 'cid',
        supportEmail: 'help@example.com', prices: PRICES, fetchImpl,
      }),
    }),
  });
  server = await new Promise<Server>((done) => {
    const s = app.listen(0, '127.0.0.1', () => done(s));
  });
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const call = async (method: string, path: string, body?: unknown, who: string | undefined = 'me'): Promise<[number, any]> => {
    const res = await fetch(base + path, {
      method, headers: { authorization: `Bearer ${who}`, ...(body !== undefined && { 'content-type': 'application/json' }) },
      ...(body !== undefined && { body: JSON.stringify(body) }),
    });
    return [res.status, await res.json()];
  };
  const notify = async (over: Record<string, string> = {}): Promise<[number, string]> => {
    const responsedate = new Date(Date.now() + 9 * 3_600_000).toISOString().replace(/\D/g, '').slice(0, 14);
    const body = {
      userid: 'seller', linkkey: 'key', linkval: 'val', responsedate, hash: hex(`seller${responsedate}secret`), pay_state: '4',
      price: String(calls.at(-1)?.goodprice ?? calls.at(-1)?.price), mul_no: '1', var1: calls.at(-1)?.var1 ?? '', ...over,
    };
    const res = await fetch(`${base}/v1/webhooks/payapp`, { method: 'POST', body: new URLSearchParams(body) });
    return [res.status, await res.text()];
  };
  return {
    base, store, calls, payapp, call, notify,
    buy: (productId: string) => call('POST', '/v1/web/checkout', { productId, phone: PHONE }),
    plan: async () => (await call('GET', '/v1/web/plan'))[1],
  };
}
const MONTHLY = 'daily_premium_monthly';

describe('웹 결제', () => {
  it('설정이 없으면 웹 경로가 없다', async () => {
    const t = await start({ web: false });
    for (const path of ['/subscribe', '/v1/web/products']) expect((await fetch(t.base + path)).status).toBe(404);
  });

  it('학기권은 남은 개월 것만 판다', async () => {
    const t = await start();
    const ids = async () => (await t.call('GET', '/v1/web/products'))[1].products.map((p: { productId: string }) => p.productId);
    expect(await ids()).toEqual([MONTHLY, 'daily_premium_yearly', 'daily_semester_4']);
    expect(await t.buy('daily_semester_3')).toEqual([400, { error: 'not_for_sale' }]);
    vi.setSystemTime(kst('2027-07-15T12:00:00'));
    expect(await ids()).toEqual([MONTHLY, 'daily_premium_yearly']);
  });

  it('통보를 받아야 이용권이 열리고, 같은 통보는 한 번만 센다', async () => {
    const t = await start();
    expect(await t.buy('daily_premium_yearly')).toEqual([200, { payUrl: 'https://www.payapp.kr/pay' }]);
    expect(t.calls[0]).toMatchObject({ cmd: 'payrequest', price: '1200', recvphone: PHONE, smsuse: 'n', openpaytype: 'card' });
    expect((await t.plan()).plan).toBeNull();
    expect(await t.notify()).toEqual([200, 'SUCCESS']);
    expect(await t.notify()).toEqual([200, 'SUCCESS']);
    expect(await t.plan()).toEqual({ plan: 'yearly', platform: 'web', expiresAt: '2028-03-10T03:00:00.000Z', nextPaymentAt: null, cancelable: false });
    expect(await hasPaidPlan(t.store, 'me')).toBe(true);
    expect(await hasPaidPlan(t.store, 'other')).toBe(false);
    expect(await t.store.list('charges')).toHaveLength(1);
    expect(await t.buy(MONTHLY)).toEqual([409, { error: 'already_active' }]);
    // 전화번호와 계정 번호는 저장하지 않는다.
    const saved = JSON.stringify([await t.store.list('orders'), await t.store.list('purchases'), await t.store.list('accounts')]);
    expect(saved).not.toContain(PHONE);
    expect(saved).not.toContain('"me"');
  });

  it.each([
    ['다른 판매자', { userid: 'x' }, 401], ['다른 연동 KEY', { linkkey: 'x' }, 401], ['다른 연동 VALUE', { linkval: 'x' }, 401],
    ['틀린 해시', { hash: hex('x') }, 401], ['다른 금액', { price: '1' }, 400], ['없는 주문', { var1: 'x' }, 400],
  ])('위조 통보는 거절한다: %s', async (_name, over, status) => {
    const t = await start();
    await t.buy(MONTHLY);
    expect((await t.notify(over as Record<string, string>))[0]).toBe(status);
    expect((await t.plan()).plan).toBeNull();
  });

  it('결제 전 상태와 부분취소는 이용권을 바꾸지 않는다', async () => {
    const t = await start();
    await t.buy(MONTHLY);
    for (const pay_state of ['1', '10', '8', '70', '99']) expect(await t.notify({ pay_state, hash: '' })).toEqual([200, 'SUCCESS']);
    expect((await t.plan()).plan).toBeNull();
  });

  it('월간은 매달 이어지고, 해지하면 낸 기간까지만 쓴다', async () => {
    const t = await start();
    await t.buy(MONTHLY);
    expect(t.calls[0]).toMatchObject({ cmd: 'rebillRegist', goodprice: '1100', rebillCycleType: 'Month', rebillCycleMonth: '10' });
    await t.notify();
    expect(await t.plan()).toMatchObject({ plan: 'monthly', expiresAt: '2027-04-11T14:59:59.000Z', nextPaymentAt: '2027-04-10T14:59:59.000Z', cancelable: true });
    // 첫 결제 뒤 30일이 지나도 주문이 남아 있어야 다음 결제를 받는다.
    vi.setSystemTime(kst('2027-04-10T09:00:00'));
    await t.notify({ mul_no: '2' });
    expect((await t.plan()).expiresAt).toBe('2027-05-11T14:59:59.000Z');
    expect(await t.call('POST', '/v1/web/cancel')).toMatchObject([200, { plan: 'monthly', nextPaymentAt: null, cancelable: false }]);
    expect(t.calls.at(-1)).toMatchObject({ cmd: 'rebillCancel', rebill_no: '77', linkkey: 'key', requestdate: '20270410090000', hash: hex('seller20270410090000secret') });
    vi.setSystemTime(kst('2027-05-12T00:00:00'));
    expect((await t.plan()).plan).toBeNull();
  });

  it.each([
    ['2027-01-31T12:00:00', '90', '2027-03-01T14:59:59.000Z'],
    ['2027-01-29T12:00:00', '90', '2027-03-01T14:59:59.000Z'],
    ['2027-12-15T12:00:00', '15', '2028-01-16T14:59:59.000Z'],
  ])('%s에 산 월간의 결제일과 끝', async (at, cycle, end) => {
    vi.setSystemTime(kst(at));
    const t = await start();
    await t.buy(MONTHLY);
    await t.notify();
    expect(t.calls[0]!.rebillCycleMonth).toBe(cycle);
    expect((await t.plan()).expiresAt).toBe(end);
  });

  it('해지에 실패하면 해지했다고 하지 않고, 계정 연결도 지우지 않는다', async () => {
    const t = await start();
    await t.buy(MONTHLY);
    await t.notify();
    t.payapp.fail = '30053';
    expect(await t.call('POST', '/v1/web/cancel')).toEqual([502, { error: 'payment_unavailable' }]);
    expect(await t.call('DELETE', '/v1/entitlement')).toEqual([502, { error: 'payment_unavailable' }]);
    expect(await t.plan()).toMatchObject({ plan: 'monthly', cancelable: true });
    t.payapp.fail = undefined;
    expect(await t.call('DELETE', '/v1/entitlement')).toEqual([200, { deleted: true, storeCancellationRequired: false }]);
    expect(t.calls.at(-1)!.cmd).toBe('rebillCancel');
    expect([await t.store.list('orders'), await t.store.list('purchases')]).toEqual([[], []]);
  });

  it('환불하면 이용권이 끝나고 다음 결제도 해지한다. 늦게 온 결제 통보로 되살아나지 않는다', async () => {
    const t = await start();
    await t.buy(MONTHLY);
    const order = t.calls[0]!.var1!;
    const paid = { var1: order, price: '1100', pay_date: '2027-03-10 12:00:00' };
    await t.notify(paid);
    vi.setSystemTime(kst('2027-03-11T12:00:00'));
    expect(await t.notify({ ...paid, pay_state: '9' })).toEqual([200, 'SUCCESS']);
    expect(t.calls.at(-1)!.cmd).toBe('rebillCancel');
    await t.notify(paid);
    expect(await t.plan()).toMatchObject({ plan: null, cancelable: false });
    // 다시 살 수 있다.
    expect((await t.buy(MONTHLY))[0]).toBe(200);
  });

  it('다시 결제를 시작하면 앞선 결제창을 막고, 막지 못하면 새로 만들지 않는다', async () => {
    const t = await start();
    await t.buy(MONTHLY);
    await t.buy('daily_premium_yearly');
    expect(t.calls.map((c) => c.cmd)).toEqual(['rebillRegist', 'rebillCancel', 'payrequest']);
    const yearly = t.calls.at(-1)!.var1!;
    // 앞 주문이 막 결제돼 취소할 수 없다.
    t.payapp.fail = '30000';
    expect(await t.buy(MONTHLY)).toEqual([409, { error: 'payment_in_progress' }]);
    expect(t.calls.at(-1)).toMatchObject({ cmd: 'paycancel', mul_no: '1', cancelmode: 'ready' });
    t.payapp.fail = undefined;
    // 페이앱에서 이미 취소된 요청이면 다시 취소하지 않는다.
    expect(await t.notify({ var1: yearly, pay_state: '8', hash: '' })).toEqual([200, 'SUCCESS']);
    expect((await t.buy(MONTHLY))[0]).toBe(200);
    expect(t.calls.at(-1)!.cmd).toBe('rebillRegist');
    expect(t.calls.filter((c) => c.cmd === 'paycancel')).toHaveLength(1);
  });

  it('두 탭에서 동시에 시작해도 결제창은 하나만 생긴다', async () => {
    const t = await start();
    t.payapp.delayMs = 100;
    const statuses = (await Promise.all([t.buy(MONTHLY), t.buy(MONTHLY)])).map(([status]) => status);
    expect(statuses.sort()).toEqual([200, 409]);
    expect(t.calls.filter((c) => c.cmd === 'rebillRegist')).toHaveLength(1);
  });

  it('갱신 결제의 환불이 결제 통보보다 먼저 와도 이용권이 열리지 않는다', async () => {
    const t = await start();
    await t.buy(MONTHLY);
    const order = { var1: t.calls[0]!.var1!, price: '1100' };
    await t.notify(order);
    const { expiresAt } = await t.plan();
    vi.setSystemTime(kst('2027-04-10T09:00:00'));
    await t.notify({ ...order, mul_no: '2', pay_state: '9' });
    expect(await t.notify({ ...order, mul_no: '2' })).toEqual([200, 'SUCCESS']);
    expect(await t.plan()).toMatchObject({ plan: 'monthly', expiresAt, cancelable: false });
    vi.setSystemTime(kst('2027-04-12T00:00:00'));
    expect((await t.plan()).plan).toBeNull();
  });

  it('지난달 결제의 환불 통보가 갱신 결제 통보보다 먼저 와도 갱신한 이용권이 열린다', async () => {
    const t = await start();
    await t.buy(MONTHLY);
    const order = { var1: t.calls[0]!.var1!, price: '1100' };
    await t.notify(order);
    vi.setSystemTime(kst('2027-04-10T10:00:00'));
    await t.notify({ ...order, pay_state: '9' });
    expect((await t.plan()).plan).toBeNull();
    await t.notify({ ...order, mul_no: '2', pay_date: '2027-04-10 09:00:00' });
    expect(await t.plan()).toMatchObject({ plan: 'monthly', expiresAt: '2027-05-11T14:59:59.000Z', cancelable: false });
  });

  it('지난달 결제를 환불해도 이번 달 이용권은 남는다', async () => {
    const t = await start();
    await t.buy(MONTHLY);
    const order = { var1: t.calls[0]!.var1!, price: '1100' };
    await t.notify(order);
    vi.setSystemTime(kst('2027-04-10T09:00:00'));
    await t.notify({ ...order, mul_no: '2' });
    await t.notify({ ...order, mul_no: '1', pay_state: '9' });
    expect((await t.plan()).plan).toBe('monthly');
  });

  it('스토어에서 이용 중이면 팔지 않는다', async () => {
    const t = await start();
    await linkPurchase(t.store, 'me', {
      platform: 'apple', id: 'o1', productId: MONTHLY, transactionId: 't1', expiresAt: Date.now() + 1000, renews: true, trial: false, sandbox: false, refunded: false, boughtByUser: true,
    }, Date.now());
    expect(await t.buy(MONTHLY)).toEqual([409, { error: 'already_active' }]);
    expect(await t.plan()).toMatchObject({ platform: 'apple', cancelable: false });
  });

  it('잘못된 요청과 페이앱 오류를 구분한다', async () => {
    const t = await start();
    expect(await t.call('POST', '/v1/web/checkout', { productId: MONTHLY, phone: '02-123' })).toEqual([400, { error: 'invalid_phone' }]);
    t.payapp.fail = '40018';
    expect(await t.buy(MONTHLY)).toEqual([400, { error: 'invalid_phone' }]);
    t.payapp.fail = '70010';
    expect(await t.buy(MONTHLY)).toEqual([502, { error: 'payment_unavailable' }]);
  });

  it('페이지를 열고, 결제창에서 돌아온 POST도 페이지로 보낸다', async () => {
    const t = await start();
    const res = await fetch(`${t.base}/subscribe`, { method: 'POST', body: new URLSearchParams({ pay_state: '4' }) });
    expect([res.status, new URL(res.url).pathname]).toEqual([200, '/subscribe']);
    expect(res.headers.get('content-security-policy')).toContain("default-src 'none'");
    expect(await res.text()).toContain('Daily 프리미엄');
    expect((await fetch(`${t.base}/subscribe.js`)).status).toBe(200);
  });

  it('금액 설정을 검사한다', () => {
    expect(parsePrices(JSON.stringify(PRICES))).toEqual(PRICES);
    for (const bad of ['{"x":2000}', '{"daily_premium_monthly":999}', '{"daily_premium_monthly":"2000"}']) expect(() => parsePrices(bad)).toThrow();
  });
});
