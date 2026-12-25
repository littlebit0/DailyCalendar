// Daily v2 일정 파일 해석. 기준: lib/core/sync/google_drive_sync_service.dart (_eventToJson/_eventFromJson).

export const EVENT_FILE_PREFIX = 'daily-sync-v2-event-';
export const EVENT_FILE_SUFFIX = '.json';

export interface DailyEvent {
  id: string;
  title: string;
  memo: string | null;
  location: string | null;
  allDay: boolean;
  /** 종일: YYYY-MM-DD. 시각 일정: UTC ISO 8601. */
  start: string;
  end: string;
  category: string;
  completed: boolean;
  recurrence: {
    frequency: 'none' | 'daily' | 'weekly' | 'monthly' | 'yearly';
    interval: number;
    until: string | null;
    count: number | null;
    excludedDates: string[];
    /** recurrenceDetails가 있으면 이 서버는 해석하지 못한다. */
    hasUnsupportedDetails: boolean;
  };
  updatedAt: string;
}

export interface EventEntry {
  id: string;
  /** 삭제 tombstone이면 true. */
  deleted: boolean;
  event: DailyEvent | null;
  /** createdAt/updatedAt/deletedAt 중 가장 늦은 UTC 시각(ms). */
  changedAtMs: number;
}

export function eventIdFromFileName(name: string): string | null {
  if (!name.startsWith(EVENT_FILE_PREFIX) || !name.endsWith(EVENT_FILE_SUFFIX)) return null;
  return name.slice(EVENT_FILE_PREFIX.length, name.length - EVENT_FILE_SUFFIX.length);
}

type Json = Record<string, unknown>;

function asObj(v: unknown): Json | null {
  return v && typeof v === 'object' && !Array.isArray(v) ? (v as Json) : null;
}
function str(v: unknown): string | null {
  return typeof v === 'string' ? v : null;
}
function ms(v: unknown): number | null {
  const s = str(v);
  if (!s) return null;
  const t = Date.parse(s);
  return Number.isNaN(t) ? null : t;
}
function dateOnly(v: unknown): string | null {
  const m = /^(\d{4}-\d{2}-\d{2})/.exec(str(v) ?? '');
  return m ? m[1]! : null;
}

/** 파일 하나를 해석한다. 읽을 수 없는 형식이면 null(건너뜀, 덮어쓰지 않음). */
export function decodeEventFile(fileName: string, raw: unknown): EventEntry | null {
  const id = eventIdFromFileName(fileName);
  const root = asObj(raw);
  if (!id || !root || root.schemaVersion !== 2 || root.type !== 'event') return null;

  const deletion = asObj(root.deletion);
  if (root.compacted === true && deletion) {
    const at = ms(deletion.deletedAt);
    return { id: str(deletion.id) ?? id, deleted: true, event: null, changedAtMs: at ?? 0 };
  }

  const e = asObj(root.event);
  if (!e) return null;
  const eventId = str(e.id) ?? id;
  const allDay = e.allDay === true;
  const start = allDay ? dateOnly(e.startDate ?? e.startAt) : str(e.startAt);
  const end = allDay ? dateOnly(e.endDate ?? e.endAt) : str(e.endAt);
  const createdAt = ms(e.createdAt);
  const updatedAt = ms(e.updatedAt);
  if (!start || !end || createdAt === null || updatedAt === null) return null;
  const deletedAt = ms(e.deletedAt);
  const changedAtMs = Math.max(createdAt, updatedAt, deletedAt ?? 0);

  const freq = str(e.recurrenceFrequency);
  const frequency = (['daily', 'weekly', 'monthly', 'yearly'] as const).find((f) => f === freq) ?? 'none';
  const excluded = Array.isArray(e.recurrenceExcludedDatesOnly)
    ? (e.recurrenceExcludedDatesOnly as unknown[]).map(dateOnly).filter((d): d is string => d !== null)
    : [];
  const untilDate = 'recurrenceUntilDate' in e ? dateOnly(e.recurrenceUntilDate) : dateOnly(e.recurrenceUntil);

  const event: DailyEvent = {
    id: eventId,
    title: str(e.title) ?? '',
    memo: str(e.memo),
    location: str(e.location),
    allDay,
    start,
    end,
    category: str(e.categoryLabel) ?? str(e.category) ?? '',
    completed: e.completed === true,
    recurrence: {
      frequency,
      interval: typeof e.recurrenceInterval === 'number' && e.recurrenceInterval > 0 ? e.recurrenceInterval : 1,
      until: untilDate,
      count: typeof e.recurrenceCount === 'number' ? e.recurrenceCount : null,
      excludedDates: excluded,
      hasUnsupportedDetails: e.recurrenceDetails != null,
    },
    updatedAt: new Date(updatedAt).toISOString(),
  };
  return { id: eventId, deleted: deletedAt !== null, event: deletedAt !== null ? null : event, changedAtMs };
}

