import { createHash, randomUUID } from 'node:crypto';
import {
  applyChange,
  buildNewEvent,
  DEFAULT_CATEGORIES,
  DEVICE_ID,
  EditError,
  resolveCategory,
  type Category,
  type Change,
  type EventInput,
} from './edit.js';
import { decodeEventFile, EVENT_FILE_PREFIX, EVENT_FILE_SUFFIX, pickWinner, type EventEntry } from './events.js';

const DRIVE = 'https://www.googleapis.com/drive/v3';
const DRIVE_V2 = 'https://www.googleapis.com/drive/v2';
const UPLOAD = 'https://www.googleapis.com/upload/drive';

export class DriveError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

/** 요청 사용자의 Drive 접근 토큰. rejected는 Drive가 401로 거절한 토큰이고, 주면 그것이 아닌 토큰을 돌려준다. */
export type GetToken = (rejected?: string) => Promise<string>;

/**
 * 읽기(GET)만 일시 오류에 두 번 더 시도한다. 쓰기는 중복 생성·덮어쓰기 때문에 재시도하지 않는다.
 * 401은 Drive가 요청을 처리하지 않았다는 뜻이라, 쓰기도 새 토큰으로 한 번 다시 보낸다.
 */
async function driveFetch(getToken: GetToken, url: string, init: RequestInit = {}): Promise<Response> {
  const tries = init.method ? 1 : 3;
  let token = await getToken();
  let renewed = false;
  for (let attempt = 1; ; attempt += 1) {
    let res: Response | undefined;
    try {
      res = await fetch(url, {
        ...init,
        headers: { authorization: `Bearer ${token}`, ...(init.headers as Record<string, string> | undefined) },
        signal: AbortSignal.timeout(10_000),
      });
    } catch (e) {
      if (attempt >= tries) throw e;
    }
    if (res?.ok) return res;
    if (res?.status === 401) {
      if (renewed) throw new DriveError(401, 'Google Drive가 연결을 거절했습니다. 커넥터를 다시 연결하세요.');
      renewed = true;
      token = await getToken(token);
      attempt -= 1; // 일시 오류의 시도 횟수에 넣지 않는다.
      continue;
    }
    // 403·429는 Drive의 속도 제한일 수 있다.
    if (res && (attempt >= tries || !(res.status === 403 || res.status === 429 || res.status >= 500))) {
      // 응답 본문은 일정 내용·계정 정보를 담을 수 있어 메시지에 넣지 않는다.
      throw new DriveError(res.status, `Drive 요청 실패 (HTTP ${res.status})`);
    }
    await new Promise((r) => setTimeout(r, 500 * attempt));
  }
}

interface DriveFile {
  id: string;
  name: string;
  md5Checksum?: string;
}

async function listEventFiles(getToken: GetToken, exactName?: string): Promise<DriveFile[]> {
  const files: DriveFile[] = [];
  let pageToken: string | undefined;
  do {
    const params = new URLSearchParams({
      spaces: 'appDataFolder',
      q: exactName
        ? `name = '${exactName.replace(/\\/g, '\\\\').replace(/'/g, "\\'")}' and trashed = false`
        : `name contains '${EVENT_FILE_PREFIX}' and trashed = false`,
      fields: 'nextPageToken,files(id,name,md5Checksum)',
      pageSize: '1000',
    });
    if (pageToken) params.set('pageToken', pageToken);
    const body = (await (await driveFetch(getToken, `${DRIVE}/files?${params}`)).json()) as {
      files?: DriveFile[];
      nextPageToken?: string;
    };
    files.push(...(body.files ?? []));
    pageToken = body.nextPageToken;
  } while (pageToken);
  return files;
}

/**
 * 앱이 이 계정의 Drive에 만든 파일 중 cutoffMs 전에 만든 것이 있는지. 파일이 하나도 없으면 undefined.
 * 생성 시각만 받는다. 조회에 실패하면 던진다.
 */
export async function hasFileCreatedBefore(getToken: GetToken, cutoffMs: number): Promise<boolean | undefined> {
  let found: false | undefined;
  let pageToken: string | undefined;
  do {
    const params = new URLSearchParams({ spaces: 'appDataFolder', fields: 'nextPageToken,files(createdTime)', pageSize: '1000' });
    if (pageToken) params.set('pageToken', pageToken);
    const body = (await (await driveFetch(getToken, `${DRIVE}/files?${params}`)).json()) as {
      files?: { createdTime?: string }[];
      nextPageToken?: string;
    };
    for (const f of body.files ?? []) {
      const created = Date.parse(f.createdTime ?? '');
      if (Number.isNaN(created)) throw new DriveError(502, 'Drive 응답에 생성 시각이 없습니다.');
      if (created < cutoffMs) return true;
      found = false;
    }
    pageToken = body.nextPageToken;
  } while (pageToken);
  return found;
}

