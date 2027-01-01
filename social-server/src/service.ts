import { createHash, randomBytes, randomInt } from 'node:crypto';
import type { Identity } from './credentials.js';
import type { Db, Tx } from './db.js';
import { ApiError } from './errors.js';

const HOUR_MS = 3600_000;
const DAY_MS = 24 * HOUR_MS;
export const SESSION_TTL_MS = 90 * DAY_MS;
const SESSION_RENEW_BELOW_MS = 60 * DAY_MS;
export const MAX_FRIENDS = 200;
export const MAX_PENDING = 100;
export const MAX_BLOCKS = 500;
export const INVITE_TTL_MS = 7 * DAY_MS;
const LIMITS = {
  request: { max: 20, windowMs: HOUR_MS },
  code: { max: 10, windowMs: DAY_MS },
  invite: { max: 30, windowMs: HOUR_MS },
} as const;

interface ProfileRec {
  nickname: string | null;
  code: string | null;
  /** 로그인 수단 → identities 문서 ID. */
  identities: Partial<Record<Identity['provider'], string>>;
  createdAtMs: number;
}
interface SessionRec {
  uid: string;
  expiresAtMs: number;
  /** Firestore TTL 정책이 지우는 기준. */
  expireAt: Date;
}
export interface LinkRec {
  members: [string, string];
  status: 'pending' | 'accepted';
  from: string;
  sinceMs: number;
}
interface InviteRec {
  uid: string;
  /** 만든 때의 친구 코드. 코드를 새로 만들면 이 초대도 쓸 수 없다. */
  code: string;
  expiresAtMs: number;
  /** Firestore TTL 정책이 지우는 기준. */
  expireAt: Date;
}
interface BlockRec {
  from: string;
  to: string;
}
type LimitRec = Partial<Record<keyof typeof LIMITS, { count: number; resetAtMs: number }>>;

export interface Me {
  uid: string;
  nickname: string | null;
  friendCode: string | null;
  providers: string[];
}
export interface Person {
  uid: string;
  nickname: string;
}
export interface Friends {
  friends: Person[];
  incoming: Person[];
  outgoing: Person[];
}

const sha256 = (value: string) => createHash('sha256').update(value).digest('hex');
export const linkId = (a: string, b: string) => [a, b].sort().join('_');
const blockId = (from: string, to: string) => `${from}_${to}`;
export const grantId = (owner: string, friend: string) => `${owner}_${friend}`;
const session = (uid: string, now: number): SessionRec => ({
  uid,
  expiresAtMs: now + SESSION_TTL_MS,
  expireAt: new Date(now + SESSION_TTL_MS),
});

/** 헷갈리는 0·O·1·I를 뺀 32자. 10자리면 50비트라 횟수 제한 안에서 추측할 수 없다. */
const CODE_ALPHABET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
const newCode = () => Array.from({ length: 10 }, () => CODE_ALPHABET[randomInt(CODE_ALPHABET.length)]).join('');

const HIDDEN = /[\p{Cc}\p{Cs}\p{Zl}\p{Zp}\u115F\u1160\u200B\u200E\u200F\u202A-\u202E\u2060-\u2069\u3164\uFEFF\uFFA0]/u;

/** 화면에 안 보이거나 글자 방향을 바꾸는 문자를 막아 빈 이름과 사칭을 줄인다. */
export function cleanNickname(raw: string): string {
  const name = raw.normalize('NFC').trim().replace(/ +/g, ' ');
  if (HIDDEN.test(name) || !/[\p{L}\p{N}\p{P}\p{S}]/u.test(name) || [...name].length > 50) {
    throw new ApiError(400, 'invalid_nickname');
  }
  return name;
}

export class SocialService {
  constructor(
    private readonly db: Db,
    private readonly now: () => number = Date.now,
  ) {}

  /** existingOnly는 탈퇴하는 앱이 쓴다. 친구 기능을 쓴 적 없는 사용자를 새로 만들지 않는다. */
  async signIn(identity: Identity, existingOnly = false): Promise<{ token: string; expiresAtMs: number; me: Me }> {
    const token = randomBytes(32).toString('base64url');
    const key = sha256(`${identity.provider}:${identity.subject}`);
    return this.db.run(async (tx) => {
      const now = this.now();
      const known = await tx.get<{ uid: string }>('identities', key);
      const uid = known?.uid ?? randomBytes(16).toString('hex');
      let profile = known && (await tx.get<ProfileRec>('profiles', uid));
      if (!profile) {
        if (existingOnly) throw new ApiError(404, 'account_not_found');
        profile = { nickname: null, code: null, identities: { [identity.provider]: key }, createdAtMs: now };
        tx.set('identities', key, { uid });
        tx.set('profiles', uid, profile);
      }
      const rec = session(uid, now);
      tx.set('sessions', sha256(token), rec);
      return { token, expiresAtMs: rec.expiresAtMs, me: view(uid, profile) };
    });
  }

