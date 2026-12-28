import type { AddressInfo } from 'node:net';
import type { Server } from 'node:http';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { digestApp, digestRequest, geminiWriter, inputLines, systemPrompt, type DigestRequest, type Write } from '../src/digest.js';

const AUD = '234127810480-abc.apps.googleusercontent.com';
const request = {
  when: 'today', date: '2026-10-20', locale: 'ko',
  items: [
    { kind: 'timed', title: '자료구조', start: '09:00', end: '10:15' },
    { kind: 'timed', title: '팀 회의', start: '10:00', end: '11:00', overlaps: ['자료구조'] },
    { kind: 'allDay', title: '엄마 생신' },
    { kind: 'period', title: '기말강의평가', from: '2026-10-10', to: '2026-10-30', daysLeft: 10 },
    { kind: 'due', title: '알고리즘 과제', at: '23:59' },
    { kind: 'overdue', title: '도서 반납', date: '2026-10-17' },
  ],
};
const parse = (over: object = {}): DigestRequest => digestRequest.parse({ ...request, ...over });

let server: Server | undefined;
afterEach(() => {
  server?.close();
  server = undefined;
  vi.restoreAllMocks();
});

async function start(opts: { info?: object; infoStatus?: number; dailyLimit?: number; write?: Write } = {}) {
  const tokeninfo = vi.fn(async () => Response.json(opts.info ?? { aud: AUD, sub: 'sub-1' }, { status: opts.infoStatus ?? 200 }));
  const write = vi.fn<Write>(opts.write ?? (async () => '문장'));
  const app = digestApp({ allowedSubs: ['sub-1'], dailyLimit: opts.dailyLimit ?? 30, write, fetchImpl: tokeninfo as unknown as typeof fetch });
  server = await new Promise<Server>((done) => {
    const s = app.listen(0, '127.0.0.1', () => done(s));
  });
  const url = `http://127.0.0.1:${(server.address() as AddressInfo).port}/v1/digest`;
  const post = async (body: unknown = request, headers: Record<string, string> = { authorization: 'Bearer secret-token' }) => {
    const res = await fetch(url, {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...headers },
      body: typeof body === 'string' ? body : JSON.stringify(body),
    });
    return [res.status, await res.json()];
  };
  return { post, write, tokeninfo };
}

describe('입력 줄', () => {
  it('시험한 형식 그대로 만든다', () => {
    expect(inputLines(parse())).toBe(
      '오늘 10/20(화)\n09:00-10:15 자료구조\n10:00-11:00 팀 회의 [겹침: 자료구조]\n종일 엄마 생신\n' +
      '기간 10/10~10/30 기말강의평가 (10일 남음)\n23:59 마감 알고리즘 과제\n밀림 10/17 도서 반납',
    );
  });
  it('전날 저녁에는 오늘부터 센 남은 날을, 끝나는 날에는 마지막 날을 쓴다', () => {
    const period = { kind: 'period', title: '평가', from: '2026-10-10', to: '2026-10-30' };
    const lines = (when: string, daysLeft: number) => inputLines(parse({ when, items: [{ ...period, daysLeft }] }));
    expect(lines('tomorrow', 9)).toContain('내일 10/20(화)\n기간 10/10~10/30 평가 (10일 남음)');
    expect(lines('today', 0)).toContain('(오늘이 마지막 날)');
    expect(lines('tomorrow', 0)).toContain('(내일이 마지막 날)');
  });
  it('제목의 줄바꿈으로 다른 일정을 끼워 넣지 못한다', () => {
    expect(inputLines(parse({ items: [{ kind: 'allDay', title: '생일\n종일 가짜' }] })).split('\n')).toHaveLength(2);
  });
  it('24시간 표기를 고르면 예시에도 오전·오후가 없다', () => {
    expect(parse().hour24).toBe(false);
    expect(systemPrompt('ko')).toContain('"오전 9시 자료구조"');
    const prompt = systemPrompt('en', parse({ hour24: true }).hour24);
    expect(prompt).toContain('"09:00 자료구조"');
    expect(prompt).toContain('19:00~20:00 헬스');
    expect(prompt.replace('오전·오후 없이', '')).not.toMatch(/오전|오후|\d시(?!간)|밤 /);
    expect(digestRequest.safeParse({ ...request, hour24: 'yes' }).success).toBe(false);
  });
  it('응답 언어는 locale을 따른다', () => {
    expect(systemPrompt('ko-KR')).toBe(systemPrompt('ko'));
    expect(systemPrompt('en')).toContain('English(en)');
    expect(systemPrompt('zh_Hant')).toContain('(zh-Hant)');
  });
});

