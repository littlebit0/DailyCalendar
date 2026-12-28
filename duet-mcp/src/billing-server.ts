import { appleEnvironments, AppleStore } from './apple.js';
import { billingApp } from './billing.js';
import { envFlag } from './entitlement.js';
import { GooglePlayStore } from './google-play.js';
import { FirestoreStore } from './store.js';

function env(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`환경 변수 ${name}가 필요합니다.`);
  return v;
}

const appAppleId = Number(env('APPLE_APP_ID'));
if (!Number.isInteger(appAppleId)) throw new Error('APPLE_APP_ID는 숫자여야 합니다.');
const allowSandbox = envFlag('BILLING_ALLOW_SANDBOX');

const app = billingApp({
  store: new FirestoreStore(),
  apple: new AppleStore(
    appleEnvironments({ privateKey: env('APPLE_IAP_PRIVATE_KEY'), keyId: env('APPLE_IAP_KEY_ID'), issuerId: env('APPLE_IAP_ISSUER_ID'), appAppleId }),
    allowSandbox,
  ),
  google: new GooglePlayStore({ allowSandbox, pushAudience: env('GOOGLE_PUBSUB_AUDIENCE'), pushServiceAccount: env('GOOGLE_PUBSUB_SERVICE_ACCOUNT') }),
});
const port = Number(process.env.PORT ?? 8080);
app.listen(port, () => console.log(`daily-billing listening on ${port}`));
