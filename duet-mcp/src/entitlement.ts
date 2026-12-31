import type { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { sha256 } from './crypto.js';
import { hasFileCreatedBefore, type GetToken } from './drive.js';
import { HttpError } from './http.js';
import type { Store } from './store.js';

const PAID_FEATURES = ['digest', 'lms', 'duet', 'wallpaper', 'adFree'] as const;
const FOUNDING_FEATURES = ['lms', 'wallpaper', 'adFree'] as const;
const FOUNDING_CUTOFF_MS = Date.parse('2027-01-01T00:00:00+09:00');

type Plan = 'monthly' | 'yearly' | 'semester';
type Product = { plan: 'monthly' | 'yearly' } | { plan: 'semester'; months: number };
const PRODUCTS = new Map<string, Product>([
  ['daily_premium_monthly', { plan: 'monthly' }],
  ['daily_premium_yearly', { plan: 'yearly' }],
  ...[4, 3, 2, 1].map((months): [string, Product] => [`daily_semester_${months}`, { plan: 'semester', months }]),
]);
export const productOf = (productId: string | undefined): Product | undefined => PRODUCTS.get(productId ?? '');

export interface Entitlement {
  plan: Plan | null;
  trial: boolean;
  expiresAt: string | null;
  founding: boolean;
  features: readonly string[];
  trialAvailable: boolean;
}

/** 스토어에서 방금 확인한 구매 상태. */
export interface PurchaseState {
  platform: 'apple' | 'google' | 'web';
  /** 구독 하나 또는 1회 구매 하나를 가리키는 값. Google은 구매 토큰이라 해시로만 저장한다. */
  id: string;
  productId: string;
  /** 결제 한 번을 가리키는 값. 갱신하면 바뀐다. */
  transactionId: string;
  expiresAt: number;
  /** 스토어가 앞으로 다시 결제할 수 있으면 true. */
  renews: boolean;
  trial: boolean;
  sandbox: boolean;
  refunded: boolean;
  /** 자동 갱신이 아니라 사용자가 직접 산 결제면 true. */
  boughtByUser: boolean;
  /** 요금제 변경 등으로 이 구매가 대신하는 이전 구매의 id. */
  replaces?: string;
  /** 웹에서 산 이용권의 주문 번호. */
  order?: string;
  /** Play 스토어에서 재구독했을 때, 이미 끝난 이전 구독의 id. 주인을 찾는 데만 쓴다. */
  resubscribes?: string;
}

interface PurchaseRecord extends Omit<PurchaseState, 'id' | 'boughtByUser' | 'replaces' | 'resubscribes'> {
  /** 연결된 계정. 없으면 환불 표시만 남은 기록이다. */
  owner?: string;
  /** 스토어에 물어본 시각. 늦게 끝난 옛 조회가 최신 상태를 덮지 않게 한다. */
  checkedAt: number;
}

interface Account {
  purchases: string[];
  founding?: boolean;
  trialUsed?: boolean;
}

export const KST_MS = 9 * 3_600_000;

/** 학기 끝까지 남은 개월 수. 학기 중(3/2~6/30, 9/1~12/31)이 아니면 undefined. */
export function semesterMonthsLeft(at: number): number | undefined {
  const kst = new Date(at + KST_MS);
  const month = kst.getUTCMonth() + 1;
  const day = kst.getUTCDate();
  if (month >= 9) return 13 - month;
  if (month < 3 || month > 6 || (month === 3 && day < 2)) return undefined;
  return 7 - month + (day < 2 ? 1 : 0);
}

/** 한국 시간으로 몇 개월 뒤 같은 시각. 없는 날짜(예: 2월 30일)는 그달 마지막 날로 한다. */
export function monthsLater(at: number, months: number): number {
  const kst = new Date(at + KST_MS);
  const month = kst.getUTCMonth() + months;
  const lastDay = new Date(Date.UTC(kst.getUTCFullYear(), month + 1, 0)).getUTCDate();
  kst.setUTCMonth(month, Math.min(kst.getUTCDate(), lastDay));
  return kst.getTime() - KST_MS;
}

/** 학기권이 끝나는 시각. 학기 끝까지면 마지막 날 23:59:59(한국 시간)이다. */
export function semesterEnd(purchasedAt: number, months: number): number {
  const kst = new Date(purchasedAt + KST_MS);
  const left = semesterMonthsLeft(purchasedAt);
  if (left !== undefined && months >= left) return Date.UTC(kst.getUTCFullYear(), kst.getUTCMonth() < 6 ? 6 : 12, 1) - KST_MS - 1000;
  // 학기 밖이거나 남은 개월보다 적게 샀으면 산 개월만큼.
  return monthsLater(purchasedAt, months);
}

const purchaseKey = (platform: string, id: string): string => sha256(`${platform}:${id}`);
export const accountKey = (sub: string): string => sha256(sub);
const isActive = (p: PurchaseRecord): boolean => !p.refunded && p.expiresAt > Date.now();

function merge(cur: PurchaseRecord | undefined, p: PurchaseState, checkedAt: number, owner: string): PurchaseRecord {
  if (cur && cur.checkedAt > checkedAt) return { ...cur, owner };
  const { id: _id, boughtByUser: _bought, replaces: _replaces, resubscribes: _resubscribes, ...state } = p;
  // Google 1회 구매의 환불 알림은 조회 결과에 나타나지 않을 수 있어 한번 받으면 유지한다.
  const refunded = p.refunded || (p.platform === 'google' && cur?.refunded === true);
  return { ...state, refunded, owner, checkedAt };
}

const CHARGE_TTL_MS = 400 * 86_400_000;
interface Charge {
  kind: 'trial' | 'payment';
  at: number;
}

/** 연결과 갱신 뒤에 공통으로 하는 일. 여러 번 해도 결과가 같다. */
async function settle(store: Store, account: string, p: PurchaseState, checkedAt: number): Promise<void> {
  const key = purchaseKey(p.platform, p.id);
  await store.update<Account>('accounts', account, (cur) => ({
    ...cur,
    purchases: [...new Set([...(cur?.purchases ?? []), key])],
    // 스토어의 체험은 구독한 적이 없는 사람만 받는다.
    ...(productOf(p.productId)?.plan !== 'semester' && { trialUsed: true }),
  }));
  if (p.replaces) {
    await store.update<PurchaseRecord>('purchases', purchaseKey(p.platform, p.replaces), (cur) =>
      cur && cur.checkedAt <= checkedAt ? { ...cur, expiresAt: Math.min(cur.expiresAt, checkedAt), renews: false, checkedAt } : undefined);
  }
  if (p.sandbox || p.refunded || p.expiresAt <= Date.now()) return;
  const at = Date.now();
  await store.update<Charge>('charges', sha256(`${p.platform}:${p.transactionId}`), (cur) =>
    cur ? undefined : { kind: p.trial ? 'trial' : 'payment', at }, at + CHARGE_TTL_MS);
}

/** 예전 구독이 끝난 뒤 같은 Apple 계정으로 새로 결제한 것. Apple은 같은 id를 주지만 새로 산 사람의 구매다. */
const boughtAgain = (cur: PurchaseRecord, p: PurchaseState): boolean => !isActive(cur) && p.boughtByUser && cur.transactionId !== p.transactionId;

/** 앱이 보낸 구매를 계정에 연결한다. 다른 계정의 구매면 409. */
export async function linkPurchase(store: Store, sub: string, p: PurchaseState, checkedAt: number): Promise<void> {
  await linkToAccount(store, accountKey(sub), p, checkedAt);
}

export async function linkToAccount(store: Store, account: string, p: PurchaseState, checkedAt: number): Promise<void> {
  let conflict = false;
  await store.update<PurchaseRecord>('purchases', purchaseKey(p.platform, p.id), (cur) => {
    conflict = cur?.owner !== undefined && cur.owner !== account && !boughtAgain(cur, p);
    return conflict ? undefined : merge(cur, p, checkedAt, account);
  });
  if (conflict) throw new HttpError(409, 'purchase_already_linked');
  await settle(store, account, p, checkedAt);
}

export async function isLinked(store: Store, platform: string, id: string): Promise<boolean> {
  return (await store.get<PurchaseRecord>('purchases', purchaseKey(platform, id)))?.owner !== undefined;
}

/**
 * 스토어 알림을 받고 다시 확인한 상태를 반영한다. 앱 밖에서 재구독한 구매는 이전 구독의 계정에 연결한다.
 * 연결된 계정이 없으면 아무것도 하지 않고 false를 돌려준다.
 */
export async function refreshPurchase(store: Store, p: PurchaseState, checkedAt: number): Promise<boolean> {
  const previous = p.resubscribes && (await store.get<PurchaseRecord>('purchases', purchaseKey(p.platform, p.resubscribes)))?.owner;
  let owner: string | undefined;
  await store.update<PurchaseRecord>('purchases', purchaseKey(p.platform, p.id), (cur) => {
    // 새로 산 사람이 누구인지는 앱이 구매를 보내야 안다. 예전 계정에 먼저 붙이면 그 요청이 409가 된다.
    owner = cur && boughtAgain(cur, p) ? undefined : (cur?.owner ?? (previous || undefined));
    return owner ? merge(cur, p, checkedAt, owner) : undefined;
  });
  if (owner) await settle(store, owner, p, checkedAt);
  return owner !== undefined;
}

/** Google 1회 구매 환불. 앱이 구매를 보내기 전에 와도 잊지 않도록 기록을 남긴다. */
export async function refundGooglePurchase(store: Store, id: string): Promise<void> {
  await store.update<PurchaseRecord>('purchases', purchaseKey('google', id), (cur) => ({
    ...(cur ?? { platform: 'google', productId: '', transactionId: '', expiresAt: 0, renews: false, trial: false, sandbox: false, checkedAt: 0 }),
    refunded: true,
  }));
}

/** 웹 결제 한 건의 환불. 정기결제의 지난달 결제를 환불한 것이면 지금 이용권은 그대로 둔다. */
export async function refundWebPurchase(store: Store, account: string, p: PurchaseState): Promise<void> {
  const { id, boughtByUser: _bought, ...state } = p;
  await store.update<PurchaseRecord>('purchases', purchaseKey('web', id), (cur) =>
    // 환불 통보가 결제 통보보다 먼저 와도 기록을 남긴다. 뒤늦은 결제 통보는 checkedAt이 일러 덮지 못한다.
    cur && cur.transactionId !== p.transactionId ? undefined : { ...(cur ?? state), owner: account, refunded: true, checkedAt: Date.now() });
}

/** 웹 정기결제를 해지했다고 적는다. 이미 낸 기간은 그대로 쓴다. */
export async function stopWebRenewal(store: Store, order: string): Promise<void> {
  await store.update<PurchaseRecord>('purchases', purchaseKey('web', order), (cur) => cur && { ...cur, renews: false });
}

/** 웹페이지에 보여 줄 지금 이용권과, 아직 해지하지 않은 웹 정기결제의 주문 번호. */
export async function webPlanOf(store: Store, account: string) {
  const own = (await ownPurchases(store, account, await store.get<Account>('accounts', account))).map((x) => x.p);
  const best = own.filter(isActive).sort((a, b) => b.expiresAt - a.expiresAt)[0];
  return {
    active: best && { platform: best.platform, plan: productOf(best.productId)!.plan, expiresAt: best.expiresAt, renews: best.renews },
    renewingOrders: own.flatMap((p) => (p.platform === 'web' && p.renews && p.order ? [p.order] : [])),
    orders: own.flatMap((p) => (p.order ? [p.order] : [])),
  };
}

async function ownPurchases(store: Store, account: string, record: Account | undefined): Promise<{ key: string; p: PurchaseRecord }[]> {
  const all = await Promise.all((record?.purchases ?? []).map(async (key) => ({ key, p: await store.get<PurchaseRecord>('purchases', key) })));
  return all.filter((x): x is { key: string; p: PurchaseRecord } => x.p?.owner === account);
}

/** 기존 사용자인지. 확인되면 계정에 저장해 다시 묻지 않는다. 조회에 실패하면 던지고 저장하지 않는다. */
async function foundingOf(store: Store, account: string, record: Account | undefined, getToken: GetToken): Promise<boolean> {
  if (record?.founding !== undefined) return record.founding;
  const founding = await hasFileCreatedBefore(getToken, FOUNDING_CUTOFF_MS);
  // 파일이 아직 없는 계정은 첫 동기화 전일 수 있어 저장하지 않는다.
  if (founding !== undefined) await store.update<Account>('accounts', account, (cur) => ({ purchases: [], ...cur, founding }));
  return founding ?? false;
}

export async function entitlementOf(store: Store, sub: string, getToken: GetToken): Promise<Entitlement> {
  const account = accountKey(sub);
  const record = await store.get<Account>('accounts', account);
  const best = (await ownPurchases(store, account, record)).map((x) => x.p).filter(isActive).sort((a, b) => b.expiresAt - a.expiresAt)[0];
  const founding = await foundingOf(store, account, record, getToken).catch(() => {
    // 유료 권한은 Drive와 상관없이 준다. 그 밖에는 기존 사용자를 잠그지 않도록 모른다고 답한다.
    if (!best) throw new HttpError(502, 'drive_unavailable');
    return false;
  });
  return {
    plan: best ? productOf(best.productId)!.plan : null,
    trial: best?.trial ?? false,
    expiresAt: best ? new Date(best.expiresAt).toISOString() : null,
    founding,
    features: best ? PAID_FEATURES : founding ? FOUNDING_FEATURES : [],
    trialAvailable: !record?.trialUsed,
  };
}

/** AI 일정 정리와 Duet 연결은 기존 사용자 혜택에 없어 유료 권한만 본다. */
export async function hasPaidPlan(store: Store, sub: string): Promise<boolean> {
  const account = accountKey(sub);
  return (await ownPurchases(store, account, await store.get<Account>('accounts', account))).some((x) => isActive(x.p));
}

/** Drive 토큰을 주기 전에 유료 권한을 확인한다. 요청마다 새로 만들며, 한 요청에서는 한 번만 확인한다. */
export function paidOnly(store: Store, sub: string, getToken: GetToken): GetToken {
  let check: Promise<boolean> | undefined;
  return async (rejected) => {
    if (!(await (check ??= hasPaidPlan(store, sub)))) throw new Error('Daily 프리미엄이 필요합니다. Daily 앱의 설정에서 구독한 뒤 다시 시도하세요.');
    return getToken(rejected);
  };
}

/** 계정의 연결 정보를 모두 지운다. 돌려주는 값은 스토어에서 따로 해지해야 하는 구독이 있는지다. */
export async function deleteAccount(store: Store, sub: string): Promise<boolean> {
  const account = accountKey(sub);
  let renews = false;
  for (const key of (await store.get<Account>('accounts', account))?.purchases ?? []) {
    // 환불 표시는 계정 정보 없이 남겨, 환불한 구매를 다시 연결하지 못하게 한다.
    // 그사이 온 환불 알림을 지우지 않도록 최신 기록을 읽으면서 지운다.
    const p = await store.take<PurchaseRecord>('purchases', key, (cur) => cur.owner === account, (cur) =>
      cur.refunded ? [{ key, value: { ...cur, owner: undefined } }] : []);
    renews ||= p?.renews === true;
  }
  await store.delete('accounts', account);
  return renews;
}

/** 마지막으로 부른 뒤의 새 체험·결제 수와 현재 구독자 수. 식별 정보는 없다. */
export async function billingSummary(store: Store, adminSub: string) {
  const seen = accountKey(adminSub);
  const since = (await store.get<{ until: number }>('summaries', seen))?.until ?? 0;
  // 지금 저장 중인 결제를 놓치지 않도록 1분 전까지만 세고, 나머지는 다음에 센다.
  const until = Date.now() - 60_000;
  const charges = (await store.list<Charge>('charges', since + CHARGE_TTL_MS)).filter((c) => c.at <= until);
  // shortcut: 구매 기록을 모두 읽어 센다. 기록이 수만 건이 되면 집계 문서를 따로 둔다.
  const active = (await store.list<PurchaseRecord>('purchases')).filter((p) => p.owner && !p.sandbox && isActive(p));
  const owners = (list: PurchaseRecord[]) => new Set(list.map((p) => p.owner)).size;
  await store.set('summaries', seen, { until: Math.max(since, until) });
  return {
    since: since ? new Date(since).toISOString() : null,
    until: new Date(until).toISOString(),
    newTrials: charges.filter((c) => c.kind === 'trial').length,
    newPayments: charges.filter((c) => c.kind === 'payment').length,
    totalSubscribers: owners(active),
    onTrial: owners(active.filter((p) => p.trial)),
  };
}

export function registerBillingTool(server: McpServer, store: Store, adminSub: string): void {
  server.registerTool(
    'billing_summary',
    {
      description:
        '개발자 전용. Daily 유료 구독 현황을 조회한다. 입력은 없다. 예약 작업에서 그대로 부르면 된다. ' +
        'newTrials(새 무료체험)와 newPayments(실제 결제, 자동 갱신 포함)는 지난번에 이 도구를 부른 뒤(since)부터 until까지의 수다. ' +
        'totalSubscribers는 지금 이용 중인 사람 수(체험·학기권 포함)이고 그중 onTrial명이 체험 중이다. ' +
        '부르면 새로 센 구간이 확인한 것으로 처리되므로 한 번만 부르고 결과를 사용자에게 알린다. newTrials와 newPayments가 모두 0이면 알리지 않아도 된다.',
      inputSchema: {},
      annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false },
    },
    async () => ({ content: [{ type: 'text' as const, text: JSON.stringify(await billingSummary(store, adminSub), null, 2) }] }),
  );
}

/** 켜고 끄는 환경 변수. 잘못 적은 값을 꺼짐으로 넘기지 않는다. */
export function envFlag(name: string): boolean {
  const v = process.env[name] || 'false';
  if (v !== 'true' && v !== 'false') throw new Error(`환경 변수 ${name}는 true나 false여야 합니다.`);
  return v === 'true';
}
