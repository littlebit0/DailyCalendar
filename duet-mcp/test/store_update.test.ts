import { expect, it, vi } from 'vitest';

type Doc = Record<string, unknown>;
const docs = vi.hoisted(() => new Map<string, { data: Record<string, unknown>; version: number }>());

// 읽은 뒤 다른 쓰기가 끼어들면 처음부터 다시 하는 Firestore 트랜잭션을 흉내 낸다.
vi.mock('@google-cloud/firestore', () => ({
  Firestore: class {
    collection = (c: string) => ({ doc: (key: string) => `${c}/${key}` });
    async runTransaction(run: (tx: unknown) => Promise<unknown>) {
      for (;;) {
        const read = new Map<string, number>();
        const writes: [string, Doc][] = [];
        await run({
          get: async (ref: string) => {
            read.set(ref, docs.get(ref)?.version ?? 0);
            const data = docs.get(ref)?.data;
            await new Promise((r) => setTimeout(r));
            return { data: () => data };
          },
          set: (ref: string, data: Doc) => writes.push([ref, data]),
        });
        if ([...read].some(([ref, version]) => (docs.get(ref)?.version ?? 0) !== version)) continue;
        for (const [ref, data] of writes) docs.set(ref, { data, version: (docs.get(ref)?.version ?? 0) + 1 });
        return;
      }
    }
  },
}));

const { FirestoreStore } = await import('../src/store.js');

it('서버 두 대가 동시에 더해도 빠뜨리지 않고, 만료 시각을 TTL용 날짜로도 남긴다', async () => {
  const stores = [new FirestoreStore(), new FirestoreStore()];
  const exp = Date.now() + 60_000;
  await Promise.all(Array.from({ length: 20 }, (_, i) => stores[i % 2]!.update<number>('usage', 'k', (n = 0) => (n < 15 ? n + 1 : undefined), exp)));
  expect(docs.get('duet_usage/k')?.data).toEqual({ v: '15', exp, expireAt: new Date(exp) });
});

it('만료된 값은 없는 것으로 본다', async () => {
  docs.set('duet_usage/old', { data: { v: '30', exp: Date.now() - 1 }, version: 1 });
  await new FirestoreStore().update<number>('usage', 'old', (n = 0) => n + 1, Date.now() + 1000);
  expect(docs.get('duet_usage/old')?.data.v).toBe('1');
});
