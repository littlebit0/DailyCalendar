import { appleEnvironments, AppleStore } from './apple.js';
import { billingApp } from './billing.js';
import { envFlag } from './entitlement.js';
import { GooglePlayStore } from './google-play.js';
import { FirestoreStore } from './store.js';
import { parsePrices, WebBilling } from './web-billing.js';

function env(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`환경 변수 ${name}가 필요합니다.`);
  return v;
}

const appAppleId = Number(env('APPLE_APP_ID'));
if (!Number.isInteger(appAppleId)) throw new Error('APPLE_APP_ID는 숫자여야 합니다.');
const allowSandbox = envFlag('BILLING_ALLOW_SANDBOX');

const store = new FirestoreStore();
// 페이앱 아이디가 있을 때만 웹에서 판다.
const web = process.env.PAYAPP_USER_ID
  ? new WebBilling(store, {
      userId: env('PAYAPP_USER_ID'),
      linkKey: env('PAYAPP_LINK_KEY'),
      linkVal: env('PAYAPP_LINK_VAL'),
      requestKey: env('PAYAPP_REQUEST_KEY'),
      baseUrl: env('WEB_BASE_URL').replace(/\/$/, ''),
      googleClientId: env('WEB_GOOGLE_CLIENT_ID'),
      supportEmail: env('WEB_SUPPORT_EMAIL'),
      prices: parsePrices(env('WEB_PRICES')),
    })
  : undefined;

const app = billingApp({
  store,
  web,
  apple: new AppleStore(
    appleEnvironments({ privateKey: env('APPLE_IAP_PRIVATE_KEY'), keyId: env('APPLE_IAP_KEY_ID'), issuerId: env('APPLE_IAP_ISSUER_ID'), appAppleId }),
    allowSandbox,
  ),
  google: new GooglePlayStore({ allowSandbox, pushAudience: env('GOOGLE_PUBSUB_AUDIENCE'), pushServiceAccount: env('GOOGLE_PUBSUB_SERVICE_ACCOUNT') }),
});
const port = Number(process.env.PORT ?? 8080);
app.listen(port, () => console.log(`daily-billing listening on ${port}`));
