// Daily v2 일정 파일 해석. 기준: lib/core/sync/google_drive_sync_service.dart (_eventToJson/_eventFromJson).
import { fromDayNumber, occurrenceStartDays, parseDetails, toDayNumber, type Recurrence } from './recurrence.js';
import { fromWallMs, toWallMs } from './timezone.js';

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
  recurrence: Recurrence;
  /** LMS에서 가져온 일정. 학교·계정 식별 값은 내보내지 않는다. */
  isLms: boolean;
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

/** 실제로 있는 날짜(YYYY-MM-DD)인지. */
export function isDate(v: string): boolean {
  const t = /^\d{4}-\d{2}-\d{2}$/.test(v) ? Date.parse(`${v}T00:00:00Z`) : NaN;
  return !Number.isNaN(t) && new Date(t).toISOString().startsWith(v);
}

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
  const d = str(v)?.slice(0, 10) ?? '';
  return isDate(d) ? d : null;
}

/** 옛 앱이 lms 정보를 빠뜨리고 저장해도 ID로 알 수 있다. */
export function isLmsEvent(e: Json): boolean {
  return asObj(e.lms) !== null || (str(e.id)?.startsWith('lms:') ?? false);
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
  const instant = (v: unknown): string | null => (ms(v) === null ? null : str(v));
  const start = allDay ? dateOnly(e.startDate ?? e.startAt) : instant(e.startAt);
  const end = allDay ? dateOnly(e.endDate ?? e.endAt) : instant(e.endAt);
  const createdAt = ms(e.createdAt);
  const updatedAt = ms(e.updatedAt);
  if (!start || !end || createdAt === null || updatedAt === null) return null;
  const deletedAt = ms(e.deletedAt);
  const changedAtMs = Math.max(createdAt, updatedAt, deletedAt ?? 0);

  const freq = str(e.recurrenceFrequency);
  const frequency = (['daily', 'weekly', 'monthly', 'yearly'] as const).find((f) => f === freq) ?? 'none';
  // 날짜 전용 필드가 없는 옛 파일은 시각으로 두고, 펼칠 때 사용자 시간대의 날짜로 바꾼다.
  const excluded = (Array.isArray(e.recurrenceExcludedDatesOnly)
    ? e.recurrenceExcludedDatesOnly.map(dateOnly)
    : Array.isArray(e.recurrenceExcludedDates)
      ? e.recurrenceExcludedDates.map(instant)
      : []
  ).filter((d): d is string => d !== null);
  const until = 'recurrenceUntilDate' in e ? dateOnly(e.recurrenceUntilDate) : instant(e.recurrenceUntil);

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
      until,
      count: typeof e.recurrenceCount === 'number' ? e.recurrenceCount : null,
      anchorDay: typeof e.recurrenceAnchorDay === 'number' ? e.recurrenceAnchorDay : null,
      excludedDates: excluded,
      details: parseDetails(e.recurrenceDetails),
    },
    isLms: isLmsEvent(e),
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

/** [from, to) 구간(YYYY-MM-DD, timeZone의 날짜)과 겹치는 발생분. */
export function occurrencesInRange(event: DailyEvent, from: string, to: string, timeZone: string): Occurrence[] {
  const wallMs = (iso: string): number => toWallMs(Date.parse(iso), timeZone);
  const dayOf = (v: string): number => (v.length === 10 ? toDayNumber(v) : Math.floor(wallMs(v) / DAY_MS));
  const startDay = dayOf(event.start);
  const length = Date.parse(event.end) - Date.parse(event.start);
  const occurrenceOn = (day: number): Occurrence => {
    if (day === startDay) return { event, start: event.start, end: event.end };
    if (event.allDay) {
      return { event, start: fromDayNumber(day), end: fromDayNumber(toDayNumber(event.end) + day - startDay) };
    }
    // 앱처럼 현지 시작 시각과 실제 길이를 지킨다.
    const start = fromWallMs(wallMs(event.start) + (day - startDay) * DAY_MS, timeZone);
    return { event, start: new Date(start).toISOString(), end: new Date(start + length).toISOString() };
  };
  /** 걸치는 마지막 날. 종일 end와 자정에 끝나는 시각 일정의 다음 날은 들어가지 않는다. */
  const lastDayOf = (o: Occurrence): number => {
    if (o.end <= o.start) return dayOf(o.start);
    return event.allDay ? toDayNumber(o.end) - 1 : Math.floor((wallMs(o.end) - 1) / DAY_MS);
  };

  const fromDay = toDayNumber(from);
  const toDay = toDayNumber(to);
  const r = event.recurrence;
  // 하루 더 앞에서 시작해, 서머타임으로 끝나는 날이 밀린 회차도 아래에서 걸러 낸다.
  const firstDay = fromDay - Math.max(0, Math.ceil(length / DAY_MS)) - 1;
  const days =
    r.frequency === 'none'
      ? [startDay]
      : occurrenceStartDays(
          startDay,
          {
            ...r,
            until: r.until && fromDayNumber(dayOf(r.until)),
            excludedDates: r.excludedDates.map((d) => fromDayNumber(dayOf(d))),
          },
          firstDay,
          toDay,
        );
  return Array.from(days, occurrenceOn).filter((o) => dayOf(o.start) < toDay && lastDayOf(o) >= fromDay);
}
