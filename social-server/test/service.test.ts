import { Firestore } from '@google-cloud/firestore';
import { beforeEach, describe, expect, it } from 'vitest';
import { FirestoreDb, MemoryDb, type Db } from '../src/db.js';
import { cleanNickname, INVITE_TTL_MS, MAX_FRIENDS, MAX_PENDING, SESSION_TTL_MS, SocialService, type Me } from '../src/service.js';

/** CI는 Firestore 에뮬레이터에서도 같은 테스트를 돌려 거래와 조회가 실제로 같은지 확인한다. */
const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const firestore = emulator ? new Firestore({ projectId: 'demo-daily' }) : undefined;

let db: Db;
let now: number;
let service: SocialService;
let paths: () => Promise<string[]>;

beforeEach(async () => {
  now = Date.UTC(2026, 11, 28);
  if (firestore) {
    await fetch(`http://${emulator}/emulator/v1/projects/demo-daily/databases/(default)/documents`, { method: 'DELETE' });
    db = new FirestoreDb(firestore);
    paths = async () => {
      const found = await Promise.all((await firestore.listCollections()).map((c) => c.get()));
      return found.flatMap((c) => c.docs.map((d) => `${d.ref.path.replace('social_', '')} ${JSON.stringify(d.data())}`));
    };
  } else {
    const memory = new MemoryDb();
    db = memory;
    paths = async () => [...memory.docs].map(([path, doc]) => `${path} ${JSON.stringify(doc)}`);
  }
  service = new SocialService(db, () => now);
});

const google = (subject: string) => ({ provider: 'google' as const, subject });
const apple = (subject: string) => ({ provider: 'apple' as const, subject });
async function join(name: string): Promise<Me & { friendCode: string; token: string }> {
  const { token, me } = await service.signIn(google(name));
  return { ...((await service.setNickname(me.uid, name)) as Me & { friendCode: string }), token };
}
const names = async (uid: string) => {
  const all = await service.friends(uid);
  return Object.fromEntries(Object.entries(all).map(([k, v]) => [k, v.map((p: { nickname: string }) => p.nickname)]));
};
const none = { friends: [], incoming: [], outgoing: [] };
const link = (members: [string, string], status: string, from: string) => ({ members, status, from, sinceMs: now });