/** 같은 ID의 파일이 여럿이면(동시 최초 생성) 가장 늦은 변경이 이긴다. 같으면 삭제가 이긴다. */
export function pickWinner(a: EventEntry, b: EventEntry): EventEntry {
  if (a.changedAtMs !== b.changedAtMs) return a.changedAtMs > b.changedAtMs ? a : b;
  if (a.deleted !== b.deleted) return a.deleted ? a : b;
  return a;
}

export interface Occurrence {
  event: DailyEvent;
  /** 이번 발생분의 시작/끝. 형식은 event.allDay에 따른다. */
  start: string;
  end: string;
}

const DAY_MS = 86_400_000;

function addDaysDate(ymd: string, days: number): string {
  return new Date(Date.parse(`${ymd}T00:00:00Z`) + days * DAY_MS).toISOString().slice(0, 10);
}

function addMonthsDate(ymd: string, months: number, anchorDay: number): string | null {
  const [y, m] = ymd.split('-').map(Number) as [number, number, number];
  const total = y * 12 + (m - 1) + months;
  const ny = Math.floor(total / 12);
  const nm = (total % 12) + 1;
  const last = new Date(Date.UTC(ny, nm, 0)).getUTCDate();
  if (anchorDay > last) return null; // 앱과 같이 없는 날짜는 건너뛴다(추정, 앱 규칙 미확인).
  return `${ny}-${String(nm).padStart(2, '0')}-${String(anchorDay).padStart(2, '0')}`;
}

/** [from, to) 구간(YYYY-MM-DD, 사용자 시간대 기준 날짜)과 겹치는 발생분. */
export function occurrencesInRange(event: DailyEvent, from: string, to: string, tzOffsetMinutes = 0): Occurrence[] {
  const dayOf = (iso: string): string =>
    event.allDay ? iso : new Date(Date.parse(iso) + tzOffsetMinutes * 60_000).toISOString().slice(0, 10);
  const baseStartDay = dayOf(event.start);
  const baseEndDay = dayOf(event.end);
  // 종일 end는 배타적이라 마지막 날은 하루 앞이다.
  const spanDays = Math.max(0, Math.round((Date.parse(baseEndDay) - Date.parse(baseStartDay)) / DAY_MS) - (event.allDay ? 1 : 0));
  const shift = (days: number): Occurrence => {
    if (event.allDay) {
      return { event, start: addDaysDate(event.start, days), end: addDaysDate(event.end, days) };
    }
    return {
      event,
      start: new Date(Date.parse(event.start) + days * DAY_MS).toISOString(),
      end: new Date(Date.parse(event.end) + days * DAY_MS).toISOString(),
    };
  };
  const overlaps = (startDay: string): boolean => startDay < to && addDaysDate(startDay, spanDays) >= from;

  const r = event.recurrence;
  if (r.frequency === 'none') {
    return overlaps(baseStartDay) ? [shift(0)] : [];
  }

  const out: Occurrence[] = [];
  const excluded = new Set(r.excludedDates);
  const anchorDay = Number(baseStartDay.slice(8, 10));
  // 9999년을 넘는 간격이면 날짜를 만들 수 없으므로 거기서 끝낸다(#1372).
  const years = 9998 - Number(baseStartDay.slice(0, 4));
  const maxSteps = years * { daily: 365, weekly: 52, monthly: 12, yearly: 1 }[r.frequency];
  for (let i = 0; i < 5000; i += 1) {
    if (r.count !== null && i >= r.count) break;
    if (i * r.interval > maxSteps) break;
    let startDay: string | null;
    let dayShift: number;
    if (r.frequency === 'daily' || r.frequency === 'weekly') {
      dayShift = i * r.interval * (r.frequency === 'weekly' ? 7 : 1);
      startDay = addDaysDate(baseStartDay, dayShift);
    } else {
      const months = i * r.interval * (r.frequency === 'yearly' ? 12 : 1);
      startDay = addMonthsDate(baseStartDay, months, anchorDay);
      dayShift = startDay ? Math.round((Date.parse(startDay) - Date.parse(baseStartDay)) / DAY_MS) : 0;
    }
    if (startDay === null) continue;
    if (startDay >= to) break;
    if (r.until && startDay > r.until) break;
    if (excluded.has(startDay)) continue;
    if (overlaps(startDay)) out.push(shift(dayShift));
  }
  return out;
}
