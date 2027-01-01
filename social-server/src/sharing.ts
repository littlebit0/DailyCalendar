import { createHash } from 'node:crypto';
import { z } from 'zod';
import type { Db, Tx } from './db.js';
import { ApiError } from './errors.js';
import { grantId, linkId, own, people, type LinkRec, type Person } from './service.js';

/** 삭제와 공유 해제 기록을 이만큼 지켜, 그동안 꺼져 있던 기기가 예전 일정을 되살리지 못하게 한다. */
const GONE_KEPT_MS = 60 * 24 * 3600_000;
/** Firestore 문서 하나의 한도는 1MiB다. */
export const MAX_SHARE_BYTES = 900_000;

const fields = { location: z.boolean(), memo: z.boolean(), url: z.boolean() };
const ruleSchema = z.strictObject({ level: z.enum(['busy', 'detail']), ...fields });
/** 앱이 공유마다 다른 salt로 만든 HMAC. 분류와 일정의 원래 ID는 서버에 오지 않는다. */
const keySchema = z.string().regex(/^[0-9a-f]{32}$/);

export const grantSchema = z.strictObject({
  /** 이 설정을 만들 때 본 version. 처음이면 0. */
  base: z.number().int().min(0),
  salt: z.string().regex(/^[0-9a-f]{64}$/),
  settings: z.strictObject({
    categories: z.array(keySchema).max(200),
    rule: ruleSchema,
    included: z.record(keySchema, ruleSchema).refine((v) => Object.keys(v).length <= 500),
    hidden: z.array(keySchema).max(500),
  }),
});

const instant = z.iso.datetime();
const date = z.iso.date();
const recurrence = z.strictObject({
  frequency: z.enum(['daily', 'weekly', 'monthly', 'yearly']),
  interval: z.number().int().min(1),
  until: date.optional(),
  count: z.number().int().min(1).optional(),
  anchorDay: z.number().int().min(1).max(31).optional(),
  excluded: z.array(date).max(20_000).optional(),
  details: z.string().max(4000).optional(),
});
const text = (max: number) => z.string().min(1).max(max).optional();
const shown = { recurrence: recurrence.optional(), title: z.string().max(300).optional(), location: text(300), memo: text(2000), url: text(2000) };
const contentSchema = z.union([
  z.strictObject({ startAt: instant, endAt: instant, timeZone: text(64), ...shown }),
  z.strictObject({ startDate: date, endDate: date, ...shown }),
]);
/** 일정이 마지막으로 바뀐 시각(마이크로초). 앱이 이전 변경보다 1마이크로초만 늦추기도 하므로 받은 그대로 비교한다. */
const time = z.number().int().min(0);

export const uploadSchema = z.strictObject({
  version: z.number().int().min(1),
  /** of는 이 일정이 갈라져 나온 반복 일정들이고 가까운 것부터다. 자기 규칙이 없으면 그 규칙을 물려받는다. */
  put: z.array(z.strictObject({ id: keySchema, of: z.array(keySchema).max(100).optional(), time, hash: z.string().regex(/^[0-9a-f]{32}$/), content: contentSchema })).max(500),
  /** gone은 일정이 삭제되었다는 뜻이고, 아니면 더 이상 공유하지 않는다는 뜻이다. */
  remove: z.array(z.strictObject({ id: keySchema, time, gone: z.boolean() })).max(5000),
});

type Rule = z.infer<typeof ruleSchema>;
type Settings = z.infer<typeof grantSchema>['settings'];
type Content = z.infer<typeof contentSchema>;

export interface GrantRec {
  owner: string;
  friend: string;
  salt: string;
  /** 설정이 바뀔 때마다 커진다. 지웠다 다시 만들어도 예전 값과 겹치지 않도록 시각에서 시작한다. */
  version: number;
  /** 올라간 일정이 바뀔 때마다 커진다. */
  rev: number;
  /** 필드 하나로 저장해 항목마다 색인이 생기지 않게 한다. */
  settings: string;
}
interface Share {
  live: Record<string, { t: number; h: string; of?: string[]; c: Content }>;
  /** 지웠거나 공유를 그만둔 일정. 변경 시각이 t 이하인 버전은 다시 받지 않는다. at은 기록한 시각(밀리초)이다. */
  gone: Record<string, { t: number; at: number }>;
}

/** 공유를 그만둔 일정은 바꾸지 않고 다시 공유할 수 있으므로, 그 버전(t)보다 오래된 것만 막는다. */
const olderThan = (t: number) => t - 1;