/** 동시 요청 수를 제한한다. */
async function mapLimit<T, R>(items: T[], limit: number, fn: (item: T) => Promise<R>): Promise<R[]> {
  const out: R[] = new Array(items.length);
  let next = 0;
  await Promise.all(
    Array.from({ length: Math.min(limit, items.length) }, async () => {
      while (next < items.length) {
        const i = next++;
        out[i] = await fn(items[i]!);
      }
    }),
  );
  return out;
}

// 내용(md5)이 같은 파일은 다시 받지 않는다. 일정 내용은 인스턴스 메모리에만 두고 저장하지 않는다.
// shortcut: 지워진 파일 항목은 인스턴스가 내려갈 때까지 남는다. 메모리가 문제되면 상한을 둔다.
const cache = new Map<string, { md5: string; entry: ReturnType<typeof decodeEventFile> }>();

function parseJson(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
}

/** 파일 내용. 목록을 받은 뒤 지워졌으면 null, JSON이 아니면 raw가 undefined다. 그 밖의 실패는 던진다. */
async function download(getToken: GetToken, fileId: string): Promise<{ raw: unknown } | null> {
  try {
    const res = await driveFetch(getToken, `${DRIVE}/files/${encodeURIComponent(fileId)}?alt=media`);
    return { raw: parseJson(await res.text()) };
  } catch (e) {
    if (e instanceof DriveError && e.status === 404) return null;
    throw e;
  }
}

/** 모든 일정 파일을 읽어 ID별 승자만 돌려준다. 읽을 수 없는 파일은 건너뛰고 센다. */
export async function loadEntries(getToken: GetToken): Promise<{ entries: EventEntry[]; skipped: number }> {
  const started = Date.now();
  const files = await listEventFiles(getToken);
  let downloaded = 0;
  const decoded = await mapLimit(files, 32, async (f) => {
    const hit = cache.get(f.id);
    if (hit && hit.md5 === f.md5Checksum) return hit.entry;
    const file = await download(getToken, f.id);
    downloaded += 1;
    if (!file) return undefined;
    const entry = decodeEventFile(f.name, file.raw);
    if (f.md5Checksum) cache.set(f.id, { md5: f.md5Checksum, entry });
    return entry;
  });
  // 개수와 시간만 남긴다.
  console.log(`drive load files=${files.length} downloaded=${downloaded} ms=${Date.now() - started}`);
  const byId = new Map<string, EventEntry>();
  let skipped = 0;
  for (const entry of decoded) {
    if (entry === undefined) continue; // 그사이 지워진 파일
    if (!entry) {
      skipped += 1;
      continue;
    }
    const prev = byId.get(entry.id);
    byId.set(entry.id, prev ? pickWinner(prev, entry) : entry);
  }
  return { entries: [...byId.values()], skipped };
}

const SETTINGS_FILE = 'daily-sync-v2-settings.json';

/**
 * 앱이 동기화한 설정의 분류 목록. 읽기만 한다. 같은 이름 파일이 여럿이면 가장 늦게 쓴 것.
 * 설정 파일이 있는데 하나도 읽을 수 없으면 기본 분류인 척하지 않고 실패한다.
 */
export async function loadCategories(getToken: GetToken): Promise<Category[]> {
  let latest: { at: number; categories: Category[] } | undefined;
  let unreadable = 0;
  let readable = 0;
  for (const f of await listEventFiles(getToken, SETTINGS_FILE)) {
    const file = await download(getToken, f.id);
    if (!file) continue;
    const raw = file.raw as { updatedAt?: string; settings?: { categories?: Partial<Category>[] } } | null | undefined;
    if (!raw || typeof raw !== 'object') {
      unreadable += 1;
      continue;
    }
    readable += 1;
    const saved = raw.settings?.categories;
    const categories = (Array.isArray(saved) ? saved : [])
      .filter((c): c is Partial<Category> & Pick<Category, 'id' | 'label' | 'colorValue'> =>
        typeof c?.id === 'string' && typeof c.label === 'string' && typeof c.colorValue === 'number')
      .map((c) => ({ id: c.id, label: c.label, colorValue: c.colorValue, locked: c.locked === true }));
    const at = Date.parse(raw.updatedAt ?? '') || 0;
    if (categories.length && (!latest || at > latest.at)) latest = { at, categories };
  }
  if (unreadable && !readable) throw new EditError('분류 설정 파일을 읽을 수 없습니다. Daily 앱에서 동기화한 뒤 다시 시도하세요.');
  return latest?.categories ?? DEFAULT_CATEGORIES;
}

