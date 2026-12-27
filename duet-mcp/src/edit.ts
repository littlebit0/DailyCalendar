// 일정 생성·수정·삭제 규칙. 기존 일정은 원본 JSON에 바꾼 필드만 덮어써, 모르는 필드를 잃지 않는다.
import { isDate, isLmsEvent } from './events.js';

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

const addDays = (d: string, n: number): string => new Date(Date.parse(`${d}T00:00:00Z`) + n * DAY_MS).toISOString().slice(0, 10);

function instant(v: string): string {
  if (!/(Z|[+-]\d{2}:?\d{2})$/.test(v) || Number.isNaN(Date.parse(v))) {
    throw new EditError(`시각은 오프셋이 있는 ISO 8601이어야 합니다 (예: 2026-12-21T10:00:00+09:00): ${v}`);
  }
  // Date.parse는 2월 30일을 3월 2일로 넘겨 받아들인다. 다른 날에 저장하지 않게 막는다.
  if (!isDate(v.slice(0, 10))) throw new EditError(`없는 날짜입니다: ${v}`);
  return new Date(v).toISOString();
}

/** 앱 형식의 시간 필드. 종일 end는 저장 시 배타적(마지막 날 + 1). */
function allDayFields(start: string, lastDay: string): Json {
  if (!isDate(start) || !isDate(lastDay)) throw new EditError('종일 일정 날짜는 실제로 있는 날짜를 YYYY-MM-DD로 줘야 합니다.');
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

/** LMS에서 가져온 일정은 앱처럼 메모·분류·완료만 바꾼다. 나머지는 학교 값이라 다음 가져오기에서 되돌아간다. */
function assertLmsChangeAllowed(prev: Json, change: Change): void {
  if (!isLmsEvent(prev)) return;
  if (!prev.lms) throw new EditError('학교 정보가 없는 LMS 일정입니다. Daily 앱에서 LMS를 새로고침한 뒤 다시 시도하세요.');
  if (change.kind === 'delete') throw new EditError('LMS에서 가져온 일정은 지울 수 없습니다. 필요하면 완료로 표시하세요.');
  if (change.kind === 'update' && (['title', 'location', 'start', 'end', 'allDay'] as const).some((k) => change.input[k] !== undefined)) {
    throw new EditError('LMS에서 가져온 일정의 제목·장소·시각은 학교 값이라 바꿀 수 없습니다. 메모·분류·완료만 바꿀 수 있습니다.');
  }
}

/** 완료 표시와 함께 사용자가 정했다는 표시를 남긴다. 없으면 다음 LMS 가져오기가 학교 값으로 되돌린다. */
function lmsCompletion(prev: Json, completed: boolean): Json {
  if (!prev.lms) return {};
  const { manuallyCompleted: _, ...lms } = prev.lms as Json;
  return { lms: completed ? { ...lms, manuallyCompleted: true } : lms };
}

export type Change =
  | { kind: 'update'; input: EventInput; category?: Category }
  | { kind: 'delete' }
  | { kind: 'complete'; completed: boolean };

export function applyChange(prev: Json, change: Change, now: Date): Json {
  if (prev.deletedAt != null) throw new EditError('이미 삭제된 일정입니다.');
  assertNotRecurring(prev);
  assertLmsChangeAllowed(prev, change);
  const at = stamp(prev, now);
  const base: Json = { ...prev, updatedAt: at, deviceId: DEVICE_ID };
  if (change.kind === 'delete') return { ...base, deletedAt: at };
  if (change.kind === 'complete') return { ...base, completed: change.completed, ...lmsCompletion(prev, change.completed) };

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
