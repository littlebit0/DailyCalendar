import type { AddressInfo } from 'node:net';
import type { Server } from 'node:http';
import { APIException, VerificationException, VerificationStatus } from '@apple/app-store-server-library';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { appleEnvironments, AppleStore, type AppleEnvironment } from '../src/apple.js';
import { billingApp } from '../src/billing.js';
import { billingSummary, paidOnly, semesterEnd } from '../src/entitlement.js';
import { GooglePlayStore } from '../src/google-play.js';
import { MemoryStore } from '../src/store.js';
import { digestApp } from '../src/digest.js';

const AUD = '234127810480-abc.apps.googleusercontent.com';
const DAY = 86_400_000;
const NOW = Date.parse('2027-03-10T12:00:00+09:00');
const kst = (s: string) => Date.parse(`${s}+09:00`);
const ALL = ['digest', 'lms', 'duet', 'wallpaper', 'adFree'];

const realFetch = globalThis.fetch;
let server: Server | undefined;
beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'], now: NOW });
});
afterEach(() => {
  server?.close();
  server = undefined;
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

const jws = (payload: object) => `h.${Buffer.from(JSON.stringify(payload)).toString('base64url')}.s`;
const appleTx = (over: object = {}) => ({
  environment: 'Production', bundleId: 'com.littlebit0.daily', productId: 'daily_premium_monthly',
  transactionId: 't1', originalTransactionId: 'o1', purchaseDate: NOW, expiresDate: NOW + 30 * DAY, transactionReason: 'PURCHASE', ...over,
});
const googleSub = (over: object = {}, item: object = {}) => ({
  subscriptionState: 'SUBSCRIPTION_STATE_ACTIVE', acknowledgementState: 'ACKNOWLEDGEMENT_STATE_PENDING',
  lineItems: [{ productId: 'daily_premium_yearly', expiryTime: new Date(NOW + 365 * DAY).toISOString(), latestSuccessfulOrderId: 'GPA.1', autoRenewingPlan: { autoRenewEnabled: true }, ...item }],
  ...over,
});
const googleOnce = (over: object = {}, details: object = {}) => ({
  orderId: 'GPA.9', purchaseCompletionTime: new Date(NOW).toISOString(), purchaseStateContext: { purchaseState: 'PURCHASED' },
  productLineItem: [{ productId: 'daily_semester_4', productOfferDetails: { consumptionState: 'CONSUMPTION_STATE_YET_TO_BE_CONSUMED', ...details } }], ...over,
});

/** 두 스토어의 지금 상태와 Drive 파일을 바꿔 가며 실제 HTTP로 시험한다. */
async function start({ allowSandbox = false } = {}) {
  const world = {
    apple: {} as Record<string, { status?: number; tx: object; renewal?: object }>,
    appleError: undefined as Error | undefined,
    google: {} as Record<string, object | number>,
    drive: [['2027-02-01T00:00:00Z']] as string[][] | number,
    posts: [] as string[],
    postStatus: 200,
  };
  const decode = async (s: string) => {
    const p = JSON.parse(Buffer.from(s.split('.')[1]!, 'base64url').toString());
    if (p.forged) throw new VerificationException(VerificationStatus.VERIFICATION_FAILURE);
    return p;
  };
  const env = {
    verifier: { verifyAndDecodeTransaction: decode, verifyAndDecodeRenewalInfo: decode, verifyAndDecodeNotification: decode },
    api: {
      getAllSubscriptionStatuses: async (id: string) => {
        if (world.appleError) throw world.appleError;
        const s = world.apple[id]!;
        return { data: [{ lastTransactions: [{ originalTransactionId: id, status: s.status ?? 1, signedTransactionInfo: jws(s.tx), signedRenewalInfo: jws(s.renewal ?? { autoRenewStatus: 1 }) }] }] };
      },
      getTransactionInfo: async (id: string) => ({ signedTransactionInfo: jws(world.apple[id]!.tx) }),
    },
  } as unknown as AppleEnvironment;

  const json = (body: unknown, status = 200) => Response.json(body, { status });
  const play = (async (url: string, init: { method: string }) => {
    if (init.method === 'POST') {
      world.posts.push(url.split('/purchases/')[1]!);
      return new Response('', { status: world.postStatus });
    }
    const hit = world.google[decodeURIComponent(url.split('/tokens/')[1]!)] ?? 404;
    return typeof hit === 'number' ? json({}, hit) : json(hit);
  }) as unknown as typeof fetch;
  const driveUrls: URL[] = [];
  vi.stubGlobal('fetch', async (input: string, init?: RequestInit) => {
    const url = new URL(input);
    if (url.hostname !== 'www.googleapis.com') return realFetch(input, init);
    driveUrls.push(url);
    if (typeof world.drive === 'number') return json({}, world.drive);
    const page = Number(url.searchParams.get('pageToken') ?? 0);
    return json({ files: (world.drive[page] ?? []).map((createdTime) => ({ createdTime })), ...(page + 1 < world.drive.length && { nextPageToken: String(page + 1) }) });
  });

  const store = new MemoryStore();
  const app = billingApp({
    store,
    apple: new AppleStore({ production: env, sandbox: env }, allowSandbox),
    google: new GooglePlayStore({
      allowSandbox, pushAudience: 'aud', pushServiceAccount: 'push@x', accessToken: async () => 'sa', fetchImpl: play,
      verifyIdToken: async (t, aud) => (t === 'good' && aud === 'aud' ? { email: 'push@x', email_verified: true } : { email: 'other@x', email_verified: true }),
    }),
    // 토큰을 그대로 계정으로 쓴다.
    fetchImpl: (async (_url: string, init: { body: URLSearchParams }) => json({ aud: AUD, sub: init.body.get('access_token') })) as unknown as typeof fetch,
  });
  server = await new Promise<Server>((done) => {
    const s = app.listen(0, '127.0.0.1', () => done(s));
  });
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const call = async (method: string, path: string, who?: string, body?: unknown): Promise<[number, any]> => {
    const res = await realFetch(base + path, {
      method,
      headers: { ...(who && { authorization: `Bearer ${who}` }), ...(body !== undefined && { 'content-type': 'application/json' }) },
      ...(body !== undefined && { body: JSON.stringify(body) }),
    });
    return [res.status, await res.json()];
  };
  return {
    world, store, driveUrls, call,
    get: (who = 'me') => call('GET', '/v1/entitlement', who),
    buyApple: (tx: { productId?: string }, who = 'me') => call('POST', '/v1/purchases', who, { platform: 'apple', productId: tx.productId, signedTransaction: jws(tx) }),
    buyGoogle: (productId: string, purchaseToken: string, who = 'me') => call('POST', '/v1/purchases', who, { platform: 'google', productId, purchaseToken }),
    appleHook: (tx: object) => call('POST', '/v1/webhooks/apple', undefined, { signedPayload: jws({ data: { environment: 'Production', signedTransactionInfo: jws(tx) } }) }),
    googleHook: (n: object, token = 'good') =>
      call('POST', '/v1/webhooks/google', token, { message: { data: Buffer.from(JSON.stringify({ packageName: 'com.littlebit0.dailycalendar', ...n })).toString('base64') } }),
  };
}

describe('학기권 끝나는 날', () => {
  const spring = kst('2027-06-30T23:59:59');
  const autumn = kst('2027-12-31T23:59:59');
  it.each([
    ['2027-03-02T00:00:00', 4, spring], ['2027-04-01T23:59:59', 4, spring],
    ['2027-04-02T00:00:00', 3, spring], ['2027-05-01T23:59:59', 3, spring],
    ['2027-05-02T00:00:00', 2, spring], ['2027-06-01T23:59:59', 2, spring],
    ['2027-06-02T00:00:00', 1, spring], ['2027-06-30T23:59:59', 1, spring],
    ['2027-09-01T00:00:00', 4, autumn], ['2027-10-01T00:00:00', 3, autumn],
    ['2027-11-30T23:59:59', 2, autumn], ['2027-12-31T23:59:59', 1, autumn],
    // 남은 개월보다 적게 사면 산 개월만큼
    ['2027-04-01T23:59:59', 3, kst('2027-07-01T23:59:59')], ['2027-09-30T10:00:00', 1, kst('2027-10-30T10:00:00')],
    // 학기 밖은 산 개월만큼
    ['2027-03-01T23:59:59', 4, kst('2027-07-01T23:59:59')], ['2027-07-01T00:00:00', 1, kst('2027-08-01T00:00:00')],
    ['2027-08-31T12:00:00', 4, kst('2027-12-31T12:00:00')], ['2027-01-31T12:00:00', 1, kst('2027-02-28T12:00:00')],
  ])('%s에 %i개월', (at, months, end) => {
    expect(new Date(semesterEnd(kst(at), months))).toEqual(new Date(end));
  });
});

describe('기존 사용자', () => {
  const free = { plan: null, trial: false, expiresAt: null, trialAvailable: true };
  it.each([
    ['기준 1초 전', '2026-12-31T14:59:59.000Z', true],
    ['기준 시각', '2026-12-31T15:00:00.000Z', false],
    ['기준 1초 뒤', '2026-12-31T15:00:01.000Z', false],
  ])('%s', async (_name, created, founding) => {
    const t = await start();
    // 가장 이른 파일이 둘째 쪽에 있다.
    t.world.drive = [['2027-02-01T00:00:00Z'], [created]];
    const expected = { ...free, founding, features: founding ? ['lms', 'wallpaper', 'adFree'] : [] };
    expect(await t.get()).toEqual([200, expected]);
    expect(t.driveUrls.map((u) => u.searchParams.get('fields'))).toEqual(Array(2).fill('nextPageToken,files(createdTime)'));
    // 저장했으므로 Drive가 막혀도 그대로다.
    t.world.drive = 404;
    expect(await t.get()).toEqual([200, expected]);
  });
  it('조회 실패와 빈 Drive는 해당 없음으로 저장하지 않는다', async () => {
    const t = await start();
    t.world.drive = 404;
    expect(await t.get()).toEqual([502, { error: 'drive_unavailable' }]);
    t.world.drive = [[]];
    expect((await t.get())[1].founding).toBe(false);
    t.world.drive = [['2026-05-01T00:00:00Z']];
    expect((await t.get())[1].founding).toBe(true);
  });
  it('유료 사용자는 Drive가 막혀도 모두 쓴다', async () => {
    const t = await start();
    t.world.drive = 404;
    t.world.apple.o1 = { tx: appleTx() };
    expect(await t.buyApple(appleTx())).toMatchObject([200, { plan: 'monthly', features: ALL }]);
  });
});

describe('구매 연결', () => {
  it('Apple 체험을 두 번 보내도 같고 체험을 쓴 것으로 기록한다', async () => {
    const t = await start();
    const tx = appleTx({ offerType: 1, offerDiscountType: 'FREE_TRIAL' });
    t.world.apple.o1 = { tx };
    const expected = { plan: 'monthly', trial: true, expiresAt: new Date(NOW + 30 * DAY).toISOString(), founding: false, features: ALL, trialAvailable: false };
    expect(await t.buyApple(tx)).toEqual([200, expected]);
    expect(await t.buyApple(tx)).toEqual([200, expected]);
    vi.setSystemTime(NOW + 31 * DAY);
    expect(await t.get()).toEqual([200, { plan: null, trial: false, expiresAt: null, founding: false, features: [], trialAvailable: false }]);
  });
  it('다른 계정의 구매는 409, 끝난 뒤 새로 결제한 것은 새 계정에 연결한다', async () => {
    const t = await start();
    t.world.apple.o1 = { tx: appleTx() };
    await t.buyApple(appleTx());
    expect(await t.buyApple(appleTx(), 'you')).toEqual([409, { error: 'purchase_already_linked' }]);
    vi.setSystemTime(NOW + 40 * DAY);
    expect((await t.buyApple(appleTx(), 'you'))[0]).toBe(409);
    // 늦게 온 자동 갱신은 새 결제가 아니다.
    const next = { transactionId: 't2', expiresDate: NOW + 70 * DAY };
    t.world.apple.o1 = { tx: appleTx({ ...next, transactionReason: 'RENEWAL' }) };
    expect((await t.buyApple(appleTx(), 'you'))[0]).toBe(409);
    t.world.apple.o1 = { tx: appleTx(next) };
    // 알림이 앱보다 먼저 와도 예전 계정에 붙지 않는다.
    await t.appleHook(appleTx(next));
    expect(await t.buyApple(appleTx(next), 'you')).toMatchObject([200, { plan: 'monthly' }]);
    expect((await t.get())[1].plan).toBeNull();
  });
  it('가짜 서명, 다른 상품, 샌드박스, 형식 오류를 거부한다', async () => {
    const t = await start();
    t.world.apple.o1 = { tx: appleTx() };
    expect(await t.buyApple(appleTx({ forged: true }))).toEqual([400, { error: 'invalid_purchase' }]);
    expect(await t.call('POST', '/v1/purchases', 'me', { platform: 'apple', productId: 'daily_premium_yearly', signedTransaction: jws(appleTx()) })).toEqual([400, { error: 'invalid_purchase' }]);
    expect(await t.buyApple(appleTx({ environment: 'Sandbox' }))).toEqual([400, { error: 'sandbox_not_allowed' }]);
    t.world.google.g = googleSub({ testPurchase: {} });
    expect(await t.buyGoogle('daily_premium_yearly', 'g')).toEqual([400, { error: 'sandbox_not_allowed' }]);
    expect(await t.buyGoogle('daily_unknown', 'g')).toEqual([400, { error: 'invalid_request' }]);
    expect(await t.call('POST', '/v1/purchases', 'me', { platform: 'google', productId: 'daily_premium_yearly', purchaseToken: 'g', expiresAt: '2099-01-01' })).toEqual([400, { error: 'invalid_request' }]);
    expect(await t.buyGoogle('daily_premium_yearly', 'none')).toEqual([400, { error: 'invalid_purchase' }]);
    expect((await t.get())[1].plan).toBeNull();
  });
  it('실제 Apple 검증기는 Apple이 서명하지 않은 거래를 거부한다', async () => {
    const real = new AppleStore(appleEnvironments({ privateKey: '', keyId: 'k', issuerId: 'i', appAppleId: 1 }), false);
    await expect(real.purchase(jws(appleTx()), 'daily_premium_monthly')).rejects.toMatchObject({ status: 400, code: 'invalid_purchase' });
  });
  it('Google 구독은 저장한 뒤 확인하고, 확인에 실패하면 502라 다시 보낸다', async () => {
    const t = await start();
    vi.spyOn(console, 'warn').mockImplementation(() => {});
    t.world.google.g = googleSub();
    t.world.postStatus = 503;
    expect(await t.buyGoogle('daily_premium_yearly', 'g')).toEqual([502, { error: 'store_unavailable' }]);
    t.world.postStatus = 200;
    expect(await t.buyGoogle('daily_premium_yearly', 'g')).toMatchObject([200, { plan: 'yearly', trial: false }]);
    expect(t.world.posts.at(-1)).toBe('subscriptions/daily_premium_yearly/tokens/g:acknowledge');
    expect((await t.buyGoogle('daily_premium_yearly', 'g', 'you'))[0]).toBe(409);
    expect(t.world.posts).toHaveLength(2);
  });
  it('요금제를 바꾸면 이전 구독이 끝난 것으로 된다', async () => {
    const t = await start();
    t.world.google.old = googleSub();
    await t.buyGoogle('daily_premium_yearly', 'old');
    t.world.google.new = googleSub({ linkedPurchaseToken: 'old' }, { productId: 'daily_premium_monthly', expiryTime: new Date(NOW + 30 * DAY).toISOString(), latestSuccessfulOrderId: 'GPA.2' });
    expect(await t.buyGoogle('daily_premium_monthly', 'new')).toMatchObject([200, { plan: 'monthly' }]);
  });
  it('학기권은 서버가 끝나는 날을 정하고 소비한다. 결제 대기는 연결하지 않는다', async () => {
    const t = await start();
    t.world.google.g = googleOnce({ purchaseStateContext: { purchaseState: 'PENDING' } });
    expect(await t.buyGoogle('daily_semester_4', 'g')).toEqual([400, { error: 'purchase_pending' }]);
    t.world.google.g = googleOnce();
    expect(await t.buyGoogle('daily_semester_4', 'g')).toMatchObject([200, { plan: 'semester', expiresAt: '2027-06-30T14:59:59.000Z', trialAvailable: true }]);
    expect(t.world.posts).toEqual(['products/daily_semester_4/tokens/g:consume']);
    const tx = appleTx({ productId: 'daily_semester_4', transactionId: 's1', originalTransactionId: 's1', expiresDate: undefined });
    t.world.apple.s1 = { tx };
    expect(await t.buyApple(tx, 'you')).toMatchObject([200, { plan: 'semester', expiresAt: '2027-06-30T14:59:59.000Z' }]);
  });
  it('스토어가 응답하지 않으면 502이고 로그에 식별 정보를 남기지 않는다', async () => {
    const t = await start();
    const logs = (['log', 'warn', 'error'] as const).map((m) => vi.spyOn(console, m).mockImplementation(() => {}));
    t.world.google['secret-token'] = 503;
    expect(await t.buyGoogle('daily_premium_yearly', 'secret-token')).toEqual([502, { error: 'store_unavailable' }]);
    t.world.appleError = new APIException(404, 4040010, 'o1');
    expect(await t.buyApple(appleTx())).toEqual([502, { error: 'store_unavailable' }]);
    expect(logs.flatMap((l) => l.mock.calls)).toEqual([['google play api failed status=503'], ['apple api failed status=404']]);
  });
});

describe('스토어 알림', () => {
  it('Apple 갱신·유예·만료·환불을 반영하고, 역순·중복 알림은 최신 상태를 덮지 않는다', async () => {
    const t = await start();
    t.world.apple.o1 = { tx: appleTx() };
    await t.buyApple(appleTx());
    const renewed = appleTx({ transactionId: 't2', transactionReason: 'RENEWAL', expiresDate: NOW + 60 * DAY });
    t.world.apple.o1 = { tx: renewed };
    // 옛 거래가 든 알림이 새 거래의 알림보다 늦게 와도 지금 상태를 다시 읽는다.
    for (const tx of [renewed, appleTx(), renewed]) expect((await t.appleHook(tx))[0]).toBe(200);
    expect((await t.get())[1].expiresAt).toBe(new Date(NOW + 60 * DAY).toISOString());

    vi.setSystemTime(NOW + 61 * DAY);
    t.world.apple.o1 = { tx: renewed, status: 4, renewal: { autoRenewStatus: 1, gracePeriodExpiresDate: NOW + 76 * DAY } };
    await t.appleHook(renewed);
    expect((await t.get())[1]).toMatchObject({ plan: 'monthly', expiresAt: new Date(NOW + 76 * DAY).toISOString() });
    t.world.apple.o1 = { tx: renewed, status: 2 };
    await t.appleHook(renewed);
    expect((await t.get())[1].plan).toBeNull();

    t.world.apple.o1 = { tx: { ...renewed, revocationDate: NOW }, status: 5 };
    vi.setSystemTime(NOW + 62 * DAY);
    await t.appleHook(renewed);
    expect((await t.get())[1].features).toEqual([]);
  });
  it('먼저 시작해 늦게 끝난 조회는 새 상태를 덮지 않는다', async () => {
    const t = await start();
    t.world.google.g = googleSub();
    await t.buyGoogle('daily_premium_yearly', 'g');
    const { refreshPurchase } = await import('../src/entitlement.js');
    const state = { platform: 'google', id: 'g', productId: 'daily_premium_yearly', transactionId: 'GPA.1', expiresAt: NOW + 5 * DAY, renews: false, trial: false, sandbox: false, refunded: false, boughtByUser: false } as const;
    await refreshPurchase(t.store, state, NOW - 1);
    expect((await t.get())[1].expiresAt).toBe(new Date(NOW + 365 * DAY).toISOString());
    await refreshPurchase(t.store, state, NOW + 1);
    expect((await t.get())[1].expiresAt).toBe(new Date(NOW + 5 * DAY).toISOString());
  });
  it('Google 해지는 낸 기간까지, 보류는 바로 막는다', async () => {
    const t = await start();
    t.world.google.g = googleSub();
    await t.buyGoogle('daily_premium_yearly', 'g');
    const hook = () => t.googleHook({ subscriptionNotification: { purchaseToken: 'g', notificationType: 3 } });
    t.world.google.g = googleSub({ subscriptionState: 'SUBSCRIPTION_STATE_CANCELED' });
    await hook();
    expect((await t.get())[1].plan).toBe('yearly');
    t.world.google.g = googleSub({ subscriptionState: 'SUBSCRIPTION_STATE_ON_HOLD' });
    await hook();
    expect((await t.get())[1].plan).toBeNull();
    t.world.google.g = 410;
    expect((await hook())[0]).toBe(200);
  });
  it('Google 학기권 환불은 알림이 먼저 와도, 탈퇴한 뒤 다시 보내도 유지된다', async () => {
    const t = await start();
    const refund = (purchaseToken: string) => t.googleHook({ voidedPurchaseNotification: { purchaseToken, productType: 2, refundType: 1 } });
    t.world.google = { a: googleOnce(), b: googleOnce({ orderId: 'GPA.8' }) };
    await refund('a');
    expect((await t.buyGoogle('daily_semester_4', 'a'))[1].plan).toBeNull();
    expect((await t.buyGoogle('daily_semester_4', 'b'))[1].plan).toBe('semester');
    await refund('b');
    expect((await t.get())[1].plan).toBeNull();
    await t.call('DELETE', '/v1/entitlement', 'me');
    expect((await t.buyGoogle('daily_semester_4', 'b'))[1].plan).toBeNull();
  });
  it('Play 스토어에서 재구독한 새 토큰은 이전 구독의 계정에 연결하고 확인한다', async () => {
    const t = await start();
    vi.spyOn(console, 'warn').mockImplementation(() => {});
    t.world.google.old = googleSub({ acknowledgementState: 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED' });
    await t.buyGoogle('daily_premium_yearly', 'old');
    vi.setSystemTime(NOW + 400 * DAY);
    expect((await t.get())[1].plan).toBeNull();
    const again = (expiredPurchaseToken: string) =>
      googleSub({ outOfAppPurchaseContext: { expiredPurchaseToken } }, { expiryTime: new Date(NOW + 765 * DAY).toISOString(), latestSuccessfulOrderId: 'GPA.2' });
    t.world.google = { new: again('old'), stranger: again('unknown') };
    const hook = async (purchaseToken: string) => (await t.googleHook({ subscriptionNotification: { purchaseToken, notificationType: 4 } }))[0];
    // 확인에 실패하면 Google이 알림을 다시 보내고, 그때 다시 확인한다.
    t.world.postStatus = 503;
    expect(await hook('new')).toBe(502);
    t.world.postStatus = 200;
    expect(await hook('new')).toBe(200);
    expect(t.world.posts).toEqual(Array(2).fill('subscriptions/daily_premium_yearly/tokens/new:acknowledge'));
    expect((await t.get())[1].plan).toBe('yearly');
    // 이전 구독의 주인을 모르면 연결도 확인도 하지 않는다.
    expect(await hook('stranger')).toBe(200);
    expect(t.world.posts).toHaveLength(2);
    expect(await t.store.list('purchases')).toHaveLength(2);
  });
  it('서명이나 토큰이 틀린 알림은 401, 모르는 구매와 다른 앱은 무시한다', async () => {
    const t = await start();
    t.world.google.g = googleSub();
    expect(await t.call('POST', '/v1/webhooks/apple', undefined, { signedPayload: jws({ forged: true }) })).toEqual([401, { error: 'invalid_signature' }]);
    const n = { subscriptionNotification: { purchaseToken: 'g' } };
    expect(await t.googleHook(n, 'bad')).toEqual([401, { error: 'invalid_token' }]);
    expect((await t.call('POST', '/v1/webhooks/google', undefined, {}))[0]).toBe(401);
    expect((await t.googleHook(n))[0]).toBe(200);
    expect((await t.googleHook({ ...n, packageName: 'com.other' }))[0]).toBe(200);
    expect((await t.googleHook({ testNotification: {} }))[0]).toBe(200);
    expect(await t.store.list('purchases')).toEqual([]);
  });
});

it('탈퇴하면 연결을 지우고 스토어 해지가 필요한지 알려 준다', async () => {
  const t = await start();
  t.world.apple.o1 = { tx: appleTx() };
  await t.buyApple(appleTx());
  expect(await t.call('DELETE', '/v1/entitlement', 'me')).toEqual([200, { deleted: true, storeCancellationRequired: true }]);
  expect([await t.store.list('accounts'), await t.store.list('purchases')]).toEqual([[], []]);
  expect(await t.call('DELETE', '/v1/entitlement', 'me')).toEqual([200, { deleted: true, storeCancellationRequired: false }]);
  expect((await t.buyApple(appleTx(), 'you'))[0]).toBe(200);
});

it('탈퇴 도중에 온 환불 알림도 남아 다시 연결해도 권한이 없다', async () => {
  const t = await start();
  t.world.google.g = googleOnce();
  await t.buyGoogle('daily_semester_4', 'g');
  const refund = () => t.googleHook({ voidedPurchaseNotification: { purchaseToken: 'g', productType: 2, refundType: 1 } });
  // 탈퇴가 구매 기록을 지우기 직전에 환불을 끼워 넣는다.
  for (const name of ['take', 'delete'] as const) {
    const real = t.store[name].bind(t.store) as (...a: unknown[]) => Promise<unknown>;
    vi.spyOn(t.store, name).mockImplementationOnce((async (...a: unknown[]) => {
      await refund();
      return real(...a);
    }) as never);
  }
  await t.call('DELETE', '/v1/entitlement', 'me');
  expect((await t.buyGoogle('daily_semester_4', 'g'))[1].plan).toBeNull();
});

it('요금제 변경을 예약한 구독도 탈퇴할 때 해지가 필요하다고 알려 준다', async () => {
  const t = await start();
  const current = googleSub({}, { autoRenewingPlan: { autoRenewEnabled: false } });
  t.world.google.g = { ...current, lineItems: [...current.lineItems, { productId: 'daily_premium_monthly', autoRenewingPlan: { autoRenewEnabled: true } }] };
  expect(await t.buyGoogle('daily_premium_yearly', 'g')).toMatchObject([200, { plan: 'yearly' }]);
  expect((await t.call('DELETE', '/v1/entitlement', 'me'))[1].storeCancellationRequired).toBe(true);
});

it('주문 번호가 없어도 Google 구매 토큰을 그대로 저장하지 않는다', async () => {
  const t = await start();
  t.world.google['raw-token'] = googleOnce({ orderId: undefined });
  expect((await t.buyGoogle('daily_semester_4', 'raw-token'))[1].plan).toBe('semester');
  expect(JSON.stringify(await t.store.list('purchases'))).not.toContain('raw-token');
});

it('현황은 지난 확인 뒤의 체험·결제만 한 번씩 세고 샌드박스와 식별 정보는 빼고 준다', async () => {
  const t = await start({ allowSandbox: true });
  const trial = appleTx({ offerType: 1, offerDiscountType: 'FREE_TRIAL' });
  t.world.apple = { o1: { tx: trial }, o2: { tx: appleTx({ originalTransactionId: 'o2', transactionId: 't9', environment: 'Sandbox' }) } };
  t.world.google.g = googleSub();
  await t.buyApple(trial);
  await t.buyApple(trial);
  await t.buyApple(appleTx({ originalTransactionId: 'o2', transactionId: 't9', environment: 'Sandbox' }), 'tester');
  await t.buyGoogle('daily_premium_yearly', 'g', 'you');
  vi.setSystemTime(NOW + 2 * 60_000);
  const first = await billingSummary(t.store, 'admin');
  expect(first).toEqual({ since: null, until: new Date(NOW + 60_000).toISOString(), newTrials: 1, newPayments: 1, totalSubscribers: 2, onTrial: 1 });
  expect(await billingSummary(t.store, 'admin')).toMatchObject({ since: first.until, newTrials: 0, newPayments: 0, totalSubscribers: 2 });
  // 체험이 끝나고 처음 결제됐다.
  t.world.apple.o1 = { tx: appleTx({ transactionId: 't2', transactionReason: 'RENEWAL', expiresDate: NOW + 60 * DAY }) };
  await t.appleHook(trial);
  vi.setSystemTime(NOW + 5 * 60_000);
  expect(await billingSummary(t.store, 'admin')).toMatchObject({ newTrials: 0, newPayments: 1, totalSubscribers: 2, onTrial: 0 });
});

it('잠금을 켜면 Duet은 유료 계정만 쓴다', async () => {
  const t = await start();
  t.world.apple.o1 = { tx: appleTx() };
  await t.buyApple(appleTx());
  const drive = vi.fn(async () => 'token');
  await expect(paidOnly(t.store, 'you', drive)()).rejects.toThrow('프리미엄');
  expect(drive).not.toHaveBeenCalled();
  expect(await paidOnly(t.store, 'me', drive)()).toBe('token');
});

describe('일정 정리는 구독이나 체험 중인 계정만 쓴다', () => {
  type T = Awaited<ReturnType<typeof start>>;
  const buy = async (t: T, over: object = {}) => {
    const tx = appleTx(over);
    t.world.apple.o1 = { tx };
    expect((await t.buyApple(tx))[1].plan).toBe('monthly');
  };
  it.each<[string, number, (t: T) => Promise<unknown>]>([
    ['구독 중', 200, (t) => buy(t)],
    ['체험 중', 200, (t) => buy(t, { offerType: 1, offerDiscountType: 'FREE_TRIAL' })],
    ['만료', 403, async (t) => {
      await buy(t);
      vi.setSystemTime(NOW + 31 * DAY);
    }],
    ['환불', 403, async (t) => {
      await buy(t);
      vi.setSystemTime(NOW + DAY);
      t.world.apple.o1 = { tx: appleTx({ revocationDate: NOW + DAY }), status: 5 };
      expect((await t.appleHook(appleTx()))[0]).toBe(200);
    }],
    ['기존 사용자 혜택만 있음', 403, async (t) => {
      t.world.drive = [['2026-12-01T00:00:00Z']];
      expect((await t.get())[1].founding).toBe(true);
    }],
    ['구독 없음', 403, async () => {}],
  ])('%s: %i', async (_name, status, prepare) => {
    const t = await start();
    await prepare(t);
    server!.close();
    const write = vi.fn(async () => '문장');
    const app = digestApp({
      store: t.store, dailyLimit: 1, write,
      fetchImpl: (async (_u: string, init: { body: URLSearchParams }) => Response.json({ aud: AUD, sub: init.body.get('access_token') })) as unknown as typeof fetch,
    });
    server = await new Promise<Server>((done) => {
      const s = app.listen(0, '127.0.0.1', () => done(s));
    });
    const res = await realFetch(`http://127.0.0.1:${(server.address() as AddressInfo).port}/v1/digest`, {
      method: 'POST', headers: { authorization: 'Bearer me', 'content-type': 'application/json' },
      body: JSON.stringify({ when: 'today', date: '2027-03-10', locale: 'ko', items: [{ kind: 'allDay', title: 'a' }] }),
    });
    expect([res.status, await res.json()]).toEqual([status, status === 200 ? { text: '문장' } : { error: 'subscription_required' }]);
    expect(write).toHaveBeenCalledTimes(status === 200 ? 1 : 0);
  });
});
