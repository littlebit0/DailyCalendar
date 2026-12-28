import {
  APIException,
  AppStoreServerAPIClient,
  Environment,
  SignedDataVerifier,
  Status,
  VerificationException,
  VerificationStatus,
  type JWSTransactionDecodedPayload,
} from '@apple/app-store-server-library';
import { productOf, semesterEnd, type PurchaseState } from './entitlement.js';
import { HttpError } from './http.js';

const BUNDLE_ID = 'com.littlebit0.daily';

// https://www.apple.com/certificateauthority/ 의 Apple Root CA - G3.
// SHA-256 63:34:3A:BF:B8:9A:6A:03:EB:B5:7E:9B:3F:5F:A7:BE:7C:4F:5C:75:6F:30:17:B3:A8:C4:88:C3:65:3E:91:79
const APPLE_ROOT_CA_G3 = `-----BEGIN CERTIFICATE-----
MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwS
QXBwbGUgUm9vdCBDQSAtIEczMSYwJAYDVQQLDB1BcHBsZSBDZXJ0aWZpY2F0aW9u
IEF1dGhvcml0eTETMBEGA1UECgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcN
MTQwNDMwMTgxOTA2WhcNMzkwNDMwMTgxOTA2WjBnMRswGQYDVQQDDBJBcHBsZSBS
b290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRpZmljYXRpb24gQXV0aG9y
aXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqGSM49
AgEGBSuBBAAiA2IABJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtf
TjjTuxxEtX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqXl5dvMVztK517
IDvYuVTZXpmkOlEKMaNCMEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySr
MA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMDA2gA
MGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3meoyhpmvOwgPUnPWTxnS4
at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkLF1vLUagM
6BgD56KyKA==
-----END CERTIFICATE-----`;

type Verifier = Pick<SignedDataVerifier, 'verifyAndDecodeTransaction' | 'verifyAndDecodeRenewalInfo' | 'verifyAndDecodeNotification'>;
type Api = Pick<AppStoreServerAPIClient, 'getAllSubscriptionStatuses' | 'getTransactionInfo'>;
export interface AppleEnvironment {
  verifier: Verifier;
  api: Api;
}

export interface AppleKeys {
  privateKey: string;
  keyId: string;
  issuerId: string;
  appAppleId: number;
}

export function appleEnvironments(k: AppleKeys): Record<'production' | 'sandbox', AppleEnvironment> {
  const root = [Buffer.from(APPLE_ROOT_CA_G3)];
  const make = (environment: Environment): AppleEnvironment => ({
    verifier: new SignedDataVerifier(root, true, environment, BUNDLE_ID, k.appAppleId),
    api: new AppStoreServerAPIClient(k.privateKey, k.keyId, k.issuerId, BUNDLE_ID, environment),
  });
  return { production: make(Environment.PRODUCTION), sandbox: make(Environment.SANDBOX) };
}

/** 서명 확인. 인증서 폐기 여부를 묻는 통신이 실패한 것은 가짜 서명과 구분한다. */
async function verified<T>(run: Promise<T>): Promise<T> {
  try {
    return await run;
  } catch (e) {
    if (e instanceof VerificationException && e.status !== VerificationStatus.RETRYABLE_VERIFICATION_FAILURE) throw new HttpError(400, 'invalid_purchase');
    throw new HttpError(502, 'store_unavailable');
  }
}

/** 서명을 확인한 거래만 묻는다. 방금 한 구매는 App Store가 잠시 모를 수 있어 404도 일시 오류로 답한다. */
async function asked<T>(run: Promise<T>): Promise<T> {
  try {
    return await run;
  } catch (e) {
    console.warn(`apple api failed status=${e instanceof APIException ? e.httpStatusCode : 'none'}`);
    throw new HttpError(502, 'store_unavailable');
  }
}

/** 어느 환경의 검증기를 쓸지 고르는 데만 쓴다. 고른 검증기가 서명과 환경을 다시 확인한다. */
function claimsSandbox(jws: string): boolean {
  try {
    const p = JSON.parse(Buffer.from(jws.split('.')[1] ?? '', 'base64url').toString());
    return (p.environment ?? p.data?.environment ?? p.summary?.environment) === 'Sandbox';
  } catch {
    throw new HttpError(400, 'invalid_purchase');
  }
}

