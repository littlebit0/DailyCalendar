// 일정 생성·수정·삭제 규칙. 기존 일정은 원본 JSON에 바꾼 필드만 덮어써, 모르는 필드를 잃지 않는다.
export const DEVICE_ID = 'mcp-duet';

export class EditError extends Error {}

type Json = Record<string, unknown>;

/** 종일: date(YYYY-MM-DD), endDate는 마지막 날(포함). 시각: 오프셋이 붙은 ISO 8601. */
export interface EventInput {
  title?: string;
  memo?: string | null;
  location?: string | null;
  allDay?: boolean;
  start?: string;
  end?: string;
  /** 앱의 분류 이름 또는 ID. */
  category?: string;
}

export interface Category {
  id: string;
  label: string;
  colorValue: number;
  locked: boolean;
}

/** 설정 파일이 없을 때 쓰는 앱 기본 분류. */
export const DEFAULT_CATEGORIES: Category[] = [
  { id: 'basic', label: '기본', colorValue: 0xff2563eb, locked: false },
  { id: 'holiday', label: '공휴일', colorValue: 0xffef4444, locked: true },
];

/** 일정에 쓸 수 있는 분류. 잠긴 분류(공휴일)는 앱이 공휴일로만 다룬다. */
export const usableCategories = (categories: Category[]): Category[] => categories.filter((c) => !c.locked && c.id !== 'holiday');

export function resolveCategory(categories: Category[], name: string): Category {
  const n = name.trim();
  const usable = usableCategories(categories);
  const hit = usable.find((c) => c.label === n) ?? usable.find((c) => c.id === n);
  if (!hit) throw new EditError(`없거나 쓸 수 없는 분류입니다. 가능한 분류: ${usable.map((c) => c.label).join(', ')}`);
  return hit;
}

const categoryFields = (c: Category): Json => ({
  category: c.id,
  categoryLabel: c.label,
  categoryLocked: c.locked,
  colorValue: c.colorValue,
});

const DAY_MS = 86_400_000;

function isDate(v: string): boolean {
  return /^\d{4}-\d{2}-\d{2}$/.test(v) && new Date(`${v}T00:00:00Z`).toISOString().startsWith(v);
}
const addDays = (d: string, n: number): string => new Date(Date.parse(`${d}T00:00:00Z`) + n * DAY_MS).toISOString().slice(0, 10);

function instant(v: string): string {
  if (!/(Z|[+-]\d{2}:?\d{2})$/.test(v) || Number.isNaN(Date.parse(v))) {
    throw new EditError(`시각은 오프셋이 있는 ISO 8601이어야 합니다 (예: 2026-12-21T10:00:00+09:00): ${v}`);
  }
  return new Date(v).toISOString();
}

/** 앱 형식의 시간 필드. 종일 end는 저장 시 배타적(마지막 날 + 1). */
function allDayFields(start: string, lastDay: string): Json {
  if (!isDate(start) || !isDate(lastDay)) throw new EditError('종일 일정 날짜는 YYYY-MM-DD입니다.');
  if (lastDay < start) throw new EditError('끝 날짜가 시작 날짜보다 빠릅니다.');
  const endExclusive = addDays(lastDay, 1);
  return {
    allDay: true,
    startDate: start,
    endDate: endExclusive,
    startAt: `${start}T00:00:00.000`,
    endAt: `${endExclusive}T00:00:00.000`,
  };
}

function timedFields(start: string, end: string): Json {
  const s = instant(start);
  const e = instant(end);
  if (e < s) throw new EditError('끝 시각이 시작 시각보다 빠릅니다.');
  return { allDay: false, startAt: s, endAt: e };
}

function cleanTitle(t: string): string {
  const v = t.trim();
  if (!v) throw new EditError('제목이 비어 있습니다.');
  return v;
}

