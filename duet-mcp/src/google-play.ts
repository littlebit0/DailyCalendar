import { GoogleAuth, OAuth2Client } from 'google-auth-library';
import { sha256 } from './crypto.js';
import { productOf, semesterEnd, type PurchaseState } from './entitlement.js';
import { HttpError } from './http.js';

const PACKAGE_NAME = 'com.littlebit0.dailycalendar';
const API = `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${PACKAGE_NAME}/purchases`;

interface Subscription {
  subscriptionState?: string;
  acknowledgementState?: string;
  linkedPurchaseToken?: string;
  /** Play 스토어에서 재구독한 구매에만 있고, 구매를 확인하면 사라진다. */
  outOfAppPurchaseContext?: { expiredPurchaseToken?: string };
  testPurchase?: object;
  lineItems?: {
    productId?: string;
    expiryTime?: string;
    latestSuccessfulOrderId?: string;
    autoRenewingPlan?: { autoRenewEnabled?: boolean };
    offerPhase?: { freeTrial?: object };
  }[];
}
interface OneTime {
  orderId?: string;
  purchaseCompletionTime?: string;
  testPurchaseContext?: object;
  purchaseStateContext?: { purchaseState?: string };
  productLineItem?: { productId?: string; productOfferDetails?: { consumptionState?: string; refundableQuantity?: number } }[];
}

/** 이용할 수 있는 구독 상태. 해지했어도 낸 기간까지, 결제 실패는 유예 기간까지다. */
const USABLE = new Set(['SUBSCRIPTION_STATE_ACTIVE', 'SUBSCRIPTION_STATE_CANCELED', 'SUBSCRIPTION_STATE_IN_GRACE_PERIOD']);

/** confirm은 Google에 구매를 받았다고 알린다. 3일 안에 하지 않으면 Google이 환불한다. */
export interface GooglePurchase {
  state: PurchaseState;
  confirm: () => Promise<void>;
}

export type RtdnTarget = { token: string; semester: boolean; refunded: boolean };

export interface GoogleOptions {
  allowSandbox: boolean;
  /** Pub/Sub 푸시 구독에 적은 audience와 서비스 계정 이메일. */
  pushAudience: string;
  pushServiceAccount: string;
  accessToken?: () => Promise<string | null | undefined>;
  verifyIdToken?: (idToken: string, audience: string) => Promise<{ email?: string; email_verified?: boolean } | undefined>;
  fetchImpl?: typeof fetch;
}

export class GooglePlayStore {
  private readonly accessToken: NonNullable<GoogleOptions['accessToken']>;
  private readonly verifyIdToken: NonNullable<GoogleOptions['verifyIdToken']>;
  private readonly f: typeof fetch;

  constructor(private readonly o: GoogleOptions) {
    const auth = new GoogleAuth({ scopes: ['https://www.googleapis.com/auth/androidpublisher'] });
    const oidc = new OAuth2Client();
    this.accessToken = o.accessToken ?? (() => auth.getAccessToken());
    this.verifyIdToken = o.verifyIdToken ?? (async (idToken, audience) => (await oidc.verifyIdToken({ idToken, audience })).getPayload());
    this.f = o.fetchImpl ?? fetch;
  }

  async purchase(token: string, productId: string): Promise<GooglePurchase> {
    const product = productOf(productId);
    if (!product) throw new HttpError(400, 'invalid_purchase');
    const found = await this.current(token, product.plan === 'semester');
    if (found.state.productId !== productId) throw new HttpError(400, 'invalid_purchase');
    return found;
  }

  /** Google에서 지금 상태를 읽는다. */
  async current(token: string, semester: boolean): Promise<GooglePurchase> {
    const found = semester ? await this.oneTime(token) : await this.subscription(token);
    if (found.state.sandbox && !this.o.allowSandbox) throw new HttpError(400, 'sandbox_not_allowed');
    return found;
  }

