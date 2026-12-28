import { Firestore, type Transaction } from '@google-cloud/firestore';

export type Collection = 'identities' | 'profiles' | 'codes' | 'sessions' | 'links' | 'blocks' | 'limits' | 'invites' | 'grants' | 'shares';
export type Where = [field: string, op: '==' | 'array-contains', value: string];

/** 한 거래. Firestore 규칙대로 모든 읽기는 첫 쓰기보다 먼저 한다. */
export interface Tx {
  get<T>(c: Collection, id: string): Promise<T | undefined>;
  find<T>(c: Collection, where: Where): Promise<{ id: string; data: T }[]>;
  set(c: Collection, id: string, value: object): void;
  delete(c: Collection, id: string): void;
}

export interface Db {
  /** body는 충돌하면 다시 실행되므로 거래 밖의 상태를 바꾸지 않는다. */
  run<T>(body: (tx: Tx) => Promise<T>): Promise<T>;
  read<T>(body: (tx: Tx) => Promise<T>): Promise<T>;
}

/** 테스트용. 거래를 하나씩 실행하고 끝까지 성공한 거래만 반영한다. */
export class MemoryDb implements Db {
  readonly docs = new Map<string, object>();
  private queue: Promise<unknown> = Promise.resolve();

  read<T>(body: (tx: Tx) => Promise<T>): Promise<T> {
    return this.run(body);
  }

  run<T>(body: (tx: Tx) => Promise<T>): Promise<T> {
    const run = this.queue.then(async () => {
      const writes: (() => void)[] = [];
      const reading = () => {
        if (writes.length > 0) throw new Error('쓰기 뒤에는 읽을 수 없습니다.');
      };
      const result = await body({
        get: async <V>(c: Collection, id: string) => {
          reading();
          return structuredClone(this.docs.get(`${c}/${id}`)) as V | undefined;
        },
        find: async <V>(c: Collection, [field, op, value]: Where) => {
          reading();
          return [...this.docs]
            .filter(([path, doc]) => {
              const actual = (doc as Record<string, unknown>)[field];
              return path.startsWith(`${c}/`) && (op === '==' ? actual === value : Array.isArray(actual) && actual.includes(value));
            })
            .map(([path, doc]) => ({ id: path.slice(c.length + 1), data: structuredClone(doc) as V }));
        },
        set: (c, id, value) => void writes.push(() => this.docs.set(`${c}/${id}`, structuredClone(value))),
        delete: (c, id) => void writes.push(() => this.docs.delete(`${c}/${id}`)),
      });
      for (const write of writes) write();
      return result;
    });
    this.queue = run.catch(() => undefined);
    return run;
  }
}

export class FirestoreDb implements Db {
  constructor(private readonly db = new Firestore()) {}

  run<T>(body: (tx: Tx) => Promise<T>): Promise<T> {
    return this.db.runTransaction((t) => body(this.wrap(t)));
  }

  read<T>(body: (tx: Tx) => Promise<T>): Promise<T> {
    return this.db.runTransaction((t) => body(this.wrap(t)), { readOnly: true });
  }

  private wrap(t: Transaction): Tx {
    // 같은 데이터베이스를 쓰는 duet-mcp의 `duet_`와 섞이지 않게 이름을 나눈다.
    const collection = (c: Collection) => this.db.collection(`social_${c}`);
    return {
      get: async <V>(c: Collection, id: string) => (await t.get(collection(c).doc(id))).data() as V | undefined,
      find: async <V>(c: Collection, where: Where) =>
        (await t.get(collection(c).where(...where))).docs.map((d) => ({ id: d.id, data: d.data() as V })),
      set: (c, id, value) => void t.set(collection(c).doc(id), value),
      delete: (c, id) => void t.delete(collection(c).doc(id)),
    };
  }
}