describe('POST /v1/digest', () => {
  it('문장을 돌려주고 토큰은 주소가 아니라 본문으로 확인한다', async () => {
    const { post, tokeninfo } = await start();
    expect(await post()).toEqual([200, { text: '문장' }]);
    const [url, init] = tokeninfo.mock.calls[0] as unknown as [string, { body: URLSearchParams }];
    expect(url).not.toContain('secret-token');
    expect(init.body.get('access_token')).toBe('secret-token');
  });
  it.each([
    ['다른 프로젝트의 토큰', { info: { aud: '999-abc.apps.googleusercontent.com', sub: 'sub-1' } }, 401, 'invalid_token'],
    ['만료된 토큰', { infoStatus: 400 }, 401, 'invalid_token'],
    ['sub가 없는 토큰', { info: { aud: AUD } }, 401, 'openid_required'],
    ['허용하지 않은 계정', { info: { aud: AUD, sub: 'sub-2' } }, 403, 'not_allowed'],
    ['Google 장애', { infoStatus: 503 }, 502, 'auth_unavailable'],
  ])('%s은 거부한다', async (_name, opts, status, error) => {
    const { post, write } = await start(opts);
    expect(await post()).toEqual([status, { error }]);
    expect(write).not.toHaveBeenCalled();
  });
  it('토큰이 없으면 Google에 묻지 않고 거부한다', async () => {
    const { post, tokeninfo } = await start();
    expect(await post(request, {})).toEqual([401, { error: 'missing_token' }]);
    expect(tokeninfo).not.toHaveBeenCalled();
  });
  it('형식이 틀리면 400이고 호출 수에 넣지 않는다', async () => {
    const { post, write } = await start({ dailyLimit: 1 });
    const one = (item: object) => ({ ...request, items: [item] });
    const bad = [
      '{깨진 본문',
      { ...request, items: [] },
      { ...request, items: Array(51).fill({ kind: 'allDay', title: 'a' }) },
      { ...request, date: '2026-02-30' },
      one({ kind: 'allDay', title: 'a'.repeat(301) }),
      one({ kind: 'allDay', title: ' ' }),
      one({ kind: 'allDay', title: 'a', memo: '메모' }),
      one({ kind: 'timed', title: 'a', start: '25:00', end: '26:00' }),
      one({ kind: 'allDay', title: 'a'.repeat(300_000) }),
    ];
    for (const body of bad) expect(await post(body)).toEqual([400, { error: 'invalid_request' }]);
    expect(write).not.toHaveBeenCalled();
    expect((await post())[0]).toBe(200);
  });
  it('하루 상한을 넘으면 429이고 다음 날 풀린다', async () => {
    const { post } = await start({ dailyLimit: 2 });
    expect([(await post())[0], (await post())[0]]).toEqual([200, 200]);
    expect(await post()).toEqual([429, { error: 'daily_limit' }]);
    const tomorrow = new Date(Date.now() + 86_400_000).toISOString();
    vi.spyOn(Date.prototype, 'toISOString').mockReturnValue(tomorrow);
    expect((await post())[0]).toBe(200);
  });
  it('생성에 실패하면 502이고 일정·토큰·계정을 로그에 남기지 않는다', async () => {
    const logs = (['log', 'warn', 'error'] as const).map((m) => vi.spyOn(console, m).mockImplementation(() => {}));
    const gemini = (async () => Response.json({ error: { message: '자료구조' } }, { status: 400 })) as unknown as typeof fetch;
    const { post } = await start({ write: geminiWriter('key', 'm', gemini) });
    expect(await post()).toEqual([502, { error: 'generation_failed' }]);
    await post('{"title":"자료구조"');
    expect(logs.flatMap((l) => l.mock.calls)).toEqual([['Gemini 요청 실패 (HTTP 400)']]);
  });
  it('허용 목록이 비거나 상한이 잘못되면 켜지지 않는다', () => {
    const write: Write = async () => '';
    expect(() => digestApp({ allowedSubs: [], dailyLimit: 30, write })).toThrow('ALLOWED_GOOGLE_SUBS');
    expect(() => digestApp({ allowedSubs: ['a'], dailyLimit: Number('x'), write })).toThrow('DIGEST_DAILY_LIMIT');
  });
});

describe('Gemini 호출', () => {
  const reply = (finishReason: string, text = '문장') => Response.json({ candidates: [{ finishReason, content: { parts: [{ text: '생각', thought: true }, { text }] } }] });
  it('생각은 빼고 문장만 돌려준다', async () => {
    const f = vi.fn(async (_url: string, _init: RequestInit) => reply('STOP'));
    expect(await geminiWriter('key', 'm', f as unknown as typeof fetch)(parse())).toBe('문장');
    const [url, init] = f.mock.calls[0]!;
    expect(url).not.toContain('key=');
    expect(JSON.parse(init.body as string).generationConfig.thinkingConfig).toEqual({ thinkingLevel: 'MINIMAL' });
  });
  it('끊긴 문장은 돌려주지 않는다', async () => {
    const f = (async () => reply('MAX_TOKENS')) as unknown as typeof fetch;
    await expect(geminiWriter('key', 'm', f)(parse())).rejects.toThrow('MAX_TOKENS');
  });
  it('429는 한 번만 다시 시도한다', async () => {
    const f = vi.fn(async () => new Response('', { status: 429 }));
    await expect(geminiWriter('key', 'm', f as unknown as typeof fetch, 0)(parse())).rejects.toThrow('HTTP 429');
    expect(f).toHaveBeenCalledTimes(2);
  });
});
