import { digestApp, geminiWriter } from './digest.js';
import { envFlag, hasPaidPlan } from './entitlement.js';
import { FirestoreStore } from './store.js';

const apiKey = process.env.GEMINI_API_KEY;
if (!apiKey) throw new Error('환경 변수 GEMINI_API_KEY가 필요합니다.');

const store = envFlag('REQUIRE_ENTITLEMENT') ? new FirestoreStore() : undefined;
const app = digestApp({
  allowedSubs: (process.env.ALLOWED_GOOGLE_SUBS ?? '').split(',').map((s) => s.trim()).filter(Boolean),
  dailyLimit: Number(process.env.DIGEST_DAILY_LIMIT ?? 30),
  write: geminiWriter(apiKey, process.env.GEMINI_MODEL ?? 'gemini-3.5-flash-lite'),
  ...(store && { hasPaidPlan: (sub: string) => hasPaidPlan(store, sub) }),
});
const port = Number(process.env.PORT ?? 8080);
app.listen(port, () => console.log(`daily-digest listening on ${port}`));
