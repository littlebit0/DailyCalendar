import type { Response } from 'express';
import type { OAuthRegisteredClientsStore } from '@modelcontextprotocol/sdk/server/auth/clients.js';
import type { AuthorizationParams, OAuthServerProvider } from '@modelcontextprotocol/sdk/server/auth/provider.js';
import type { AuthInfo } from '@modelcontextprotocol/sdk/server/auth/types.js';
import type { OAuthClientInformationFull, OAuthTokens } from '@modelcontextprotocol/sdk/shared/auth.js';
import { decrypt, encrypt, randomToken, sha256 } from './crypto.js';
import type { Store } from './store.js';

export const DRIVE_APPDATA_SCOPE = 'https://www.googleapis.com/auth/drive.appdata';
const ACCESS_TTL_S = 3600;
const REFRESH_TTL_MS = 30 * 24 * 3600 * 1000;
const CODE_TTL_MS = 5 * 60 * 1000;

export interface AuthConfig {
  baseUrl: string;
  googleClientId: string;
  googleClientSecret: string;
  tokenEncKey: string;
  /** 비어 있으면 모든 Google 계정을 허용한다. 개인용은 본인 sub만 넣는다. */
  allowedGoogleSubs: string[];
  /** 클라이언트 등록 시 허용하는 redirect URI 호스트. */
  allowedRedirectHosts: string[];
  fetchImpl?: typeof fetch;
}

interface Pending {
  clientId: string;
  redirectUri: string;
  codeChallenge: string;
  state?: string;
}
interface CodeRec {
  sub: string;
  clientId: string;
  codeChallenge: string;
  redirectUri: string;
}
interface TokenRec {
  sub: string;
  clientId: string;
  kind: 'access' | 'refresh';
  expiresAtMs: number;
}
interface GoogleRec {
  refreshTokenEnc: string;
}

export class AuthError extends Error {}

export class DailyOAuthProvider implements OAuthServerProvider {
  private readonly driveTokens = new Map<string, { token: string; expMs: number }>();
  private readonly f: typeof fetch;

  constructor(
    private readonly cfg: AuthConfig,
    private readonly store: Store,
  ) {
    this.f = cfg.fetchImpl ?? fetch;
  }

  get clientsStore(): OAuthRegisteredClientsStore {
    return {
      getClient: (id) => this.store.get<OAuthClientInformationFull>('clients', id),
      registerClient: async (client) => {
        for (const u of client.redirect_uris ?? []) {
          const url = new URL(String(u));
          if (url.protocol !== 'https:' || !this.cfg.allowedRedirectHosts.includes(url.hostname)) {
            throw new AuthError('허용되지 않은 redirect URI');
          }
        }
        const full: OAuthClientInformationFull = {
          ...client,
          client_id: randomToken(16),
          client_id_issued_at: Math.floor(Date.now() / 1000),
        };
        await this.store.set('clients', full.client_id, full);
        return full;
      },
    };
  }

  /** 1단계: Google 동의 화면으로 보낸다. */
  async authorize(client: OAuthClientInformationFull, params: AuthorizationParams, res: Response): Promise<void> {
    const id = randomToken(24);
    const pending: Pending = {
      clientId: client.client_id,
      redirectUri: params.redirectUri,
      codeChallenge: params.codeChallenge,
      state: params.state,
    };
    await this.store.set('pending', id, pending, Date.now() + CODE_TTL_MS);
    const q = new URLSearchParams({
      client_id: this.cfg.googleClientId,
      redirect_uri: `${this.cfg.baseUrl}/google/callback`,
      response_type: 'code',
      scope: `openid ${DRIVE_APPDATA_SCOPE}`,
      access_type: 'offline',
      prompt: 'consent',
      state: id,
    });
    res.redirect(`https://accounts.google.com/o/oauth2/v2/auth?${q}`);
  }