export function buildNewEvent(id: string, input: EventInput, now: Date, category = DEFAULT_CATEGORIES[0]!): Json {
  if (!input.title || !input.start) throw new EditError('title과 start가 필요합니다.');
  const allDay = input.allDay ?? isDate(input.start);
  const time = allDay
    ? allDayFields(input.start, input.end ?? input.start)
    : timedFields(input.start, input.end ?? new Date(Date.parse(instant(input.start)) + 3_600_000).toISOString());
  const at = now.toISOString();
  return {
    id,
    title: cleanTitle(input.title),
    memo: input.memo ?? null,
    location: input.location ?? null,
    url: null,
    weather: null,
    ...time,
    ...categoryFields(category),
    reminderMinutesBefore: null,
    reminderMinutesBeforeList: [],
    recurrenceFrequency: 'none',
    recurrenceInterval: 1,
    recurrenceUntil: null,
    recurrenceUntilDate: null,
    recurrenceExcludedDatesOnly: [],
    recurrenceCount: null,
    recurrenceAnchorDay: null,
    recurrenceDetails: null,
    recurrenceExcludedDates: [],
    createdAt: at,
    updatedAt: at,
    deletedAt: null,
    deviceId: DEVICE_ID,
    showDday: false,
    completed: false,
    alarmEnabled: false,
    allDayAlarmMinutes: 540,
  };
}

/** 앱은 가장 늦은 시각이 이긴다. 다른 기기 시계가 빨라도 이번 변경이 지지 않게 한다. */
function stamp(prev: Json, now: Date): string {
  const latest = ['createdAt', 'updatedAt', 'deletedAt']
    .map((k) => (typeof prev[k] === 'string' ? Date.parse(prev[k] as string) : NaN))
    .filter((n) => !Number.isNaN(n));
  return new Date(Math.max(now.getTime(), ...latest.map((n) => n + 1))).toISOString();
}

function assertNotRecurring(prev: Json): void {
  const f = prev.recurrenceFrequency;
  if (typeof f === 'string' && f !== 'none' && f !== '') {
    throw new EditError('반복 일정은 아직 MCP에서 바꿀 수 없습니다. 앱에서 수정하세요.');
  }
}

export type Change =
  | { kind: 'update'; input: EventInput; category?: Category }
  | { kind: 'delete' }
  | { kind: 'complete'; completed: boolean };

export function applyChange(prev: Json, change: Change, now: Date): Json {
  if (prev.deletedAt != null) throw new EditError('이미 삭제된 일정입니다.');
  assertNotRecurring(prev);
  const at = stamp(prev, now);
  const base: Json = { ...prev, updatedAt: at, deviceId: DEVICE_ID };
  if (change.kind === 'delete') return { ...base, deletedAt: at };
  if (change.kind === 'complete') return { ...base, completed: change.completed };

  const i = change.input;
  if (i.title !== undefined) base.title = cleanTitle(i.title);
  if (i.memo !== undefined) base.memo = i.memo;
  if (i.location !== undefined) base.location = i.location;
  if (change.category) Object.assign(base, categoryFields(change.category));
  if (i.start === undefined && i.end === undefined && i.allDay === undefined) return base;

  const wasAllDay = prev.allDay === true;
  const allDay = i.allDay ?? wasAllDay;
  if (allDay !== wasAllDay && (i.start === undefined || i.end === undefined)) {
    throw new EditError('종일 여부를 바꿀 때는 start와 end가 모두 필요합니다.');
  }
  if (allDay) {
    const oldStart = String(prev.startDate ?? prev.startAt).slice(0, 10);
    const oldLast = addDays(String(prev.endDate ?? prev.endAt).slice(0, 10), -1);
    const start = i.start ?? oldStart;
    // start만 바꾸면 기간(일수)을 유지한다.
    const last = i.end ?? (i.start && isDate(i.start) ? addDays(i.start, Math.round((Date.parse(oldLast) - Date.parse(oldStart)) / DAY_MS)) : oldLast);
    return { ...base, ...allDayFields(start, last) };
  }
  const start = i.start ?? String(prev.startAt);
  const end = i.end ?? (i.start
    ? new Date(Date.parse(instant(i.start)) + (Date.parse(String(prev.endAt)) - Date.parse(String(prev.startAt)))).toISOString()
    : String(prev.endAt));
  const fields = timedFields(start, end);
  delete base.startDate;
  delete base.endDate;
  return { ...base, ...fields };
}
