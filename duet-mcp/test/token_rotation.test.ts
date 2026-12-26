import { beforeEach, describe, expect, it, vi } from 'vitest';
import { InvalidGrantError } from '@modelcontextprotocol/sdk/server/auth/errors.js';
import { DailyOAuthProvider } from '../src/auth.js';
import { sha256 } from '../src/crypto.js';
import { FirestoreStore, MemoryStore, type Store } from '../src/store.js';

/** 커밋할 때 한꺼번에 쓰고, 새 값을 저장하는 쓰기를 failWrites번 실패시키는 Firestore 대역. */
const fake = vi.hoisted(() => ({ docs: new Map<string, unknown>(), failWrites: 0, queue: Promise.resolve() as Promise<unknown> }));
vi.mock('@google-cloud/firestore', () => {
  const write = (apply: () => void, stores = true) => {
    if (stores && fake.failWrites > 0) {
      fake.failWrites--;
      throw new Error('UNAVAILABLE');
    }
    apply();
  };
  const doc = (path: string) => ({
    path,
    get: async () => ({ exists: fake.docs.has(path), data: () => fake.docs.get(path) }),
    set: async (v: unknown) => write(() => fake.docs.set(path, v)),
    delete: async () => write(() => fake.docs.delete(path), false),
  });
  type Ref = ReturnType<typeof doc>;
  class Firestore {
    collection(name: string) {
      return { doc: (key: string) => doc(`${name}/${key}`) };
    }
    runTransaction<T>(body: (tx: unknown) => Promise<T>): Promise<T> {
      const run = fake.queue.then(async () => {
        const writes: (() => void)[] = [];
        let stores = false;
        const result = await body({
          get: (ref: Ref) => ref.get(),
          set: (ref: Ref, v: unknown) => {
            stores = true;
            writes.push(() => fake.docs.set(ref.path, v));
          },
          delete: (ref: Ref) => void writes.push(() => fake.docs.delete(ref.path)),
        });
        if (writes.length > 0) write(() => writes.forEach((w) => w()), stores);
        return result;
      });
      fake.queue = run.catch(() => undefined);
      return run;
    }
  }
  return { Firestore };
});

/** 다음 저장 한 번이 실패한다. */
class FlakyMemoryStore extends MemoryStore {
  failNext = false;
  private check(): void {
    if (!this.failNext) return;
    this.failNext = false;
    throw new Error('UNAVAILABLE');
  }
  override async set(...args: Parameters<MemoryStore['set']>): Promise<void> {
    this.check();
    return super.set(...args);
  }
  override async take<T>(...[c, key, accept, replace]: Parameters<Store['take']>): Promise<T | undefined> {
    return super.take<T>(c, key, accept, replace && ((v) => {
      this.check();
      return replace(v);
    }));
  }
}

const client = { client_id: 'c1', redirect_uris: [] };
const provider = (store: Store, subs: string[] = []) =>
  new DailyOAuthProvider(
    { baseUrl: 'https://x.test', googleClientId: 'cid', googleClientSecret: 'sec', tokenEncKey: Buffer.alloc(32, 7).toString('base64'),
      allowedGoogleSubs: subs, allowedRedirectHosts: ['claude.ai'] },
    store,
  );

beforeEach(() => {
  fake.docs.clear();
  fake.failWrites = 0;
});

describe.each([
  ['MemoryStore', () => {
    const store = new FlakyMemoryStore();
    return { store, failNext: () => { store.failNext = true; } };
  }],
  ['FirestoreStore', () => ({ store: new FirestoreStore() as Store, failNext: () => { fake.failWrites = 1; } })],
] as [string, () => { store: Store; failNext: () => void }][])('갱신 토큰 회전: %s', (_name, make) => {
  async function connected() {
    const { store, failNext } = make();
    await store.set('tokens', sha256('r1'), { sub: 'sub-1', clientId: 'c1', kind: 'refresh', expiresAtMs: Date.now() + 60_000 }, Date.now() + 60_000);
    return { store, failNext, p: provider(store) };
  }

  it('저장에 실패하면 기존 토큰으로 다시 갱신할 수 있다', async () => {
    const { p, failNext } = await connected();
    failNext();
    await expect(p.exchangeRefreshToken(client, 'r1')).rejects.toThrow('UNAVAILABLE');
    const next = await p.exchangeRefreshToken(client, 'r1');
    expect((await p.verifyAccessToken(next.access_token)).extra?.sub).toBe('sub-1');
  });

  it('정상 갱신 뒤에는 새 토큰만 쓸 수 있다', async () => {
    const { p } = await connected();
    const next = await p.exchangeRefreshToken(client, 'r1');
    await expect(p.exchangeRefreshToken(client, 'r1')).rejects.toBeInstanceOf(InvalidGrantError);
    await expect(p.exchangeRefreshToken(client, next.refresh_token!)).resolves.toBeTruthy();
  });

  it('동시에 갱신해도 연결은 하나만 생긴다', async () => {
    const { p } = await connected();
    const results = await Promise.allSettled([p.exchangeRefreshToken(client, 'r1'), p.exchangeRefreshToken(client, 'r1')]);
    expect(results.filter((r) => r.status === 'fulfilled')).toHaveLength(1);
  });

  it('다른 클라이언트의 요청은 토큰을 쓰지 않는다', async () => {
    const { p } = await connected();
    await expect(p.exchangeRefreshToken({ ...client, client_id: 'c2' }, 'r1')).rejects.toBeInstanceOf(InvalidGrantError);
    await expect(p.exchangeRefreshToken(client, 'r1')).resolves.toBeTruthy();
  });

  it('허용 목록에서 빠진 계정에는 새 토큰을 만들지 않는다', async () => {
    const { store } = await connected();
    await expect(provider(store, ['other']).exchangeRefreshToken(client, 'r1')).rejects.toBeInstanceOf(InvalidGrantError);
    await expect(provider(store).exchangeRefreshToken(client, 'r1')).rejects.toBeInstanceOf(InvalidGrantError);
  });
});