export class AppleStore {
  constructor(
    private readonly envs: Record<'production' | 'sandbox', AppleEnvironment>,
    private readonly allowSandbox: boolean,
  ) {}

  /** 앱이 보낸 거래의 서명을 확인하고 App Store에서 지금 상태를 읽는다. */
  async purchase(signedTransaction: string, productId: string): Promise<PurchaseState> {
    const sandbox = claimsSandbox(signedTransaction);
    if (sandbox && !this.allowSandbox) throw new HttpError(400, 'sandbox_not_allowed');
    const env = this.envs[sandbox ? 'sandbox' : 'production'];
    const tx = await verified(env.verifier.verifyAndDecodeTransaction(signedTransaction));
    if (tx.productId !== productId) throw new HttpError(400, 'invalid_purchase');
    return this.current(env, sandbox, tx);
  }

  /** 알림이 가리키는 구매. current는 App Store에서 지금 상태를 읽는다. 처리할 구매가 없으면 undefined. */
  async notification(signedPayload: string): Promise<{ id: string; current: () => Promise<PurchaseState> } | undefined> {
    const sandbox = claimsSandbox(signedPayload);
    if (sandbox && !this.allowSandbox) return undefined;
    const env = this.envs[sandbox ? 'sandbox' : 'production'];
    const { data } = await verified(env.verifier.verifyAndDecodeNotification(signedPayload));
    if (!data?.signedTransactionInfo) return undefined;
    const tx = await verified(env.verifier.verifyAndDecodeTransaction(data.signedTransactionInfo));
    if (!productOf(tx.productId)) return undefined;
    return { id: purchaseId(tx), current: () => this.current(env, sandbox, tx) };
  }

  private async current({ verifier, api }: AppleEnvironment, sandbox: boolean, from: JWSTransactionDecodedPayload): Promise<PurchaseState> {
    if (!productOf(from.productId)) throw new HttpError(400, 'invalid_purchase');
    const id = purchaseId(from);
    let signed: string | undefined;
    let status: number | undefined;
    let signedRenewal: string | undefined;
    if (productOf(from.productId)!.plan === 'semester') {
      signed = (await asked(api.getTransactionInfo(id))).signedTransactionInfo;
    } else {
      const last = (await asked(api.getAllSubscriptionStatuses(id))).data?.flatMap((g) => g.lastTransactions ?? []).find((t) => t.originalTransactionId === id);
      signed = last?.signedTransactionInfo;
      status = last?.status;
      signedRenewal = last?.signedRenewalInfo;
    }
    if (!signed) throw new HttpError(400, 'invalid_purchase');
    const tx = await verified(verifier.verifyAndDecodeTransaction(signed));
    const product = productOf(tx.productId);
    if (!product || purchaseId(tx) !== id || !tx.transactionId || !tx.purchaseDate) throw new HttpError(400, 'invalid_purchase');
    const renewal = signedRenewal ? await verified(verifier.verifyAndDecodeRenewalInfo(signedRenewal)) : undefined;
    const live = status === Status.ACTIVE || status === Status.BILLING_RETRY || status === Status.BILLING_GRACE_PERIOD;
    const expiresAt =
      product.plan === 'semester' ? semesterEnd(tx.purchaseDate, product.months)
      : status === Status.BILLING_GRACE_PERIOD ? (renewal?.gracePeriodExpiresDate ?? tx.expiresDate)
      : tx.expiresDate;
    if (!expiresAt) throw new HttpError(400, 'invalid_purchase');
    return {
      platform: 'apple',
      id,
      productId: tx.productId!,
      transactionId: tx.transactionId,
      expiresAt,
      renews: live && renewal?.autoRenewStatus === 1,
      trial: tx.offerType === 1 && tx.offerDiscountType === 'FREE_TRIAL',
      sandbox,
      refunded: tx.revocationDate !== undefined || status === Status.REVOKED,
      boughtByUser: tx.transactionReason === 'PURCHASE',
    };
  }
}

/** 구독은 갱신해도 바뀌지 않는 첫 거래 번호로, 1회 구매는 거래 번호로 구분한다. */
function purchaseId(tx: JWSTransactionDecodedPayload): string {
  const id = productOf(tx.productId)?.plan === 'semester' ? tx.transactionId : tx.originalTransactionId;
  if (!id) throw new HttpError(400, 'invalid_purchase');
  return id;
}
