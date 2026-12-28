import { Firestore } from '@google-cloud/firestore';
import { beforeEach, expect, it } from 'vitest';
import { FirestoreDb, MemoryDb, type Db } from '../src/db.js';
import { SocialService } from '../src/service.js';
import { MAX_SHARE_BYTES, SharingService, type Grant } from '../src/sharing.js';

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const firestore = emulator ? new Firestore({ projectId: 'demo-daily' }) : undefined;

let db: Db;
let now: number;
let service: SocialService;
let sharing: SharingService;
let a: string;
let b: string;

const SALT = 'a'.repeat(64);
const [WORK, HOME] = ['c'.repeat(32), 'd'.repeat(32)];
const [ONE, TWO, THREE] = ['1'.repeat(32), '2'.repeat(32), '3'.repeat(32)];
const busy = { level: 'busy' as const, location: false, memo: false, url: false };
const detail = { level: 'detail' as const, location: true, memo: true, url: true };
const none = { categories: [] as string[], rule: busy as typeof busy | typeof detail, included: {}, hidden: [] as string[] };
const at = { startAt: '2026-12-28T00:00:00.000Z', endAt: '2026-12-28T01:00:00.000Z' };
/** 지금의 변경 시각(마이크로초). */
const changed = () => now * 1000;
const put = (id: string, time = changed(), content: object = { ...at, title: 'x' }) => ({ id, time, hash: 'f'.repeat(32), content: content as typeof at });

const save = (settings: object, base = 0) => sharing.saveGrant(a, b, { base, salt: SALT, settings: { ...none, ...settings } });
const upload = (grant: Grant, puts: ReturnType<typeof put>[], remove: { id: string; time: number; gone: boolean }[] = []) =>
  sharing.upload(a, b, { version: grant.version, put: puts, remove });
const stored = async () => (await sharing.items(a, b)).items.map((i) => i.id).sort();
const docs = (id: string) => db.read(async (tx) => [await tx.get('grants', id), await tx.get('shares', id)].filter((d) => d !== undefined).length);

beforeEach(async () => {
  now = Date.UTC(2026, 11, 28);
  if (firestore) {
    await fetch(`http://${emulator}/emulator/v1/projects/demo-daily/databases/(default)/documents`, { method: 'DELETE' });
    db = new FirestoreDb(firestore);
  } else {
    db = new MemoryDb();
  }
  service = new SocialService(db, () => now);
  sharing = new SharingService(db, () => now);
  const join = async (name: string) => service.setNickname((await service.signIn({ provider: 'google', subject: name })).me.uid, name);
  const [first, second] = [await join('a'), await join('b')];
  [a, b] = [first.uid, second.uid];
  await service.requestFriend(a, second.friendCode!);
  await service.acceptRequest(b, a);
});

it('친구에게만 공유하고, 처음에는 아무것도 없다', async () => {
  expect(await sharing.grants(a)).toEqual([]);
  await expect(sharing.items(a, b)).rejects.toMatchObject({ code: 'grant_changed' });
  await service.removeFriend(a, b);
  await expect(save({ categories: [WORK] })).rejects.toMatchObject({ status: 404, code: 'not_friends' });
});

it('다른 기기가 먼저 바꾼 설정을 덮지 않고, 예전 설정으로 올린 일정을 거절한다', async () => {
  const first = await save({ categories: [WORK] });
  const second = await save({ categories: [WORK, HOME] }, first.version);
  expect(second.version).toBeGreaterThan(first.version);
  await expect(save({}, first.version)).rejects.toMatchObject({ code: 'grant_changed' });
  await expect(sharing.saveGrant(a, b, { base: second.version, salt: 'b'.repeat(64), settings: none })).rejects.toMatchObject({ code: 'grant_changed' });
  await expect(upload(first, [])).rejects.toMatchObject({ code: 'grant_changed' });
  expect((await sharing.grants(a))[0]).toEqual(second);
});