export interface Grant {
  uid: string;
  salt: string;
  version: number;
  rev: number;
  settings: Settings;
}

const view = (rec: GrantRec): Grant => ({
  uid: rec.friend,
  salt: rec.salt,
  version: rec.version,
  rev: rec.rev,
  settings: JSON.parse(rec.settings) as Settings,
});

async function readShare(tx: Tx, id: string): Promise<Share> {
  const rec = await tx.get<{ items: string }>('shares', id);
  return rec ? (JSON.parse(rec.items) as Share) : { live: {}, gone: {} };
}

/** 받는 친구가 바뀌었는지 비교만 하는 값. version은 설정을 바꾼 시각이라 그대로 주지 않는다. */
const tagOf = ({ salt, version, rev }: GrantRec) => createHash('sha256').update(`${salt}:${version}:${rev}`).digest('hex').slice(0, 32);

/** 친구 한 명에게서 다른 한 명에게로 가는 공유. */
export class SharingService {
  constructor(
    private readonly db: Db,
    private readonly now: () => number = Date.now,
  ) {}

  grants(uid: string): Promise<Grant[]> {
    return this.db.read(async (tx) => {
      await own(tx, uid);
      return (await tx.find<GrantRec>('grants', ['owner', '==', uid])).map((g) => view(g.data));
    });
  }

  saveGrant(uid: string, other: string, { base, salt, settings }: z.infer<typeof grantSchema>): Promise<Grant> {
    return this.db.run(async (tx) => {
      const id = grantId(uid, other);
      const old = await this.granted(tx, uid, other);
      if ((old?.version ?? 0) !== base || (old && old.salt !== salt)) throw new ApiError(409, 'grant_changed');
      const next: GrantRec = {
        owner: uid,
        friend: other,
        salt,
        version: Math.max((old?.version ?? 0) + 1, this.now()),
        rev: old?.rev ?? 0,
        settings: JSON.stringify(settings),
      };
      if (old) {
        const isNarrowed = narrowed(JSON.parse(old.settings) as Settings, settings);
        // 앱이 다시 올리기를 기다리지 않고 여기서 지워야 예전 내용이 남지 않는다.
        const share = await readShare(tx, id);
        const before = Object.keys(share.live).length;
        for (const [item, { t, of }] of Object.entries(share.live)) {
          if (!isNarrowed(item, of)) continue;
          delete share.live[item];
          share.gone[item] = { t: olderThan(t), at: this.now() };
        }
        if (Object.keys(share.live).length !== before) {
          next.rev++;
          tx.set('shares', id, { items: JSON.stringify(share) });
        }
      }
      tx.set('grants', id, next);
      return view(next);
    });
  }

  /** 서버에 있는 일정의 ID, 시각, 내용 해시와 삭제·공유 해제 기록. 앱은 이것과 비교해 바뀐 것만 올린다. */
  items(uid: string, other: string): Promise<{ version: number; rev: number; items: { id: string; time: number; hash: string }[]; gone: Record<string, number> }> {
    return this.db.read(async (tx) => {
      const grant = await this.granted(tx, uid, other);
      if (!grant) throw new ApiError(409, 'grant_changed');
      const { live, gone } = await readShare(tx, grantId(uid, other));
      const items = Object.entries(live).map(([id, { t, h }]) => ({ id, time: t, hash: h }));
      return { version: grant.version, rev: grant.rev, items, gone: Object.fromEntries(Object.entries(gone).map(([id, { t }]) => [id, t])) };
    });
  }

  upload(uid: string, other: string, { version, put, remove }: z.infer<typeof uploadSchema>): Promise<{ rev: number }> {
    return this.db.run(async (tx) => {
      const id = grantId(uid, other);
      const grant = await this.granted(tx, uid, other);
      if (!grant || grant.version !== version) throw new ApiError(409, 'grant_changed');
      const settings = JSON.parse(grant.settings) as Settings;
      const { live, gone } = await readShare(tx, id);
      let changed = false;
      for (const { id: item, time: t, gone: deleted } of remove) {
        const known = live[item];
        if (known && known.t <= t) {
          delete live[item];
          changed = true;
        }
        const until = deleted ? t : olderThan(t);
        if (!live[item] && (gone[item]?.t ?? -1) < until) {
          gone[item] = { t: until, at: this.now() };
          changed = true;
        }
      }
      for (const { id: item, of, time: t, hash, content } of put) {
        if (!allowed(settings, item, of, content)) throw new ApiError(400, 'not_shared');
        // 같은 시각이면 삭제가 이긴다. 되돌린 일정은 시각이 더 새롭다.
        if ((live[item]?.t ?? 0) > t || (gone[item]?.t ?? -1) >= t) continue;
        live[item] = { t, h: hash, ...(of && { of }), c: content };
        delete gone[item];
        changed = true;
      }
      if (!changed) return { rev: grant.rev };
      const oldest = this.now() - GONE_KEPT_MS;
      for (const [item, { at }] of Object.entries(gone)) if (at < oldest) delete gone[item];
      const items = JSON.stringify({ live, gone });
      if (Buffer.byteLength(items) > MAX_SHARE_BYTES) throw new ApiError(409, 'share_full');
      tx.set('shares', id, { items });
      const next: GrantRec = { ...grant, rev: grant.rev + 1 };
      tx.set('grants', id, next);
      return { rev: next.rev };
    });
  }

