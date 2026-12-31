import type express from 'express';

// Daily 앱의 Google Cloud 프로젝트가 만든 클라이언트만 받는다. 다른 앱에 내준 토큰을 막는다.
const DAILY_CLIENT_ID = /^234127810480-[a-z0-9]+\.apps\.googleusercontent\.com$/;

export class HttpError extends Error {
  constructor(readonly status: number, readonly code: string) {
    super(code);
  }
}

export function bearerToken(authorization: string | undefined): string {
  const token = /^Bearer (\S+)$/i.exec(authorization ?? '')?.[1];
  if (!token) throw new HttpError(401, 'missing_token');
  return token;
}

export async function googleSub(authorization: string | undefined, fetchImpl: typeof fetch): Promise<string> {
  const token = bearerToken(authorization);
  const res = await fetchImpl('https://oauth2.googleapis.com/tokeninfo', {
    method: 'POST',
    body: new URLSearchParams({ access_token: token }),
    signal: AbortSignal.timeout(10_000),
  }).catch(() => undefined);
  if (!res || res.status === 429 || res.status >= 500) throw new HttpError(502, 'auth_unavailable');
  if (!res.ok) throw new HttpError(401, 'invalid_token');
  const info = (await res.json().catch(() => ({}))) as { aud?: string; sub?: string };
  if (!DAILY_CLIENT_ID.test(info.aud ?? '')) throw new HttpError(401, 'invalid_token');
  // openid 범위 없이 받은 토큰에는 sub가 없다.
  if (!info.sub) throw new HttpError(401, 'openid_required');
  return info.sub;
}

/** Express 기본 처리기는 본문 조각이 든 오류를 로그와 응답에 남기므로 직접 답한다. */
export const errorHandler: express.ErrorRequestHandler = (err, _req, res, _next) => {
  if (err instanceof HttpError) return void res.status(err.status).json({ error: err.code });
  const status = (err as { status?: number } | undefined)?.status ?? 500;
  if (status < 500) return void res.status(400).json({ error: 'invalid_request' });
  res.status(502).json({ error: 'internal' });
};