  /** 2단계: Google이 돌려준 code를 토큰으로 바꾸고, MCP 클라이언트에 줄 우리 code를 만든다. 돌려줄 URL을 반환한다. */
  async handleGoogleCallback(code: string, state: string): Promise<string> {
    const pending = await this.store.get<Pending>('pending', state);
    if (!pending) throw new AuthError('만료되었거나 알 수 없는 요청');
    await this.store.delete('pending', state);

    const res = await this.f('https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        code,
        client_id: this.cfg.googleClientId,
        client_secret: this.cfg.googleClientSecret,
        redirect_uri: `${this.cfg.baseUrl}/google/callback`,
        grant_type: 'authorization_code',
      }),
      signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) throw new AuthError('Google 토큰 교환 실패');
    const body = (await res.json()) as { refresh_token?: string; id_token?: string; scope?: string };
    if (!body.id_token || !body.refresh_token) throw new AuthError('Google이 refresh token을 주지 않았습니다.');
    // 토큰 엔드포인트에서 TLS로 직접 받은 값이라 서명 검증 없이 sub만 읽는다.
    const sub = (JSON.parse(Buffer.from(body.id_token.split('.')[1] ?? '', 'base64url').toString()) as { sub?: string }).sub;
    if (!sub) throw new AuthError('Google 계정 식별 실패');
    if (this.cfg.allowedGoogleSubs.length > 0 && !this.cfg.allowedGoogleSubs.includes(sub)) {
      throw new AuthError('허용되지 않은 계정');
    }
    if (!(body.scope ?? '').split(' ').includes(DRIVE_APPDATA_SCOPE)) throw new AuthError('Drive 권한이 허용되지 않았습니다.');

    const g: GoogleRec = { refreshTokenEnc: encrypt(body.refresh_token, this.cfg.tokenEncKey) };
    await this.store.set('google', sha256(sub), g);

    const ourCode = randomToken(32);
    const rec: CodeRec = { sub, clientId: pending.clientId, codeChallenge: pending.codeChallenge, redirectUri: pending.redirectUri };
    await this.store.set('codes', sha256(ourCode), rec, Date.now() + CODE_TTL_MS);
    const back = new URL(pending.redirectUri);
    back.searchParams.set('code', ourCode);
    if (pending.state) back.searchParams.set('state', pending.state);
    return back.toString();
  }

  async challengeForAuthorizationCode(client: OAuthClientInformationFull, code: string): Promise<string> {
    const rec = await this.store.get<CodeRec>('codes', sha256(code));
    if (!rec || rec.clientId !== client.client_id) throw new AuthError('잘못된 code');
    return rec.codeChallenge;
  }

  async exchangeAuthorizationCode(
    client: OAuthClientInformationFull,
    code: string,
    _verifier?: string,
    redirectUri?: string,
  ): Promise<OAuthTokens> {
    const key = sha256(code);
    const rec = await this.store.get<CodeRec>('codes', key);
    if (!rec || rec.clientId !== client.client_id) throw new AuthError('잘못된 code');
    await this.store.delete('codes', key); // 1회용
    if (redirectUri && redirectUri !== rec.redirectUri) throw new AuthError('redirect_uri 불일치');
    return this.issue(rec.sub, client.client_id);
  }

  async exchangeRefreshToken(client: OAuthClientInformationFull, refreshToken: string): Promise<OAuthTokens> {
    const key = sha256(refreshToken);
    const rec = await this.store.get<TokenRec>('tokens', key);
    if (!rec || rec.kind !== 'refresh' || rec.clientId !== client.client_id) throw new AuthError('잘못된 refresh token');
    await this.store.delete('tokens', key); // 회전
    return this.issue(rec.sub, client.client_id);
  }

  async verifyAccessToken(token: string): Promise<AuthInfo> {
    const rec = await this.store.get<TokenRec>('tokens', sha256(token));
    if (!rec || rec.kind !== 'access' || rec.expiresAtMs <= Date.now()) throw new AuthError('유효하지 않은 토큰');
    return {
      token,
      clientId: rec.clientId,
      scopes: [],
      expiresAt: Math.floor(rec.expiresAtMs / 1000),
      extra: { sub: rec.sub },
    };
  }

  async revokeToken(_client: OAuthClientInformationFull, req: { token: string }): Promise<void> {
    await this.store.delete('tokens', sha256(req.token));
  }

  private async issue(sub: string, clientId: string): Promise<OAuthTokens> {
    const access = randomToken(32);
    const refresh = randomToken(32);
    const now = Date.now();
    await this.store.set('tokens', sha256(access), { sub, clientId, kind: 'access', expiresAtMs: now + ACCESS_TTL_S * 1000 } satisfies TokenRec, now + ACCESS_TTL_S * 1000);
    await this.store.set('tokens', sha256(refresh), { sub, clientId, kind: 'refresh', expiresAtMs: now + REFRESH_TTL_MS } satisfies TokenRec, now + REFRESH_TTL_MS);
    return { access_token: access, token_type: 'Bearer', expires_in: ACCESS_TTL_S, refresh_token: refresh };
  }

  /** 사용자의 Drive 접근 토큰. 만료 1분 전이면 refresh token으로 갱신한다. */
  async driveAccessToken(sub: string): Promise<string> {
    const cached = this.driveTokens.get(sub);
    if (cached && cached.expMs - 60_000 > Date.now()) return cached.token;
    const g = await this.store.get<GoogleRec>('google', sha256(sub));
    if (!g) throw new AuthError('Google 연결이 없습니다. 커넥터를 다시 연결하세요.');
    const res = await this.f('https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        client_id: this.cfg.googleClientId,
        client_secret: this.cfg.googleClientSecret,
        refresh_token: decrypt(g.refreshTokenEnc, this.cfg.tokenEncKey),
        grant_type: 'refresh_token',
      }),
      signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) {
      this.driveTokens.delete(sub);
      throw new AuthError('Google 토큰 갱신 실패. 커넥터를 다시 연결하세요.');
    }
    const b = (await res.json()) as { access_token: string; expires_in: number };
    this.driveTokens.set(sub, { token: b.access_token, expMs: Date.now() + b.expires_in * 1000 });
    return b.access_token;
  }
}