  /** 나에게 공유하는 친구들. 무엇을 어떻게 공유하는지는 알려 주지 않는다. */
  received(uid: string): Promise<(Person & { tag: string })[]> {
    return this.db.read(async (tx) => {
      await own(tx, uid);
      const grants = (await tx.find<GrantRec>('grants', ['friend', '==', uid])).map((g) => g.data);
      const active = grants.filter(({ settings }) => sharesAny(JSON.parse(settings) as Settings));
      const owners = await people(tx, active.map((g) => g.owner));
      return active.flatMap((grant, i) => (owners[i] ? [{ ...owners[i], tag: tagOf(grant) }] : []));
    });
  }

  /** 친구가 나에게 공유한 일정. 변경 시각, 내용 해시, 삭제 기록은 보내지 않는다. */
  receivedItems(uid: string, other: string): Promise<{ tag: string; items: ({ id: string } & Content)[] }> {
    return this.db.read(async (tx) => {
      const grant = await this.granted(tx, uid, other, grantId(other, uid));
      if (!grant) return { tag: '', items: [] };
      const { live } = await readShare(tx, grantId(other, uid));
      return { tag: tagOf(grant), items: Object.entries(live).map(([id, { c }]) => ({ id, ...c })) };
    });
  }

  /** 친구일 때만 공유 설정을 다룬다. 차단하면 친구가 아니게 된다. */
  private async granted(tx: Tx, uid: string, other: string, id = grantId(uid, other)): Promise<GrantRec | undefined> {
    await own(tx, uid);
    const link = await tx.get<LinkRec>('links', linkId(uid, other));
    if (link?.status !== 'accepted') throw new ApiError(404, 'not_friends');
    return tx.get<GrantRec>('grants', id);
  }
}

const sharesAny = ({ categories, included }: Settings) => categories.length > 0 || Object.keys(included).length > 0;

const isNarrower = (from: Rule, to: Rule) =>
  from.level === 'detail' &&
  (to.level === 'busy' || (from.location && !to.location) || (from.memo && !to.memo) || (from.url && !to.url));

/** 일정에 적용되는 규칙. 자기 설정, 갈라져 나온 반복 일정의 설정(가까운 것부터), 분류 차례로 찾는다. */
function ruleOf(settings: Settings, item: string, of: string[] = []): { rule: Rule; listed: boolean } | undefined {
  for (const id of [item, ...of]) {
    if (settings.hidden.includes(id)) return undefined;
    const rule = settings.included[id];
    if (rule) return { rule, listed: true };
  }
  return settings.categories.length > 0 ? { rule: settings.rule, listed: false } : undefined;
}

/** 새 설정에서 지워야 하는 일정을 고르는 함수. 어떤 일정이 어느 분류인지 서버는 모르므로 분류를 빼면 모두 지운다. */
function narrowed(from: Settings, to: Settings): (item: string, of?: string[]) => boolean {
  const all = from.categories.some((c) => !to.categories.includes(c)) || isNarrower(from.rule, to.rule);
  return (item, of) => {
    const [before, after] = [ruleOf(from, item, of), ruleOf(to, item, of)];
    return all || !before || !after || (before.listed && !after.listed) || isNarrower(before.rule, after.rule);
  };
}

/** 앱의 실수로 가린 항목이 와도 저장하지 않는다. */
function allowed(settings: Settings, item: string, of: string[] | undefined, content: Content): boolean {
  const rule = ruleOf(settings, item, of)?.rule;
  if (!rule) return false;
  const detail = rule.level === 'detail';
  return (
    (detail || content.title === undefined) &&
    (['location', 'memo', 'url'] as const).every((f) => content[f] === undefined || (detail && rule[f]))
  );
}