describe('로그인과 프로필', () => {
  it('같은 계정은 같은 사용자, 동시에 처음 로그인해도 한 명이다', async () => {
    const all = await Promise.all([1, 2, 3].map(() => service.signIn(google('a'))));
    expect(new Set(all.map((s) => s.me.uid)).size).toBe(1);
    expect((await service.signIn(apple('a'))).me.uid).not.toBe(all[0]!.me.uid);
  });

  it('있는 사용자만 찾는 로그인은 새 사용자를 만들지 않는다', async () => {
    await expect(service.signIn(google('a'), true)).rejects.toMatchObject({ status: 404, code: 'account_not_found' });
    expect(await paths()).toEqual([]);
    const { me } = await service.signIn(google('a'));
    expect((await service.signIn(google('a'), true)).me.uid).toBe(me.uid);
  });

  it('세션은 만료되고, 쓰는 동안 연장되고, 로그아웃하면 끝난다', async () => {
    const { token, me } = await service.signIn(google('a'));
    now += SESSION_TTL_MS - 1000;
    expect(await service.authenticate(token)).toBe(me.uid);
    now += SESSION_TTL_MS - 1000;
    expect(await service.authenticate(token)).toBe(me.uid);
    now += SESSION_TTL_MS;
    await expect(service.authenticate(token)).rejects.toMatchObject({ status: 401 });
    const again = await service.signIn(google('a'));
    await service.signOut(again.token);
    await expect(service.authenticate(again.token)).rejects.toMatchObject({ status: 401 });
  });

  it('저장한 자료에 세션 토큰과 로그인 계정 원문이 없다', async () => {
    const { token } = await service.signIn(google('raw-subject'));
    const stored = (await paths()).join('\n');
    expect(stored).not.toContain(token);
    expect(stored).not.toContain('raw-subject');
  });

  it('두 번째 로그인 수단을 연결하고, 다른 사용자의 것은 거절한다', async () => {
    const a = await join('a');
    expect((await service.linkIdentity(a.uid, apple('x'))).providers).toEqual(['apple', 'google']);
    expect((await service.signIn(apple('x'))).me.uid).toBe(a.uid);
    const b = await join('b');
    await expect(service.linkIdentity(b.uid, apple('x'))).rejects.toMatchObject({ code: 'identity_in_use' });
    await expect(service.linkIdentity(a.uid, google('other'))).rejects.toMatchObject({ code: 'provider_already_linked' });
  });

  it('닉네임을 바꿔도 코드는 그대로이고, 새로 만들면 옛 코드는 쓸 수 없다', async () => {
    const a = await join('a');
    const b = await join('b');
    expect((await service.setNickname(a.uid, '새 이름')).friendCode).toBe(a.friendCode);
    const renewed = await service.renewCode(a.uid);
    expect(renewed.friendCode).not.toBe(a.friendCode);
    await expect(service.requestFriend(b.uid, a.friendCode)).rejects.toMatchObject({ code: 'code_not_found' });
    expect((await service.requestFriend(b.uid, renewed.friendCode!)).status).toBe('pending');
  });

  it('보이지 않거나 방향을 바꾸는 닉네임을 거절한다', () => {
    expect(cleanNickname('  민지   👩‍💻 ')).toBe('민지 👩‍💻');
    for (const bad of ['', '   ', '\u3164', 'a\u202Eb', 'a\nb', '\u200D', '\uD800', '가'.repeat(51)]) {
      expect(() => cleanNickname(bad), JSON.stringify(bad)).toThrow('invalid_nickname');
    }
  });
});

