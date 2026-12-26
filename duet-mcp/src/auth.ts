import type { Response } from 'express';
import {
  InvalidClientMetadataError,
  InvalidGrantError,
  InvalidTokenError,
} from '@modelcontextprotocol/sdk/server/auth/errors.js';
import type { OAuthRegisteredClientsStore } from '@modelcontextprotocol/sdk/server/auth/clients.js';
import type { AuthorizationParams, OAuthServerProvider } from '@modelcontextprotocol/sdk/server/auth/provider.js';
import type { AuthInfo } from '@modelcontextprotocol/sdk/server/auth/types.js';
import type { OAuthClientInformationFull, OAuthTokens } from '@modelcontextprotocol/sdk/shared/auth.js';
import { decrypt, encrypt, randomToken, sha256 } from './crypto.js';
import type { Store, Write } from './store.js';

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
  private readonly renewals = new Map<string, Promise<string>>();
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
            throw new InvalidClientMetadataError('허용되지 않은 redirect URI');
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
    const pending = await this.store.take<Pending>('pending', state);
    if (!pending) throw new AuthError('만료되었거나 알 수 없는 요청');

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
    if (!this.isAllowed(sub)) throw new AuthError('허용되지 않은 계정');
    if (!(body.scope ?? '').split(' ').includes(DRIVE_APPDATA_SCOPE)) throw new AuthError('Drive 권한이 허용되지 않았습니다.');

    const g: GoogleRec = { refreshTokenEnc: encrypt(body.refresh_token, this.cfg.tokenEncKey) };
    await this.store.set('google', sha256(sub), g);
    // 다른 인스턴스의 기억은 남는다. 그쪽은 Drive의 401을 보고 새로 받는다.
    this.driveTokens.delete(sub);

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
    if (!rec || rec.clientId !== client.client_id) throw new InvalidGrantError('잘못된 code');
    return rec.codeChallenge;
  }

  async exchangeAuthorizationCode(
    client: OAuthClientInformationFull,
    code: string,
    _verifier?: string,
    redirectUri?: string,
  ): Promise<OAuthTokens> {
    // 1회용: 읽기와 삭제가 원자적이라 동시 요청 중 하나만 성공한다.
    const rec = await this.store.take<CodeRec>('codes', sha256(code), (r) => r.clientId === client.client_id);
    if (!rec) throw new InvalidGrantError('잘못된 code');
    if (redirectUri && redirectUri !== rec.redirectUri) throw new InvalidGrantError('redirect_uri 불일치');
    if (!this.isAllowed(rec.sub)) throw new InvalidGrantError('허용되지 않은 계정');
    return this.issue(rec.sub, client.client_id);
  }

  async exchangeRefreshToken(client: OAuthClientInformationFull, refreshToken: string): Promise<OAuthTokens> {
    // 회전: 기존 토큰 삭제와 새 토큰 저장이 한 묶음이라, 같은 토큰으로 두 세션이 생기지 않고
    // 저장에 실패하면 기존 토큰이 남아 다시 시도할 수 있다.
    const next = this.newTokens(client.client_id);
    const rec = await this.store.take<TokenRec>(
      'tokens',
      sha256(refreshToken),
      (r) => r.kind === 'refresh' && r.clientId === client.client_id,
      (r) => (this.isAllowed(r.sub) ? next.writes(r.sub) : []),
    );
    if (!rec) throw new InvalidGrantError('잘못된 refresh token');
    if (!this.isAllowed(rec.sub)) throw new InvalidGrantError('허용되지 않은 계정');
    return next.tokens;
  }

  async verifyAccessToken(token: string): Promise<AuthInfo> {
    const rec = await this.store.get<TokenRec>('tokens', sha256(token));
    if (!rec || rec.kind !== 'access' || rec.expiresAtMs <= Date.now()) throw new InvalidTokenError('invalid or expired token'); // WWW-Authenticate 헤더에 실려 ASCII만 된다
    // 발급 뒤 허용 목록에서 빠진 계정의 기존 세션도 막는다.
    if (!this.isAllowed(rec.sub)) throw new InvalidTokenError('account not allowed');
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

  private isAllowed(sub: string): boolean {
    return this.cfg.allowedGoogleSubs.length === 0 || this.cfg.allowedGoogleSubs.includes(sub);
  }

  private async issue(sub: string, clientId: string): Promise<OAuthTokens> {
    const { tokens, writes } = this.newTokens(clientId);
    for (const w of writes(sub)) await this.store.set('tokens', w.key, w.value, w.expiresAtMs);
    return tokens;
  }

  private newTokens(clientId: string): { tokens: OAuthTokens; writes: (sub: string) => Write[] } {
    const access = randomToken(32);
    const refresh = randomToken(32);
    const now = Date.now();
    const write = (sub: string, kind: TokenRec['kind'], token: string, ttlMs: number): Write => ({
      key: sha256(token),
      value: { sub, clientId, kind, expiresAtMs: now + ttlMs } satisfies TokenRec,
      expiresAtMs: now + ttlMs,
    });
    return {
      tokens: { access_token: access, token_type: 'Bearer', expires_in: ACCESS_TTL_S, refresh_token: refresh },
      writes: (sub) => [write(sub, 'access', access, ACCESS_TTL_S * 1000), write(sub, 'refresh', refresh, REFRESH_TTL_MS)],
    };
  }

  /**
   * 사용자의 Drive 접근 토큰. 만료 1분 전이면 refresh token으로 갱신한다.
   * rejected는 Drive가 거절한 토큰이다. 그사이 새로 받은 토큰이 있으면 버리지 않고 그것을 돌려준다.
   */
  async driveAccessToken(sub: string, rejected?: string): Promise<string> {
    const cached = this.driveTokens.get(sub);
    if (cached && cached.token !== rejected && cached.expMs - 60_000 > Date.now()) return cached.token;
    // 동시에 여러 요청이 와도 새 토큰은 한 번만 받는다.
    let renewal = this.renewals.get(sub);
    if (!renewal) {
      renewal = this.renewDriveToken(sub).finally(() => this.renewals.delete(sub));
      this.renewals.set(sub, renewal);
    }
    return renewal;
  }

  private async renewDriveToken(sub: string): Promise<string> {
    const g = await this.store.get<GoogleRec>('google', sha256(sub));
    if (!g) throw new AuthError('Google 연결이 없습니다. 커넥터를 다시 연결하세요.');
    const b = await this.refreshGoogleToken(decrypt(g.refreshTokenEnc, this.cfg.tokenEncKey));
    this.driveTokens.set(sub, { token: b.access_token, expMs: Date.now() + b.expires_in * 1000 });
    return b.access_token;
  }

  /** 연결이 끊긴 것(invalid_grant)과 일시 오류를 구분한다. Google 응답 원문은 안내와 로그에 넣지 않는다. */
  private async refreshGoogleToken(refreshToken: string): Promise<{ access_token: string; expires_in: number }> {
    let status = 0;
    let body: { access_token?: string; expires_in?: number; error?: string } = {};
    try {
      const res = await this.f('https://oauth2.googleapis.com/token', {
        method: 'POST',
        headers: { 'content-type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
          client_id: this.cfg.googleClientId,
          client_secret: this.cfg.googleClientSecret,
          refresh_token: refreshToken,
          grant_type: 'refresh_token',
        }),
        signal: AbortSignal.timeout(10_000),
      });
      status = res.status;
      body = ((await res.json()) ?? {}) as typeof body;
    } catch {
      // 시간 초과, 연결 실패, JSON이 아닌 응답은 아래에서 일시 오류로 안내한다.
    }
    if (status === 200 && body.access_token && body.expires_in) return { access_token: body.access_token, expires_in: body.expires_in };
    if (status === 400 && body.error === 'invalid_grant') throw new AuthError('Google 연결이 끊겼습니다. 커넥터를 다시 연결하세요.');
    console.error(`google token refresh failed status=${status}`);
    throw new AuthError('Google에 잠시 연결할 수 없습니다. 잠시 뒤 다시 시도하세요. 커넥터를 다시 연결할 필요는 없습니다.');
  }
}