const envelope = (event: Record<string, unknown>, now: Date): string =>
  JSON.stringify({ schemaVersion: 2, type: 'event', updatedAt: now.toISOString(), sourceDeviceId: DEVICE_ID, event });

/** 새 파일을 만든다. 자동 재시도하지 않는다(중복 생성 방지). */
export async function createEvent(getToken: GetToken, input: EventInput): Promise<Record<string, unknown>> {
  const now = new Date();
  const id = randomUUID();
  const category = input.category ? resolveCategory(await loadCategories(getToken), input.category) : undefined;
  const event = buildNewEvent(id, input, now, category);
  const boundary = `daily-mcp-${randomUUID()}`;
  const part = (json: string) => `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${json}\r\n`;
  const metadata = JSON.stringify({ name: `${EVENT_FILE_PREFIX}${id}${EVENT_FILE_SUFFIX}`, parents: ['appDataFolder'] });
  await driveFetch(getToken, `${UPLOAD}/v3/files?uploadType=multipart&fields=id`, {
    method: 'POST',
    headers: { 'content-type': `multipart/related; boundary=${boundary}` },
    body: `${part(metadata)}${part(envelope(event, now))}--${boundary}--\r\n`,
  });
  return event;
}

/** 내용과 그 내용에 맞는 v2 ETag를 읽는다. 맞지 않으면 undefined(다시 읽어야 함). */
async function readVersioned(getToken: GetToken, fileId: string): Promise<{ text: string; etag: string } | undefined> {
  const id = encodeURIComponent(fileId);
  const bytes = Buffer.from(await (await driveFetch(getToken, `${DRIVE}/files/${id}?alt=media`)).arrayBuffer());
  const meta = (await (await driveFetch(getToken, `${DRIVE_V2}/files/${id}?fields=etag,md5Checksum`)).json()) as {
    etag?: string;
    md5Checksum?: string;
  };
  if (!meta.etag || !meta.md5Checksum) throw new EditError('파일 버전 정보를 받지 못해 덮어쓰지 않았습니다.');
  if (meta.md5Checksum !== createHash('md5').update(bytes).digest('hex')) return undefined;
  return { text: bytes.toString('utf8'), etag: meta.etag };
}

/** 기존 일정 변경. 읽기 → 병합 → If-Match 쓰기. 충돌하면 다시 읽는다. */
export async function changeEvent(getToken: GetToken, eventId: string, change: Change): Promise<Record<string, unknown>> {
  const name = `${EVENT_FILE_PREFIX}${eventId}${EVENT_FILE_SUFFIX}`;
  if (change.kind === 'update' && change.input.category) {
    change = { ...change, category: resolveCategory(await loadCategories(getToken), change.input.category) };
  }
  for (let attempt = 0; attempt < 3; attempt += 1) {
    const files = await listEventFiles(getToken, name);
    if (files.length === 0) throw new EditError('일정을 찾지 못했습니다.');
    let winner: { fileId: string; etag: string; entry: EventEntry; event: Record<string, unknown> | null } | undefined;
    let stale = false;
    for (const f of files) {
      const v = await readVersioned(getToken, f.id);
      if (!v) {
        stale = true;
        break;
      }
      const raw = parseJson(v.text) as { event?: Record<string, unknown> };
      const entry = decodeEventFile(f.name, raw);
      // 읽을 수 없는 사본이 있으면 무엇이 최신인지 알 수 없으므로 쓰지 않는다.
      if (!entry) throw new EditError('읽을 수 없는 일정 파일이 있어 변경하지 않았습니다.');
      if (!winner || pickWinner(winner.entry, entry) === entry) {
        winner = { fileId: f.id, etag: v.etag, entry, event: raw.event ?? null };
      }
    }
    if (stale || !winner) continue;
    if (!winner.event) throw new EditError('이미 삭제된 일정입니다.');
    const now = new Date();
    const next = applyChange(winner.event, change, now);
    try {
      await driveFetch(getToken, `${UPLOAD}/v2/files/${encodeURIComponent(winner.fileId)}?uploadType=media&fields=id`, {
        method: 'PUT',
        headers: { 'content-type': 'application/json; charset=UTF-8', 'if-match': winner.etag },
        body: envelope(next, now),
      });
      return next;
    } catch (e) {
      if (e instanceof DriveError && (e.status === 412 || e.status === 404)) continue;
      throw e;
    }
  }
  throw new EditError('동시에 변경되어 저장하지 못했습니다. 다시 시도하세요.');
}