  /** 세션의 사용자 ID. 자주 쓰는 세션은 만료를 미룬다. */
  async authenticate(token: string): Promise<string> {
    const id = sha256(token);
    const rec = await this.db.read((tx) => tx.get<SessionRec>('sessions', id));
    if (!rec || rec.expiresAtMs <= this.now()) throw new ApiError(401, 'unauthorized');
    if (rec.expiresAtMs - this.now() < SESSION_RENEW_BELOW_MS) {
      await this.db.run(async (tx) => {
        // 그사이 로그아웃한 세션을 되살리지 않는다.
        if (await tx.get('sessions', id)) tx.set('sessions', id, session(rec.uid, this.now()));
      });
    }
    return rec.uid;
  }

  signOut(token: string): Promise<void> {
    return this.db.run(async (tx) => tx.delete('sessions', sha256(token)));
  }

  me(uid: string): Promise<Me> {
    return this.db.read(async (tx) => view(uid, await own(tx, uid)));
  }

  /** 이미 로그인한 사용자가 두 번째 로그인 수단까지 확인했을 때만 부른다. */
  linkIdentity(uid: string, identity: Identity): Promise<Me> {
    const key = sha256(`${identity.provider}:${identity.subject}`);
    return this.db.run(async (tx) => {
      const profile = await own(tx, uid);
      const known = await tx.get<{ uid: string }>('identities', key);
      if (known?.uid === uid) return view(uid, profile);
      if (known) throw new ApiError(409, 'identity_in_use');
      if (profile.identities[identity.provider]) throw new ApiError(409, 'provider_already_linked');
      profile.identities[identity.provider] = key;
      tx.set('identities', key, { uid });
      tx.set('profiles', uid, profile);
      return view(uid, profile);
    });
  }

  setNickname(uid: string, raw: string): Promise<Me> {
    const nickname = cleanNickname(raw);
    return this.db.run(async (tx) => {
      const profile = await own(tx, uid);
      const code = profile.code ?? (await freeCode(tx));
      if (!profile.code) tx.set('codes', code, { uid });
      const next = { ...profile, nickname, code };
      tx.set('profiles', uid, next);
      return view(uid, next);
    });
  }

  async renewCode(uid: string): Promise<Me> {
    await this.hit(uid, 'code');
    return this.db.run(async (tx) => {
      const profile = await named(tx, uid);
      const code = await freeCode(tx);
      if (profile.code) tx.delete('codes', profile.code);
      tx.set('codes', code, { uid });
      const next = { ...profile, code };
      tx.set('profiles', uid, next);
      return view(uid, next);
    });
  }

  async requestFriend(uid: string, rawCode: string): Promise<{ status: LinkRec['status']; person: Person }> {
    // 틀린 코드도 횟수에 넣어야 하므로 요청과 다른 거래로 센다.
    await this.hit(uid, 'request');
    const code = rawCode.toUpperCase().replace(/[\s-]/g, '');
    return this.db.run(async (tx) => {
      await named(tx, uid);
      const missing = new ApiError(404, 'code_not_found');
      const owner = /^[2-9A-Z]{10}$/.test(code) ? await tx.get<{ uid: string }>('codes', code) : undefined;
      if (!owner) throw missing;
      const other = owner.uid;
      if (other === uid) throw new ApiError(400, 'own_code');
      const { person } = await reachable(tx, uid, other, missing);

      const id = linkId(uid, other);
      const link = await tx.get<LinkRec>('links', id);
      if (link && (link.status === 'accepted' || link.from === uid)) return { status: link.status, person };
      const mine = await links(tx, uid);
      const theirs = await links(tx, other);
      if (link) {
        // 상대가 먼저 보낸 요청이 있으면 서로 원한 것이다.
        this.accept(tx, id, link, mine, theirs);
        return { status: 'accepted', person };
      }
      checkRoom(mine, theirs);
      if (mine.filter((l) => l.status === 'pending' && l.from === uid).length >= MAX_PENDING) {
        throw new ApiError(409, 'too_many_requests_pending');
      }
      if (theirs.filter((l) => l.status === 'pending' && l.from !== other).length >= MAX_PENDING) {
        throw new ApiError(409, 'friend_unavailable');
      }
      const created: LinkRec = { members: [uid, other], status: 'pending', from: uid, sinceMs: this.now() };
      tx.set('links', id, created);
      return { status: 'pending', person };
    });
  }

