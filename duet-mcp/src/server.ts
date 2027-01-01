import express from 'express';
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { StreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/streamableHttp.js';
import { mcpAuthRouter, getOAuthProtectedResourceMetadataUrl } from '@modelcontextprotocol/sdk/server/auth/router.js';
import { requireBearerAuth } from '@modelcontextprotocol/sdk/server/auth/middleware/bearerAuth.js';
import { DailyOAuthProvider } from './auth.js';
import type { GetToken } from './drive.js';
import { envFlag, paidOnly, registerBillingTool } from './entitlement.js';
import { FirestoreStore } from './store.js';
import { registerTools } from './tools.js';

function env(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`환경 변수 ${name}가 필요합니다.`);
  return v;
}
const list = (v: string | undefined): string[] => (v ?? '').split(',').map((s) => s.trim()).filter(Boolean);

const billingAdmins = list(process.env.BILLING_ADMIN_SUBS);
const requireEntitlement = envFlag('REQUIRE_ENTITLEMENT');
const store = new FirestoreStore();
const baseUrl = env('PUBLIC_BASE_URL').replace(/\/$/, '');
const provider = new DailyOAuthProvider(
  {
    baseUrl,
    googleClientId: env('GOOGLE_CLIENT_ID'),
    googleClientSecret: env('GOOGLE_CLIENT_SECRET'),
    tokenEncKey: env('TOKEN_ENC_KEY'),
    allowedGoogleSubs: list(process.env.ALLOWED_GOOGLE_SUBS),
    allowedRedirectHosts: list(process.env.ALLOWED_REDIRECT_HOSTS ?? 'claude.ai,claude.com'),
  },
  store,
);

const app = express();
app.set('trust proxy', 1);
const mcpUrl = new URL(`${baseUrl}/mcp`);
app.use(mcpAuthRouter({ provider, issuerUrl: new URL(baseUrl), resourceServerUrl: mcpUrl, scopesSupported: [], clientRegistrationOptions: { clientSecretExpirySeconds: 0 } }));

app.get('/google/callback', async (req, res) => {
  const { code, state } = req.query;
  if (typeof code !== 'string' || typeof state !== 'string') {
    res.status(400).send('잘못된 요청');
    return;
  }
  try {
    res.redirect(await provider.handleGoogleCallback(code, state));
  } catch {
    // 원인(계정 식별자 등)은 응답·로그에 남기지 않는다.
    res.status(400).send('연결에 실패했습니다. 커넥터를 다시 연결하세요.');
  }
});

app.get('/healthz', (_req, res) => void res.send('ok'));

const bearer = requireBearerAuth({
  verifier: provider,
  resourceMetadataUrl: getOAuthProtectedResourceMetadataUrl(mcpUrl),
});

// 요청마다 새 서버·전송을 만드는 무상태 방식. 세션 상태가 없어 Cloud Run 인스턴스가 늘어도 된다.
app.post('/mcp', bearer, express.json({ limit: '1mb' }), async (req, res) => {
  const sub = String(req.auth?.extra?.sub ?? '');
  const server = new McpServer(
    { name: 'daily-calendar', version: '0.1.0' },
    { instructions: '일정을 추가하기 전에, 사용자가 분류를 말하지 않았으면 list_categories로 확인해 어느 분류로 할지 먼저 묻는다. 예약 작업을 만들 수 있는데 Daily 알림 예약이 아직 없으면 setup_briefing으로 예약할지 사용자에게 한 번 제안한다.' },
  );
  const getToken: GetToken = (rejected) => provider.driveAccessToken(sub, rejected);
  registerTools(server, requireEntitlement ? paidOnly(store, sub, getToken) : getToken);
  if (billingAdmins.includes(sub)) registerBillingTool(server, store, sub);
  const transport = new StreamableHTTPServerTransport({ sessionIdGenerator: undefined });
  res.on('close', () => {
    void transport.close();
    void server.close();
  });
  await server.connect(transport);
  await transport.handleRequest(req, res, req.body);
});
const notAllowed = (_req: express.Request, res: express.Response) =>
  void res.status(405).json({ jsonrpc: '2.0', error: { code: -32000, message: 'Method not allowed' }, id: null });
app.get('/mcp', notAllowed);
app.delete('/mcp', notAllowed);

const port = Number(process.env.PORT ?? 8080);
app.listen(port, () => console.log(`daily-duet-mcp listening on ${port}`));