  private async subscription(token: string): Promise<GooglePurchase> {
    const s = (await this.call('GET', `subscriptionsv2/tokens/${encodeURIComponent(token)}`)) as Subscription;
    if (s.subscriptionState === 'SUBSCRIPTION_STATE_PENDING') throw new HttpError(400, 'purchase_pending');
    // 요금제 변경을 예약하면 아직 시작하지 않은 상품이 만료 시각 없이 함께 온다.
    const item = (s.lineItems ?? [])
      .filter((i) => i.expiryTime && i.latestSuccessfulOrderId && productOf(i.productId) && productOf(i.productId)!.plan !== 'semester')
      .sort((a, b) => Date.parse(b.expiryTime!) - Date.parse(a.expiryTime!))[0];
    if (!item) throw new HttpError(400, 'invalid_purchase');
    const expiry = Date.parse(item.expiryTime!);
    const resubscribes = s.outOfAppPurchaseContext?.expiredPurchaseToken;
    return {
      state: {
        platform: 'google',
        id: token,
        productId: item.productId!,
        transactionId: item.latestSuccessfulOrderId!,
        expiresAt: USABLE.has(s.subscriptionState ?? '') ? expiry : Math.min(expiry, Date.now()),
        // 변경을 예약하면 지금 상품은 꺼지고 다음 상품만 자동 갱신이 켜져 있다.
        renews: s.lineItems!.some((i) => i.autoRenewingPlan?.autoRenewEnabled) && s.subscriptionState !== 'SUBSCRIPTION_STATE_EXPIRED',
        trial: item.offerPhase?.freeTrial !== undefined,
        sandbox: s.testPurchase !== undefined,
        refunded: false,
        boughtByUser: false,
        ...(s.linkedPurchaseToken && { replaces: s.linkedPurchaseToken }),
        ...(resubscribes && { resubscribes }),
      },
      confirm: async () => {
        if (s.acknowledgementState !== 'ACKNOWLEDGEMENT_STATE_PENDING') return;
        await this.call('POST', `subscriptions/${encodeURIComponent(item.productId!)}/tokens/${encodeURIComponent(token)}:acknowledge`);
      },
    };
  }

  private async oneTime(token: string): Promise<GooglePurchase> {
    const p = (await this.call('GET', `productsv2/tokens/${encodeURIComponent(token)}`)) as OneTime;
    const state = p.purchaseStateContext?.purchaseState;
    if (state === 'PENDING') throw new HttpError(400, 'purchase_pending');
    const item = p.productLineItem?.[0];
    const product = productOf(item?.productId);
    const boughtAt = Date.parse(p.purchaseCompletionTime ?? '');
    if (product?.plan !== 'semester' || Number.isNaN(boughtAt)) throw new HttpError(400, 'invalid_purchase');
    const refunded = state !== 'PURCHASED' || item!.productOfferDetails?.refundableQuantity === 0;
    return {
      state: {
        platform: 'google',
        id: token,
        productId: item!.productId!,
        transactionId: p.orderId ?? sha256(token),
        expiresAt: semesterEnd(boughtAt, product.months),
        renews: false,
        trial: false,
        sandbox: p.testPurchaseContext !== undefined,
        refunded,
        boughtByUser: true,
      },
      // 소비하면 확인도 함께 된다. 소비하지 않으면 다음 학기에 같은 상품을 다시 살 수 없다.
      confirm: async () => {
        if (refunded || item!.productOfferDetails?.consumptionState === 'CONSUMPTION_STATE_CONSUMED') return;
        await this.call('POST', `products/${encodeURIComponent(item!.productId!)}/tokens/${encodeURIComponent(token)}:consume`);
      },
    };
  }

  /** Pub/Sub이 보낸 요청인지 확인한다. */
  async verifyPush(idToken: string): Promise<void> {
    const claims = await this.verifyIdToken(idToken, this.o.pushAudience).catch(() => undefined);
    if (claims?.email !== this.o.pushServiceAccount || claims.email_verified !== true) throw new HttpError(401, 'invalid_token');
  }

  /** 알림이 가리키는 구매. 우리 앱의 구매 알림이 아니면 undefined. */
  target(data: string): RtdnTarget | undefined {
    let n: {
      packageName?: string;
      subscriptionNotification?: { purchaseToken?: string };
      oneTimeProductNotification?: { purchaseToken?: string };
      voidedPurchaseNotification?: { purchaseToken?: string; productType?: number };
    } | null;
    try {
      n = JSON.parse(Buffer.from(data, 'base64').toString());
    } catch {
      throw new HttpError(400, 'invalid_request');
    }
    if (n?.packageName !== PACKAGE_NAME) return undefined;
    const voided = n.voidedPurchaseNotification;
    const token = (n.subscriptionNotification ?? n.oneTimeProductNotification ?? voided)?.purchaseToken;
    if (!token) return undefined;
    const semester = n.oneTimeProductNotification !== undefined || voided?.productType === 2;
    return { token, semester, refunded: semester && voided !== undefined };
  }

  /** 주소에 구매 토큰이 들어가므로 오류에는 상태 코드만 남긴다. */
  private async call(method: 'GET' | 'POST', path: string): Promise<unknown> {
    let status: number | undefined;
    try {
      const res = await this.f(`${API}/${path}`, {
        method,
        headers: { authorization: `Bearer ${await this.accessToken()}`, 'content-type': 'application/json' },
        ...(method === 'POST' && { body: '{}' }),
        signal: AbortSignal.timeout(10_000),
      });
      status = res.status;
      if (res.ok) return method === 'GET' ? await res.json() : undefined;
    } catch {
      // 연결 실패와 인증 실패도 아래에서 일시 오류로 답한다.
    }
    if (method === 'GET' && (status === 400 || status === 404 || status === 410)) throw new HttpError(400, 'invalid_purchase');
    console.warn(`google play api failed status=${status ?? 'none'}`);
    throw new HttpError(502, 'store_unavailable');
  }
}