  /** 받은 사람이 누르면 바로 친구가 되는 초대. 기한 안에는 여러 사람이 쓸 수 있다. */
  async createInvite(uid: string): Promise<{ token: string; expiresAtMs: number }> {
    await this.hit(uid, 'invite');
    const token = randomBytes(16).toString('base64url');
    return this.db.run(async (tx) => {
      const { code } = await named(tx, uid);
      const expiresAtMs = this.now() + INVITE_TTL_MS;
      const rec: InviteRec = { uid, code: code!, expiresAtMs, expireAt: new Date(expiresAtMs) };
      tx.set('invites', sha256(token), rec);
      return { token, expiresAtMs };
    });
  }

  /** 초대한 사람은 초대를 보낼 때 이미 동의했으므로 수락을 기다리지 않는다. */
  async acceptInvite(uid: string, token: string): Promise<Person> {
    await this.hit(uid, 'request');
    return this.db.run(async (tx) => {
      await named(tx, uid);
      const missing = new ApiError(404, 'invite_not_found');
      const invite = await tx.get<InviteRec>('invites', sha256(token));
      if (!invite || invite.expiresAtMs <= this.now()) throw missing;
      const other = invite.uid;
      if (other === uid) throw new ApiError(400, 'own_invite');
      const { person, code } = await reachable(tx, uid, other, missing);
      if (code !== invite.code) throw missing;
      const id = linkId(uid, other);
      const link = await tx.get<LinkRec>('links', id);
      if (link?.status === 'accepted') return person;
      const base: LinkRec = link ?? { members: [uid, other], status: 'pending', from: other, sinceMs: this.now() };
      this.accept(tx, id, base, await links(tx, uid), await links(tx, other));
      return person;
    });
  }

  acceptRequest(uid: string, other: string): Promise<void> {
    return this.db.run(async (tx) => {
      await named(tx, uid);
      const id = linkId(uid, other);
      const link = await tx.get<LinkRec>('links', id);
      if (link?.status === 'accepted') return;
      if (!link || link.from !== other) throw new ApiError(404, 'request_not_found');
      this.accept(tx, id, link, await links(tx, uid), await links(tx, other));
    });
  }

  /** 받은 요청의 거절과 보낸 요청의 취소. */
  removeRequest(uid: string, other: string): Promise<void> {
    return this.removeLink(uid, other, 'pending');
  }

  removeFriend(uid: string, other: string): Promise<void> {
    return this.removeLink(uid, other, 'accepted');
  }

  friends(uid: string): Promise<Friends> {
    return this.db.read(async (tx) => {
      await own(tx, uid);
      const result: Friends = { friends: [], incoming: [], outgoing: [] };
      const all = await links(tx, uid);
      const others = all.map((l) => (l.members[0] === uid ? l.members[1] : l.members[0]));
      const found = await people(tx, others);
      all.forEach((link, i) => {
        const person = found[i];
        if (!person) return;
        const list = link.status === 'accepted' ? result.friends : link.from === uid ? result.outgoing : result.incoming;
        list.push(person);
      });
      for (const list of Object.values(result)) byName(list);
      return result;
    });
  }

  block(uid: string, other: string): Promise<void> {
    if (uid === other) throw new ApiError(400, 'own_account');
    return this.db.run(async (tx) => {
      await own(tx, uid);
      if (!(await tx.get('profiles', other))) throw new ApiError(404, 'user_not_found');
      const blocks = await tx.find<BlockRec>('blocks', ['from', '==', uid]);
      if (blocks.length >= MAX_BLOCKS && !blocks.some((b) => b.data.to === other)) throw new ApiError(409, 'too_many_blocks');
      const rec: BlockRec = { from: uid, to: other };
      tx.set('blocks', blockId(uid, other), rec);
      tx.delete('links', linkId(uid, other));
      dropSharing(tx, uid, other);
    });
  }

  unblock(uid: string, other: string): Promise<void> {
    return this.db.run(async (tx) => {
      await own(tx, uid);
      tx.delete('blocks', blockId(uid, other));
    });
  }

  blocked(uid: string): Promise<Person[]> {
    return this.db.read(async (tx) => {
      await own(tx, uid);
      const blocks = await tx.find<BlockRec>('blocks', ['from', '==', uid]);
      const found = await people(tx, blocks.map((b) => b.data.to));
      return byName(found.filter((p) => p !== undefined));
    });
  }

