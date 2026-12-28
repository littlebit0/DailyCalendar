import { createHash } from 'node:crypto';
import { createRemoteJWKSet, errors, jwtVerify, type JWTVerifyGetKey } from 'jose';
import { z } from 'zod';
import { ApiError } from './errors.js';

export const credentialSchema = z.discriminatedUnion('provider', [
  z.object({ provider: z.literal('google'), accessToken: z.string().min(1).max(4096) }),
  z.object({ provider: z.literal('apple'), identityToken: z.string().min(1).max(8192), nonce: z.string().min(16).max(256) }),
]);
export type Credential = z.infer<typeof credentialSchema>;

export interface Identity {
  provider: Credential['provider'];
  subject: string;
}
export type Verify = (credential: Credential) => Promise<Identity>;

export interface VerifierConfig {
  /** Daily 앱의 클라이언트 ID. 다른 앱에 발급된 토큰은 받지 않는다. */
  googleClientIds: string[];
  appleClientIds: string[];
  fetchImpl?: typeof fetch;
  appleKeys?: JWTVerifyGetKey;
}

const rejected = () => new ApiError(401, 'invalid_credential');
const unavailable = () => new ApiError(503, 'provider_unavailable');

export function createVerifier(cfg: VerifierConfig): Verify {
  if (cfg.googleClientIds.length === 0 || cfg.appleClientIds.length === 0) {
    throw new Error('허용할 클라이언트 ID가 필요합니다.');
  }
  const f = cfg.fetchImpl ?? fetch;
  const appleKeys = cfg.appleKeys ?? createRemoteJWKSet(new URL('https://appleid.apple.com/auth/keys'));

  async function google(accessToken: string): Promise<Identity> {
    let status: number;
    let body: { aud?: unknown; sub?: unknown; expires_in?: unknown };
    try {
      // userinfo는 어느 앱에 발급된 토큰인지 알려 주지 않으므로 aud를 주는 tokeninfo를 쓴다.
      const res = await f(`https://oauth2.googleapis.com/tokeninfo?${new URLSearchParams({ access_token: accessToken })}`, {
        signal: AbortSignal.timeout(10_000),
      });
      status = res.status;
      body = ((await res.json()) ?? {}) as typeof body;
    } catch {
      throw unavailable();
    }
    if (status === 429 || status >= 500) throw unavailable();
    const valid =
      status === 200 && typeof body.aud === 'string' && cfg.googleClientIds.includes(body.aud) && Number(body.expires_in) > 0;
    if (!valid || typeof body.sub !== 'string' || !body.sub) throw rejected();
    return { provider: 'google', subject: body.sub };
  }

  async function apple(identityToken: string, nonce: string): Promise<Identity> {
    try {
      const { payload } = await jwtVerify(identityToken, appleKeys, {
        issuer: 'https://appleid.apple.com',
        audience: cfg.appleClientIds,
        algorithms: ['RS256'],
        requiredClaims: ['exp', 'sub', 'nonce'],
      });
      // 앱은 Apple에 nonce의 SHA-256을 보내고 서버에는 원래 값을 보낸다.
      if (!payload.sub || payload.nonce !== createHash('sha256').update(nonce).digest('hex')) throw rejected();
      return { provider: 'apple', subject: payload.sub };
    } catch (error) {
      if (error instanceof ApiError) throw error;
      const keysMissing =
        !(error instanceof errors.JOSEError) || ['ERR_JOSE_GENERIC', 'ERR_JWKS_TIMEOUT', 'ERR_JWKS_INVALID'].includes(error.code);
      throw keysMissing ? unavailable() : rejected();
    }
  }

  return (c) => (c.provider === 'google' ? google(c.accessToken) : apple(c.identityToken, c.nonce));
}