it('범위를 줄이면 그 자리에서 지우고, 넓히면 그대로 둔다', async () => {
  let grant = await save({ categories: [WORK], rule: detail });
  const fill = () => upload(grant, [put(ONE), put(TWO)]);
  await fill();
  const change = async (settings: object) => {
    grant = await save(settings, grant.version);
    return stored();
  };
  expect(await change({ categories: [WORK, HOME], rule: detail })).toEqual([ONE, TWO]);
  expect(await change({ categories: [WORK, HOME], rule: detail, included: { [ONE]: detail } })).toEqual([ONE, TWO]);
  expect(await change({ categories: [WORK, HOME], rule: detail, included: { [ONE]: busy } })).toEqual([TWO]);
  expect(await change({ categories: [WORK, HOME], rule: detail, hidden: [TWO] })).toEqual([]);
  expect(await change({ categories: [WORK, HOME], rule: detail })).toEqual([]);
  await fill();
  expect(await change({ categories: [WORK], rule: detail })).toEqual([]);
  await fill();
  expect(await change({ categories: [WORK], rule: { ...detail, memo: false } })).toEqual([]);
  await fill();
  expect(await change({ categories: [WORK], rule: busy })).toEqual([]);
});

it('하나씩 공유한 일정은 자기 규칙을 따르고, 해제하면 지운다', async () => {
  let grant = await save({ included: { [ONE]: detail } });
  await upload(grant, [put(ONE, changed(), { ...at, title: 'x', memo: 'm' })]);
  await expect(upload(grant, [put(TWO, changed(), at)])).rejects.toMatchObject({ code: 'not_shared' });
  grant = await save({}, grant.version);
  expect(await stored()).toEqual([]);
});

it('반복 일정에서 갈라진 일정은 그 반복 일정의 규칙을 따른다', async () => {
  const child = (content: object) => ({ ...put(TWO, changed(), content), of: [THREE, ONE] });
  let grant = await save({ categories: [WORK], included: { [ONE]: detail } });
  await upload(grant, [put(ONE), child({ ...at, title: 'x' })]);
  grant = await save({ categories: [WORK], hidden: [ONE] }, grant.version);
  expect(await stored()).toEqual([]);
  await expect(upload(grant, [child(at)])).rejects.toMatchObject({ code: 'not_shared' });
  // 갈라진 일정 하나만 따로 좁혀도 바로 지운다.
  grant = await save({ categories: [WORK], included: { [ONE]: detail } }, grant.version);
  await upload(grant, [put(ONE), child({ ...at, title: 'x' })]);
  await save({ categories: [WORK], included: { [ONE]: detail, [TWO]: busy } }, grant.version);
  expect(await stored()).toEqual([ONE]);
});

it('분류로 공유한 반복 일정을 숨기면 갈라진 일정도 그 자리에서 지운다', async () => {
  const grant = await save({ categories: [WORK], rule: detail });
  await upload(grant, [put(ONE), { ...put(TWO), of: [ONE] }, { ...put(THREE), of: [TWO, ONE] }]);
  await save({ categories: [WORK], rule: detail, hidden: [ONE] }, grant.version);
  expect(await stored()).toEqual([]);
});

it('가려야 하는 항목과 숨긴 일정을 저장하지 않는다', async () => {
  const grant = await save({ categories: [WORK], rule: { ...detail, memo: false }, included: { [TWO]: busy }, hidden: [THREE] });
  await upload(grant, [put(ONE, changed(), { ...at, title: 'x', location: 'l' }), put(TWO, changed(), at)]);
  for (const bad of [put(ONE, changed(), { ...at, memo: 'm' }), put(TWO), put(THREE, changed(), at)]) {
    await expect(upload(grant, [bad])).rejects.toMatchObject({ code: 'not_shared' });
  }
});

