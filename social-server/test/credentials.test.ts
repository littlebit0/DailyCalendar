import { createHash } from 'node:crypto';
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from 'jose';
import { beforeAll, describe, expect, it } from 'vitest';
import { createVerifier } from '../src/credentials.js';

const NONCE = 'nonce-nonce-nonce';
const hashed = createHash('sha256').update(NONCE).digest('hex');
let ours: CryptoKey;
let stranger: CryptoKey;
let keys: ReturnType<typeof createLocalJWKSet>;

beforeAll(async () => {
  const pair = await generateKeyPair('RS256');
  ours = pair.privateKey;
  stranger = (await generateKeyPair('RS256')).privateKey;
  keys = createLocalJWKSet({ keys: [{ ...(await exportJWK(pair.publicKey)), kid: 'k', alg: 'RS256' }] });
});

const base = { googleClientIds: ['daily.apps'], appleClientIds: ['com.littlebit0.daily'] };
const google = (answer: () => Response) =>
  createVerifier({ ...base, fetchImpl: async () => answer() })({ provider: 'google', accessToken: 't' });
const token = (over: Record<string, unknown> = {}, key = ours, expires: string | number = '5m') =>
  new SignJWT({ iss: 'https://appleid.apple.com', aud: 'com.littlebit0.daily', sub: 'apple-1', nonce: hashed, ...over })
    .setProtectedHeader({ alg: 'RS256', kid: 'k' })
    .setExpirationTime(expires)
    .sign(key);
const apple = async (identityToken: string, nonce = NONCE) =>
  createVerifier({ ...base, appleKeys: keys })({ provider: 'apple', identityToken, nonce });

describe('Google', () => {
  it('Daily에 발급된 토큰만 받는다', async () => {
    const good = { aud: 'daily.apps', sub: '1', expires_in: '100' };
    expect(await google(() => Response.json(good))).toEqual({ provider: 'google', subject: '1' });
    for (const bad of [{ aud: 'other.apps' }, { aud: undefined }, { sub: undefined }, { expires_in: '0' }]) {
      await expect(google(() => Response.json({ ...good, ...bad }))).rejects.toMatchObject({ code: 'invalid_credential' });
    }
    await expect(google(() => Response.json({ error: 'invalid_token' }, { status: 400 }))).rejects.toMatchObject({ status: 401 });
  });

  it('Google 장애는 잘못된 로그인이 아니라 일시 오류다', async () => {
    const down = () => {
      throw new TypeError('fetch failed');
    };
    for (const answer of [down, () => new Response('<html>'), () => Response.json({}, { status: 503 })]) {
      await expect(google(answer)).rejects.toMatchObject({ code: 'provider_unavailable' });
    }
  });
});

describe('Apple', () => {
  it('서명, 대상 앱, 발급자, 만료, nonce를 확인한다', async () => {
    expect(await apple(await token())).toEqual({ provider: 'apple', subject: 'apple-1' });
    const bad = [
      await token({}, stranger),
      await token({ aud: 'com.other.app' }),
      await token({ iss: 'https://evil.example' }),
      await token({ nonce: undefined }),
      await token({}, ours, Math.floor(Date.now() / 1000) - 60),
      'not-a-token',
    ];
    for (const t of bad) await expect(apple(t)).rejects.toMatchObject({ code: 'invalid_credential' });
    await expect(apple(await token(), 'another-nonce-value')).rejects.toMatchObject({ code: 'invalid_credential' });
  });

  it('Apple 키를 받지 못하면 일시 오류다', async () => {
    const verify = createVerifier({ ...base, appleKeys: () => Promise.reject(new TypeError('fetch failed')) });
    await expect(verify({ provider: 'apple', identityToken: await token(), nonce: NONCE })).rejects.toMatchObject({ status: 503 });
  });
});

it('허용 목록이 비면 시작하지 않는다', () => {
  expect(() => createVerifier({ ...base, googleClientIds: [] })).toThrow();
  expect(() => createVerifier({ ...base, appleClientIds: [] })).toThrow();
});