describe('친구', () => {
  it('요청, 수락, 삭제', async () => {
    const [a, b] = [await join('a'), await join('b')];
    const typed = `${b.friendCode.slice(0, 5)}-${b.friendCode.slice(5)}`.toLowerCase();
    expect(await service.requestFriend(a.uid, typed)).toEqual({ status: 'pending', person: { uid: b.uid, nickname: 'b' } });
    expect((await service.requestFriend(a.uid, b.friendCode)).status).toBe('pending');
    expect(await names(a.uid)).toEqual({ ...none, outgoing: ['b'] });
    expect(await names(b.uid)).toEqual({ ...none, incoming: ['a'] });
    await expect(service.acceptRequest(a.uid, b.uid)).rejects.toMatchObject({ code: 'request_not_found' });
    await service.acceptRequest(b.uid, a.uid);
    await service.acceptRequest(b.uid, a.uid);
    await service.removeRequest(a.uid, b.uid);
    expect(await names(a.uid)).toEqual({ ...none, friends: ['b'] });
    await service.removeFriend(a.uid, b.uid);
    expect(await names(b.uid)).toEqual(none);
  });

  it('거절하고, 대기 중인 요청은 친구 삭제로 지워지지 않는다', async () => {
    const [a, b] = [await join('a'), await join('b')];
    await service.requestFriend(a.uid, b.friendCode);
    await service.removeFriend(b.uid, a.uid);
    expect((await names(b.uid)).incoming).toEqual(['a']);
    await service.removeRequest(b.uid, a.uid);
    expect(await names(a.uid)).toEqual(none);
  });

  it('서로 동시에 요청하면 친구가 된다', async () => {
    const [a, b] = [await join('a'), await join('b')];
    await Promise.all([service.requestFriend(a.uid, b.friendCode), service.requestFriend(b.uid, a.friendCode)]);
    expect((await names(a.uid)).friends).toEqual(['b']);
    expect((await names(b.uid)).friends).toEqual(['a']);
  });

  it('닉네임이 없거나 자기 코드이거나 틀린 코드면 거절한다', async () => {
    const a = await join('a');
    const { me } = await service.signIn(google('new'));
    await expect(service.requestFriend(me.uid, a.friendCode)).rejects.toMatchObject({ code: 'profile_required' });
    await expect(service.requestFriend(a.uid, a.friendCode)).rejects.toMatchObject({ code: 'own_code' });
    await expect(service.requestFriend(a.uid, 'a/../b')).rejects.toMatchObject({ code: 'code_not_found' });
  });

  it('틀린 코드도 횟수에 들어가고 시간이 지나면 풀린다', async () => {
    const [a, b] = [await join('a'), await join('b')];
    for (let i = 0; i < 20; i++) await expect(service.requestFriend(a.uid, 'ZZZZZZZZZZ')).rejects.toMatchObject({ status: 404 });
    await expect(service.requestFriend(a.uid, b.friendCode)).rejects.toMatchObject({ status: 429 });
    now += 3600_000;
    expect((await service.requestFriend(a.uid, b.friendCode)).status).toBe('pending');
  });

  it('친구와 받은 요청의 상한을 넘기지 않는다', async () => {
    const [a, b, c] = [await join('a'), await join('b'), await join('c')];
    await service.requestFriend(c.uid, a.friendCode);
    await db.run(async (tx) => {
      for (let i = 0; i < MAX_FRIENDS; i++) tx.set('links', `f${i}`, link([a.uid, `f${i}`], 'accepted', a.uid));
      for (let i = 0; i < MAX_PENDING; i++) tx.set('links', `p${i}`, link([b.uid, `p${i}`], 'pending', `p${i}`));
    });
    await expect(service.acceptRequest(a.uid, c.uid)).rejects.toMatchObject({ code: 'too_many_friends' });
    await expect(service.requestFriend(b.uid, a.friendCode)).rejects.toMatchObject({ code: 'friend_unavailable' });
    await expect(service.requestFriend(c.uid, b.friendCode)).rejects.toMatchObject({ code: 'friend_unavailable' });
  });
});

describe('초대', () => {
  const missing = { status: 404, code: 'invite_not_found' };

  it('받은 사람이 쓰면 수락 없이 친구가 되고, 여러 명이 쓰거나 두 번 써도 된다', async () => {
    const [a, b, c] = [await join('a'), await join('b'), await join('c')];
    const { token } = await service.createInvite(a.uid);
    expect((await paths()).join()).not.toContain(token);
    await service.requestFriend(c.uid, a.friendCode);
    for (const uid of [b.uid, b.uid, c.uid]) expect(await service.acceptInvite(uid, token)).toEqual({ uid: a.uid, nickname: 'a' });
    expect(await names(a.uid)).toEqual({ ...none, friends: ['b', 'c'] });
    await expect(service.acceptInvite(a.uid, token)).rejects.toMatchObject({ code: 'own_invite' });
  });

  it('기한이 지났거나 친구 코드를 새로 만들었거나 탈퇴한 사람의 초대는 쓸 수 없다', async () => {
    const [a, b] = [await join('a'), await join('b')];
    const first = await service.createInvite(a.uid);
    now = first.expiresAtMs;
    await expect(service.acceptInvite(b.uid, first.token)).rejects.toMatchObject(missing);
    const second = await service.createInvite(a.uid);
    expect(second.expiresAtMs).toBe(now + INVITE_TTL_MS);
    await service.renewCode(a.uid);
    await expect(service.acceptInvite(b.uid, second.token)).rejects.toMatchObject(missing);
    const third = await service.createInvite(a.uid);
    await service.deleteAccount(a.uid);
    await expect(service.acceptInvite(b.uid, third.token)).rejects.toMatchObject(missing);
    expect((await paths()).filter((line) => line.includes(a.uid))).toEqual([]);
  });

  it('차단된 사람은 없는 초대와 같은 답을 받는다', async () => {
    const [a, b] = [await join('a'), await join('b')];
    const { token } = await service.createInvite(a.uid);
    await service.block(a.uid, b.uid);
    const asBlocked = await service.acceptInvite(b.uid, token).catch((e: unknown) => e);
    expect(asBlocked).toEqual(await service.acceptInvite(b.uid, 'x'.repeat(22)).catch((e: unknown) => e));
    const own = await service.createInvite(b.uid);
    await expect(service.acceptInvite(a.uid, own.token)).rejects.toMatchObject({ code: 'blocked_by_you' });
    expect(await names(a.uid)).toEqual(none);
  });
});

