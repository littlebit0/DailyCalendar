import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { InMemoryTransport } from '@modelcontextprotocol/sdk/inMemory.js';
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { expect, it } from 'vitest';
import { registerTools } from '../src/tools.js';

it('setup_briefing은 Drive 접근 없이 예약 계획을 돌려준다', async () => {
  const server = new McpServer({ name: 't', version: '0' });
  registerTools(server, async () => {
    throw new Error('Drive를 읽으면 안 된다');
  });
  const client = new Client({ name: 't', version: '0' });
  const [a, b] = InMemoryTransport.createLinkedPair();
  await Promise.all([server.connect(a), client.connect(b)]);
  const res = await client.callTool({ name: 'setup_briefing', arguments: {} });
  const [{ text }] = res.content as { text: string }[];
  expect(res.isError).toBeFalsy();
  expect(text).toContain('08:00');
  expect(text).toContain('22:00');
});