it('오래된 기기는 새 내용을 덮지 못하고, 지운 일정을 되살리지 못한다', async () => {
  const grant = await save({ categories: [WORK], rule: detail });
  await upload(grant, [put(ONE, changed() - 10), put(TWO, changed() - 10)]);
  const { rev } = (await sharing.grants(a))[0]!;
  expect(await upload(grant, [put(ONE, changed() - 20)], [{ id: TWO, time: changed() - 20, gone: true }])).toEqual({ rev });
  expect((await sharing.items(a, b)).items).toEqual(expect.arrayContaining([expect.objectContaining({ id: ONE, time: changed() - 10 })]));
  await upload(grant, [], [{ id: ONE, time: changed() - 5, gone: true }, { id: TWO, time: changed() - 5, gone: false }]);
  await upload(grant, [put(ONE, changed() - 6), put(TWO, changed() - 6)]);
  expect(await stored()).toEqual([]);
  // 공유를 그만둔 일정은 바뀌지 않아도 다시 공유할 수 있다.
  await upload(grant, [put(TWO, changed() - 5)]);
  expect(await stored()).toEqual([TWO]);
  // 삭제와 같은 시각의 일정은 삭제 전의 것이다.
  await upload(grant, [put(ONE, changed() - 5)]);
  expect(await stored()).toEqual([TWO]);
  // 삭제를 되돌린 일정은 시각이 더 새롭다.
  await upload(grant, [put(ONE, changed())]);
  expect(await stored()).toEqual([ONE, TWO]);
});

it('설정을 좁혀 지운 일정도 다시 공유할 때 예전 버전은 받지 않는다', async () => {
  const wide = { categories: [WORK], rule: detail };
  const first = await save(wide);
  await upload(first, [put(ONE, changed() - 5)]);
  const hidden = await save({ ...wide, hidden: [ONE] }, first.version);
  const again = await save(wide, hidden.version);
  await upload(again, [put(ONE, changed() - 6)]);
  expect(await stored()).toEqual([]);
  await upload(again, [put(ONE, changed() - 5)]);
  expect(await stored()).toEqual([ONE]);
});

it('오래전에 바뀐 일정도 공유를 그만둔 때부터 60일 동안 예전 버전을 막는다', async () => {
  const day = 86_400_000;
  const old = changed() - 100 * day * 1000;
  const wide = { categories: [WORK], rule: detail };
  const first = await save(wide);
  await upload(first, [put(ONE, old), put(TWO, old)]);
  const hidden = await save({ ...wide, hidden: [ONE] }, first.version);
  await upload(hidden, [], [{ id: TWO, time: old, gone: false }]);
  const again = await save(wide, hidden.version);
  now += 59 * day;
  await upload(again, [put(THREE)]);
  await upload(again, [put(ONE, old - 1), put(TWO, old - 1)]);
  expect(await stored()).toEqual([THREE]);
  now += 2 * day;
  await upload(again, [put(THREE)]);
  expect((await sharing.items(a, b)).gone).toEqual({});
});

it('올라온 적 없는 일정의 삭제도 기억해 목록으로 알려 준다', async () => {
  const grant = await save({ categories: [WORK], rule: detail });
  await upload(grant, [], [{ id: ONE, time: changed() - 5, gone: true }]);
  expect((await sharing.items(a, b)).gone).toEqual({ [ONE]: changed() - 5 });
  await upload(grant, [put(ONE, changed() - 10)]);
  expect(await stored()).toEqual([]);
});

it('시계가 앞선 기기에서 온 변경도 1마이크로초 차이까지 순서대로 다룬다', async () => {
  const grant = await save({ categories: [WORK], rule: detail });
  const ahead = changed() + 365 * 86_400_000_000;
  await upload(grant, [put(ONE, ahead + 1)]);
  now += 1000;
  await upload(grant, [put(ONE, ahead, { ...at, title: 'old' })]);
  expect((await sharing.items(a, b)).items).toEqual([expect.objectContaining({ time: ahead + 1 })]);
  await upload(grant, [], [{ id: ONE, time: ahead, gone: true }]);
  expect(await stored()).toEqual([ONE]);
  await upload(grant, [], [{ id: ONE, time: ahead + 2, gone: true }]);
  expect(await stored()).toEqual([]);
});