describe('차단과 탈퇴', () => {
  it('차단하면 관계가 사라지고, 차단된 쪽은 없는 코드와 같은 답을 받는다', async () => {
    const [a, b] = [await join('a'), await join('b')];
    await service.requestFriend(a.uid, b.friendCode);
    await service.acceptRequest(b.uid, a.uid);
    await service.block(b.uid, a.uid);
    expect(await names(a.uid)).toEqual(none);
    expect(await service.blocked(b.uid)).toEqual([{ uid: a.uid, nickname: 'a' }]);
    expect(await service.blocked(a.uid)).toEqual([]);
    const asBlocked = await service.requestFriend(a.uid, b.friendCode).catch((e: unknown) => e);
    const asUnknown = await service.requestFriend(a.uid, 'ZZZZZZZZZZ').catch((e: unknown) => e);
    expect(asBlocked).toEqual(asUnknown);
    await expect(service.requestFriend(b.uid, a.friendCode)).rejects.toMatchObject({ code: 'blocked_by_you' });
    await service.unblock(b.uid, a.uid);
    expect((await service.requestFriend(a.uid, b.friendCode)).status).toBe('pending');
  });

  it('차단이 요청·수락과 겹쳐도 관계가 남지 않는다', async () => {
    for (let i = 0; i < 5; i++) {
      const [a, b] = [await join(`a${i}`), await join(`b${i}`)];
      await service.requestFriend(a.uid, b.friendCode);
      await Promise.allSettled([
        service.acceptRequest(b.uid, a.uid),
        service.block(b.uid, a.uid),
        service.requestFriend(a.uid, b.friendCode),
      ]);
      expect(await names(a.uid)).toEqual(none);
    }
  });

  it('탈퇴하면 그 사용자의 자료가 하나도 남지 않고 다른 사용자는 그대로다', async () => {
    const [a, b, c, d] = [await join('a'), await join('b'), await join('c'), await join('d')];
    await service.linkIdentity(a.uid, apple('x'));
    await service.requestFriend(a.uid, b.friendCode);
    await service.acceptRequest(b.uid, a.uid);
    await service.requestFriend(b.uid, c.friendCode);
    await service.block(a.uid, c.uid);
    await service.block(d.uid, a.uid);
    // 겹친 요청이 지운 자료를 되살리지 않는다.
    await Promise.allSettled([
      service.deleteAccount(a.uid),
      service.setNickname(a.uid, 'again'),
      service.renewCode(a.uid),
      service.requestFriend(a.uid, d.friendCode),
    ]);
    const left = await paths();
    expect(left.filter((line) => line.includes(a.uid))).toEqual([]);
    expect(left.filter((line) => line.startsWith('identities/'))).toHaveLength(3);
    expect(left.filter((line) => line.startsWith('codes/'))).toHaveLength(3);
    await expect(service.authenticate(a.token)).rejects.toMatchObject({ status: 401 });
    await expect(service.me(a.uid)).rejects.toMatchObject({ status: 401 });
    expect(await names(b.uid)).toEqual({ ...none, outgoing: ['c'] });
    expect((await service.signIn(google('a'))).me).toMatchObject({ nickname: null, friendCode: null });
  });
});
