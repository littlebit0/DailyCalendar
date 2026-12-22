import { Firestore } from '@google-cloud/firestore';

export type Collection = 'clients' | 'pending' | 'codes' | 'tokens' | 'google';

/** 만료 시각(ms)이 지난 항목은 읽히지 않는다. */
export interface Store {
  get<T>(c: Collection, key: string): Promise<T | undefined>;
  set(c: Collection, key: string, value: unknown, expiresAtMs?: number): Promise<void>;
  delete(c: Collection, key: string): Promise<void>;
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
}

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
    await this.ref(c, key).set({ v: JSON.stringify(value), ...(exp !== undefined ? { exp } : {}) });
  }
  async delete(c: Collection, key: string): Promise<void> {
    await this.ref(c, key).delete();
  }
}
