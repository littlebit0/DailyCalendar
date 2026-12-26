import { afterEach, expect, it, vi } from 'vitest';
import { loadEntries } from '../src/drive.js';

afterEach(() => vi.unstubAllGlobals());

it('바뀐 파일만 다시 받고 일시 오류는 재시도한다', async () => {
  const md5 = { a: '1', b: '1' };
  const downloads: string[] = [];
  let limited = true;
  vi.stubGlobal('fetch', async (url: string) => {
    if (url.includes('alt=media')) {
      if (limited) {
        limited = false;
        return new Response('', { status: 429 });
      }
      downloads.push(url.split('/files/')[1]![0]!);
      return Response.json({});
    }
    return Response.json({ files: Object.entries(md5).map(([id, m]) => ({ id, name: id, md5Checksum: m })) });
  });
  expect((await loadEntries(async () => 't')).skipped).toBe(2);
  expect(downloads.sort()).toEqual(['a', 'b']);
  md5.b = '2';
  downloads.length = 0;
  expect((await loadEntries(async () => 't')).skipped).toBe(2);
  expect(downloads).toEqual(['b']);
});
