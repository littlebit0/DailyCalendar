import { createHash } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { InMemoryTransport } from '@modelcontextprotocol/sdk/inMemory.js';
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { vi } from 'vitest';
import type { GetToken } from '../src/drive.js';
import { registerTools } from '../src/tools.js';

/** 도구를 실제 MCP 클라이언트로 부른다. 결과 본문이 JSON이 아니면 문자열로 돌려준다. */
export async function callTool(name: string, args: Record<string, unknown>, getToken: GetToken = async () => 't') {
  const server = new McpServer({ name: 't', version: '0' });
  registerTools(server, getToken);
  const client = new Client({ name: 't', version: '0' });
  const [a, b] = InMemoryTransport.createLinkedPair();
  await Promise.all([server.connect(a), client.connect(b)]);
  const res = await client.callTool({ name, arguments: args });
  const { text } = (res.content as { text: string }[])[0]!;
  let body: any = text;
  try {
    body = JSON.parse(text);
  } catch {
    // SDK가 만든 오류는 문장이다.
  }
  return { isError: res.isError === true, body };
}

/** 파일 이름 → 내용(문자열은 그대로, 숫자는 그 HTTP 상태로 실패). 쓴 요청의 본문을 writes에 모은다. */
export function fakeDrive(files: Record<string, unknown>) {
  const writes: string[] = [];
  const content = (name: string): string => (typeof files[name] === 'string' ? (files[name] as string) : JSON.stringify(files[name]));
  vi.stubGlobal('fetch', async (url: string, init: { method?: string; body?: string }) => {
    if (init.method) {
      writes.push(init.body!);
      return new Response('{}');
    }
    const { pathname, searchParams } = new URL(url);
    const name = decodeURIComponent(pathname.split('/files/')[1] ?? '');
    if (name) {
      if (typeof files[name] === 'number') return new Response('', { status: files[name] as number });
      if (pathname.startsWith('/drive/v2/')) {
        return Response.json({ etag: '"v1"', md5Checksum: createHash('md5').update(content(name)).digest('hex') });
      }
      return new Response(content(name));
    }
    const q = searchParams.get('q')!;
    const exact = /^name = '(.*)' and/.exec(q)?.[1];
    const names = Object.keys(files).filter((n) => (exact ? n === exact || n.startsWith(`${exact}#`) : n.startsWith('daily-sync-v2-event-')));
    // '#2'처럼 붙인 이름은 같은 이름의 다른 파일이다.
    return Response.json({ files: names.map((n) => ({ id: n, name: n.split('#')[0] })) });
  });
  return writes;
}

/** 앱 형식의 일정 파일. */
export function eventFile(id: string, over: Record<string, unknown> = {}) {
  return {
    [`daily-sync-v2-event-${id}.json`]: {
      schemaVersion: 2,
      type: 'event',
      event: {
        id, title: id, memo: null, location: null, allDay: false,
        startAt: '2026-12-22T01:00:00.000Z', endAt: '2026-12-22T02:00:00.000Z',
        category: 'basic', categoryLabel: '기본', completed: false, recurrenceFrequency: 'none',
        createdAt: '2026-12-01T00:00:00.000Z', updatedAt: '2026-12-01T00:00:00.000Z', deletedAt: null,
        ...over,
      },
    },
  };
}
