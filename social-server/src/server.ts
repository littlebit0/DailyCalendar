import { createApp } from './app.js';
import { createVerifier } from './credentials.js';
import { FirestoreDb } from './db.js';
import { SocialService } from './service.js';
import { SharingService } from './sharing.js';

const list = (name: string): string[] => (process.env[name] ?? '').split(',').map((s) => s.trim()).filter(Boolean);

// 비어 있으면 createVerifier가 시작을 막는다. 모든 앱의 토큰을 받는 서버로 뜨지 않게 한다.
const verify = createVerifier({ googleClientIds: list('GOOGLE_CLIENT_IDS'), appleClientIds: list('APPLE_CLIENT_IDS') });
const port = Number(process.env.PORT ?? 8080);
const db = new FirestoreDb();
createApp(new SocialService(db), new SharingService(db), verify).listen(port, () => console.log(`daily-social-server listening on ${port}`));