it('한도를 넘기면 거절하고 있던 것은 그대로 둔다', async () => {
  const grant = await save({ categories: [WORK], rule: detail });
  const big = (from: number) =>
    Array.from({ length: 60 }, (_, i) => put((from + i).toString(16).padStart(32, '0'), changed(), { ...at, title: 'x', memo: '가'.repeat(2000) }));
  await upload(grant, big(0));
  await upload(grant, big(100));
  expect(60 * 6000 * 3).toBeGreaterThan(MAX_SHARE_BYTES);
  await expect(upload(grant, big(200))).rejects.toMatchObject({ code: 'share_full' });
  expect(await stored()).toHaveLength(120);
});

it('친구 삭제, 차단, 탈퇴는 양쪽의 공유 자료를 지운다', async () => {
  const friendCode = async () => (await service.me(b)).friendCode!;
  const both = async () => {
    const mine = await save({ categories: [WORK], rule: detail });
    await upload(mine, [put(ONE)]);
    const theirs = await sharing.saveGrant(b, a, { base: 0, salt: SALT, settings: { ...none, categories: [WORK] } });
    await sharing.upload(b, a, { version: theirs.version, put: [put(ONE, changed(), at)], remove: [] });
    expect((await docs(`${a}_${b}`)) + (await docs(`${b}_${a}`))).toBe(4);
  };
  const left = async () => (await docs(`${a}_${b}`)) + (await docs(`${b}_${a}`));
  const again = async () => {
    await service.requestFriend(a, await friendCode());
    await service.acceptRequest(b, a);
  };
  await both();
  await service.removeFriend(b, a);
  expect(await left()).toBe(0);
  await again();
  await both();
  await service.block(b, a);
  expect(await left()).toBe(0);
  await service.unblock(b, a);
  await again();
  await both();
  await service.deleteAccount(a);
  expect(await left()).toBe(0);
});

it('받는 친구는 보이는 내용만 받고, 바뀌면 tag가 달라진다', async () => {
  expect(await sharing.received(b)).toEqual([]);
  expect(await sharing.receivedItems(b, a)).toEqual({ tag: '', items: [] });
  let grant = await save({ categories: [WORK], rule: detail, hidden: [TWO] });
  await upload(grant, [put(ONE)]);
  const [first] = await sharing.received(b);
  expect(first).toEqual({ uid: a, nickname: 'a', tag: expect.any(String) });
  expect(await sharing.receivedItems(b, a)).toEqual({ tag: first!.tag, items: [{ id: ONE, ...at, title: 'x' }] });
  // 공유한 사람 쪽이 아니라 받는 쪽에게만 보인다.
  expect(await sharing.received(a)).toEqual([]);
  expect((await sharing.receivedItems(a, b)).items).toEqual([]);

  await upload(grant, [put(THREE)]);
  expect((await sharing.received(b))[0]!.tag).not.toBe(first!.tag);
  grant = await save({}, grant.version);
  expect(await sharing.received(b)).toEqual([]);
  expect((await sharing.receivedItems(b, a)).items).toEqual([]);
});

it('친구가 아니게 되면 받은 일정을 읽을 수 없고, 다시 친구가 되어도 tag가 겹치지 않는다', async () => {
  await upload(await save({ categories: [WORK], rule: detail }), [put(ONE)]);
  const [before] = await sharing.received(b);
  await service.removeFriend(b, a);
  expect(await sharing.received(b)).toEqual([]);
  await expect(sharing.receivedItems(b, a)).rejects.toMatchObject({ status: 404, code: 'not_friends' });

  now++;
  await service.requestFriend(a, (await service.me(b)).friendCode!);
  await service.acceptRequest(b, a);
  await upload(await save({ categories: [WORK], rule: detail }), [put(ONE)]);
  expect((await sharing.received(b))[0]!.tag).not.toBe(before!.tag);
});
