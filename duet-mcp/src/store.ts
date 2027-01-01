import { Firestore } from '@google-cloud/firestore';

export type Collection = 'clients' | 'pending' | 'codes' | 'tokens' | 'google' | 'accounts' | 'purchases' | 'charges' | 'summaries' | 'usage' | 'orders';

export interface Write {
  key: string;
  value: unknown;
  expiresAtMs?: number;
}

/** 만료 시각(ms)이 지난 항목은 읽히지 않는다. */
export interface Store {
  get<T>(c: Collection, key: string): Promise<T | undefined>;
  set(c: Collection, key: string, value: unknown, expiresAtMs?: number): Promise<void>;
  delete(c: Collection, key: string): Promise<void>;
  /**
   * accept를 통과한 항목을 읽으면서 지운다(원자적). 동시에 불러도 한 번만 값을 돌려준다.
   * replace가 돌려준 항목은 같은 묶음으로 저장한다. 저장에 실패하면 원래 항목도 남는다.
   */
  take<T>(c: Collection, key: string, accept?: (v: T) => boolean, replace?: (v: T) => Write[]): Promise<T | undefined>;
  /** 읽고 고쳐 쓰기(원자적). change가 undefined를 돌려주면 쓰지 않는다. change는 여러 번 불릴 수 있다. */
  update<T>(c: Collection, key: string, change: (current: T | undefined) => T | undefined, expiresAtMs?: number): Promise<void>;
  /** 만료되지 않은 항목 전부. expiringAfterMs를 주면 만료 시각이 그보다 늦은 항목만. */
  list<T>(c: Collection, expiringAfterMs?: number): Promise<T[]>;
}

export class MemoryStore implements Store {
  private readonly m = new Map<string, { v: unknown; exp?: number }>();
  async get<T>(c: Collection, key: string): Promise<T | undefined> {
    const hit = this.m.get(`${c}/${key}`);
    if (!hit) return undefined;
    if (hit.exp !== undefined && hit.exp <= Date.now()) {
      this.m.delete(`${c}/${key}`);
      return undefined;
    }
    return hit.v as T;
  }
  async set(c: Collection, key: string, value: unknown, exp?: number): Promise<void> {
    this.m.set(`${c}/${key}`, { v: value, exp });
  }
  async delete(c: Collection, key: string): Promise<void> {
    this.m.delete(`${c}/${key}`);
  }
  async take<T>(c: Collection, key: string, accept?: (v: T) => boolean, replace?: (v: T) => Write[]): Promise<T | undefined> {
    const k = `${c}/${key}`;
    // 읽기와 삭제 사이에 await가 없어야 원자적이다.
    const hit = this.m.get(k);
    if (!hit || (hit.exp !== undefined && hit.exp <= Date.now())) return undefined;
    if (accept && !accept(hit.v as T)) return undefined;
    const writes = replace?.(hit.v as T) ?? [];
    this.m.delete(k);
    for (const w of writes) this.m.set(`${c}/${w.key}`, { v: w.value, exp: w.expiresAtMs });
    return hit.v as T;
  }
  async update<T>(c: Collection, key: string, change: (current: T | undefined) => T | undefined, exp?: number): Promise<void> {
    const k = `${c}/${key}`;
    const hit = this.m.get(k);
    const next = change(hit && (hit.exp === undefined || hit.exp > Date.now()) ? (hit.v as T) : undefined);
    if (next !== undefined) this.m.set(k, { v: next, exp });
  }
  async list<T>(c: Collection, expiringAfterMs?: number): Promise<T[]> {
    return [...this.m]
      .filter(([k, { exp }]) => k.startsWith(`${c}/`) && (exp === undefined ? expiringAfterMs === undefined : exp > Math.max(Date.now(), expiringAfterMs ?? 0)))
      .map(([, { v }]) => v as T);
  }
}

// Firestore 자동 삭제(TTL)는 날짜 형식 필드만 보므로 expireAt을 함께 둔다.
const record = (value: unknown, exp?: number) => ({ v: JSON.stringify(value), ...(exp !== undefined ? { exp, expireAt: new Date(exp) } : {}) });

/** Cloud Run 인스턴스가 바뀌어도 로그인이 유지되도록 Firestore에 둔다. */
export class FirestoreStore implements Store {
  private readonly db = new Firestore();
  private ref(c: Collection, key: string) {
    return this.db.collection(`duet_${c}`).doc(key);
  }
  async get<T>(c: Collection, key: string): Promise<T | undefined> {
    const snap = await this.ref(c, key).get();
    if (!snap.exists) return undefined;
    const d = snap.data() as { v: string; exp?: number };
    if (d.exp !== undefined && d.exp <= Date.now()) {
      await this.ref(c, key).delete();
      return undefined;
    }
    return JSON.parse(d.v) as T;
  }
  async set(c: Collection, key: string, value: unknown, exp?: number): Promise<void> {
    await this.ref(c, key).set(record(value, exp));
  }
  async delete(c: Collection, key: string): Promise<void> {
    await this.ref(c, key).delete();
  }
  async take<T>(c: Collection, key: string, accept?: (v: T) => boolean, replace?: (v: T) => Write[]): Promise<T | undefined> {
    const ref = this.ref(c, key);
    return this.db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists) return undefined;
      const d = snap.data() as { v: string; exp?: number };
      if (d.exp !== undefined && d.exp <= Date.now()) return undefined;
      const v = JSON.parse(d.v) as T;
      if (accept && !accept(v)) return undefined;
      const writes = replace?.(v) ?? [];
      tx.delete(ref);
      for (const w of writes) tx.set(this.ref(c, w.key), record(w.value, w.expiresAtMs));
      return v;
    });
  }
  async update<T>(c: Collection, key: string, change: (current: T | undefined) => T | undefined, exp?: number): Promise<void> {
    const ref = this.ref(c, key);
    await this.db.runTransaction(async (tx) => {
      const d = (await tx.get(ref)).data() as { v: string; exp?: number } | undefined;
      const next = change(d && (d.exp === undefined || d.exp > Date.now()) ? (JSON.parse(d.v) as T) : undefined);
      if (next !== undefined) tx.set(ref, record(next, exp));
    });
  }
  async list<T>(c: Collection, expiringAfterMs?: number): Promise<T[]> {
    const all = this.db.collection(`duet_${c}`);
    const snap = await (expiringAfterMs === undefined ? all : all.where('exp', '>', expiringAfterMs)).get();
    return snap.docs
      .map((s) => s.data() as { v: string; exp?: number })
      .filter((d) => d.exp === undefined || d.exp > Date.now())
      .map((d) => JSON.parse(d.v) as T);
  }
}