  /** 이 사용자를 가리키는 문서를 한 거래로 모두 지운다. */
  deleteAccount(uid: string): Promise<void> {
    return this.db.run(async (tx) => {
      const profile = await own(tx, uid);
      const sessions = await tx.find('sessions', ['uid', '==', uid]);
      const friendLinks = await tx.find<LinkRec>('links', ['members', 'array-contains', uid]);
      const blocks = [...(await tx.find('blocks', ['from', '==', uid])), ...(await tx.find('blocks', ['to', '==', uid]))];
      const invites = await tx.find('invites', ['uid', '==', uid]);
      for (const s of sessions) tx.delete('sessions', s.id);
      for (const i of invites) tx.delete('invites', i.id);
      for (const l of friendLinks) {
        tx.delete('links', l.id);
        dropSharing(tx, ...l.data.members);
      }
      for (const b of blocks) tx.delete('blocks', b.id);
      for (const key of Object.values(profile.identities)) tx.delete('identities', key);
      if (profile.code) tx.delete('codes', profile.code);
      tx.delete('limits', uid);
      tx.delete('profiles', uid);
    });
  }

  private accept(tx: Tx, id: string, link: LinkRec, mine: LinkRec[], theirs: LinkRec[]): void {
    checkRoom(mine, theirs);
    const next: LinkRec = { ...link, status: 'accepted', sinceMs: this.now() };
    tx.set('links', id, next);
  }

  private removeLink(uid: string, other: string, status: LinkRec['status']): Promise<void> {
    return this.db.run(async (tx) => {
      await own(tx, uid);
      const id = linkId(uid, other);
      const link = await tx.get<LinkRec>('links', id);
      if (link?.status !== status) return;
      tx.delete('links', id);
      dropSharing(tx, uid, other);
    });
  }

  private hit(uid: string, kind: keyof typeof LIMITS): Promise<void> {
    return this.db.run(async (tx) => {
      await named(tx, uid);
      const now = this.now();
      const all = (await tx.get<LimitRec>('limits', uid)) ?? {};
      const window = all[kind];
      const open = window && window.resetAtMs > now ? window : { count: 0, resetAtMs: now + LIMITS[kind].windowMs };
      if (open.count >= LIMITS[kind].max) throw new ApiError(429, 'too_many_requests');
      tx.set('limits', uid, { ...all, [kind]: { ...open, count: open.count + 1 } });
    });
  }
}

const view = (uid: string, p: ProfileRec): Me => ({
  uid,
  nickname: p.nickname,
  friendCode: p.code,
  providers: Object.keys(p.identities).sort(),
});

/** 탈퇴와 겹친 요청이 지운 자료를 다시 만들지 않도록 모든 거래가 먼저 확인한다. */
export async function own(tx: Tx, uid: string): Promise<ProfileRec> {
  const profile = await tx.get<ProfileRec>('profiles', uid);
  if (!profile) throw new ApiError(401, 'unauthorized');
  return profile;
}

async function named(tx: Tx, uid: string): Promise<ProfileRec> {
  const profile = await own(tx, uid);
  if (!profile.nickname) throw new ApiError(403, 'profile_required');
  return profile;
}

/** 친구로 추가할 상대. 차단당한 사람에게는 없는 코드나 초대와 똑같이 답한다. */
async function reachable(tx: Tx, uid: string, other: string, missing: ApiError): Promise<{ person: Person; code: string | null }> {
  if (await tx.get('blocks', blockId(uid, other))) throw new ApiError(409, 'blocked_by_you');
  if (await tx.get('blocks', blockId(other, uid))) throw missing;
  const target = await tx.get<ProfileRec>('profiles', other);
  if (!target?.nickname) throw missing;
  return { person: { uid: other, nickname: target.nickname }, code: target.code };
}

/** 친구 관계가 끝나면 양쪽이 공유한 것을 같은 거래에서 지운다. */
function dropSharing(tx: Tx, a: string, b: string): void {
  for (const id of [grantId(a, b), grantId(b, a)]) {
    tx.delete('grants', id);
    tx.delete('shares', id);
  }
}

async function freeCode(tx: Tx): Promise<string> {
  let code = newCode();
  while (await tx.get('codes', code)) code = newCode();
  return code;
}

const links = async (tx: Tx, uid: string): Promise<LinkRec[]> =>
  (await tx.find<LinkRec>('links', ['members', 'array-contains', uid])).map((l) => l.data);

function checkRoom(mine: LinkRec[], theirs: LinkRec[]): void {
  const full = (all: LinkRec[]) => all.filter((l) => l.status === 'accepted').length >= MAX_FRIENDS;
  if (full(mine)) throw new ApiError(409, 'too_many_friends');
  if (full(theirs)) throw new ApiError(409, 'friend_unavailable');
}

export const people = (tx: Tx, uids: string[]): Promise<(Person | undefined)[]> =>
  Promise.all(
    uids.map(async (uid) => {
      const nickname = (await tx.get<ProfileRec>('profiles', uid))?.nickname;
      return nickname ? { uid, nickname } : undefined;
    }),
  );

const byName = (list: Person[]) => list.sort((a, b) => a.nickname.localeCompare(b.nickname, 'ko') || (a.uid < b.uid ? -1 : 1));
