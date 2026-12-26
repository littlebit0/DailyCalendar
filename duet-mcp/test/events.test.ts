import { describe, expect, it } from 'vitest';
import { decodeEventFile, occurrencesInRange, pickWinner, type DailyEvent } from '../src/events.js';

const base = {
  id: 'e1', title: '회의', memo: null, location: '강의실', allDay: false,
  startAt: '2026-12-21T01:00:00.000Z', endAt: '2026-12-21T02:00:00.000Z',
  category: 'work', categoryLabel: '업무', completed: false,
  recurrenceFrequency: 'none', recurrenceInterval: 1, recurrenceUntil: null, recurrenceCount: null,
  recurrenceExcludedDatesOnly: [], recurrenceDetails: null,
  createdAt: '2026-12-01T00:00:00.000Z', updatedAt: '2026-12-02T00:00:00.000Z', deletedAt: null,
};
const file = (event: object) => ({ schemaVersion: 2, type: 'event', updatedAt: 'x', sourceDeviceId: 'd', event });

describe('decodeEventFile', () => {
  it('시각 일정을 읽는다', () => {
    const e = decodeEventFile('daily-sync-v2-event-e1.json', file(base));
    expect(e?.event?.title).toBe('회의');
    expect(e?.event?.start).toBe('2026-12-21T01:00:00.000Z');
    expect(e?.event?.category).toBe('업무');
  });
  it('종일 일정은 날짜 문자열을 쓰고 시간대로 밀리지 않는다', () => {
    const e = decodeEventFile('daily-sync-v2-event-e1.json', file({
      ...base, allDay: true, startAt: '2026-12-24T00:00:00.000', endAt: '2026-12-24T00:00:00.000',
      startDate: '2026-12-24', endDate: '2026-12-25',
    }));
    expect(e?.event?.start).toBe('2026-12-24');
    expect(e?.event?.end).toBe('2026-12-25');
  });
  it('deletedAt이 있으면 삭제 상태이고 event는 없다', () => {
    const e = decodeEventFile('daily-sync-v2-event-e1.json', file({ ...base, deletedAt: '2026-12-03T00:00:00.000Z' }));
    expect(e?.deleted).toBe(true);
    expect(e?.event).toBeNull();
  });
  it('compact 삭제 기록을 읽는다', () => {
    const e = decodeEventFile('daily-sync-v2-event-e1.json', {
      schemaVersion: 2, type: 'event', compacted: true, deletion: { id: 'e1', deletedAt: '2026-12-03T00:00:00.000Z' },
    });
    expect(e).toMatchObject({ id: 'e1', deleted: true });
  });
  it('모르는 형식은 null(건너뜀)', () => {
    expect(decodeEventFile('daily-sync-v2-event-e1.json', { schemaVersion: 3, type: 'event' })).toBeNull();
    expect(decodeEventFile('daily-sync-v2-settings.json', file(base))).toBeNull();
  });
});

describe('pickWinner', () => {
  const mk = (changedAtMs: number, deleted: boolean) => ({ id: 'e1', deleted, event: null, changedAtMs });
  it('늦은 변경이 이긴다', () => expect(pickWinner(mk(1, false), mk(2, false)).changedAtMs).toBe(2));
  it('같은 시각이면 삭제가 이긴다', () => expect(pickWinner(mk(5, false), mk(5, true)).deleted).toBe(true));
});

describe('occurrencesInRange', () => {
  const ev = (over: Partial<DailyEvent['recurrence']>, allDay = true): DailyEvent => ({
    id: 'r', title: 't', memo: null, location: null, allDay, completed: false, category: '', isLms: false, updatedAt: '',
    start: allDay ? '2026-12-01' : '2026-12-01T01:00:00.000Z', end: allDay ? '2026-12-02' : '2026-12-01T02:00:00.000Z',
    recurrence: { frequency: 'weekly', interval: 1, until: null, count: null, anchorDay: null, excludedDates: [], details: null, ...over },
  });
  it('반복 없음: 구간 밖이면 비어 있다', () => {
    expect(occurrencesInRange(ev({ frequency: 'none' }), '2026-12-02', '2027-01-01', 'UTC')).toHaveLength(0);
    expect(occurrencesInRange(ev({ frequency: 'none' }), '2026-12-01', '2026-12-02', 'UTC')).toHaveLength(1);
  });
  it('주간 반복을 펼친다', () => {
    const o = occurrencesInRange(ev({}), '2026-12-01', '2026-12-31', 'UTC');
    expect(o.map((x) => x.start)).toEqual(['2026-12-01', '2026-12-08', '2026-12-15', '2026-12-22', '2026-12-29']);
  });
  it('count·until·제외 날짜를 지킨다', () => {
    expect(occurrencesInRange(ev({ count: 2 }), '2026-12-01', '2027-01-31', 'UTC')).toHaveLength(2);
    expect(occurrencesInRange(ev({ until: '2026-12-15' }), '2026-12-01', '2027-01-31', 'UTC')).toHaveLength(3);
    expect(occurrencesInRange(ev({ excludedDates: ['2026-12-08'] }), '2026-12-01', '2026-12-16', 'UTC').map((x) => x.start))
      .toEqual(['2026-12-01', '2026-12-15']);
  });
  it('9999년을 넘는 간격이면 첫 회차만 남기고 끝낸다(#1372)', () => {
    for (const frequency of ['daily', 'weekly', 'monthly', 'yearly'] as const) {
      for (const interval of [1_000_000, 100_000_000, 9e15]) {
        for (const allDay of [true, false]) {
          const e = ev({ frequency, interval }, allDay);
          expect(occurrencesInRange(e, '2026-12-01', '2027-01-31', 'UTC')).toHaveLength(1);
          expect(occurrencesInRange(e, '2027-01-01', '2027-01-31', 'UTC')).toHaveLength(0);
        }
      }
    }
  });
  it('매월 31일은 없는 달이면 말일로 옮긴다', () => {
    const e = { ...ev({ frequency: 'monthly' }), start: '2026-01-31', end: '2026-02-01' };
    expect(occurrencesInRange(e, '2026-01-01', '2026-05-01', 'UTC').map((x) => x.start)).toEqual(['2026-01-31', '2026-02-28', '2026-03-31', '2026-04-30']);
  });
  it('시각 일정은 시간대로 날짜를 판정한다', () => {
    // 2026-12-01T16:00Z = KST 12-02 01:00
    const e = { ...ev({ frequency: 'none' }, false), start: '2026-12-01T16:00:00.000Z', end: '2026-12-01T17:00:00.000Z' };
    expect(occurrencesInRange(e, '2026-12-02', '2026-12-03', 'Asia/Seoul')).toHaveLength(1);
    expect(occurrencesInRange(e, '2026-12-02', '2026-12-03', 'UTC')).toHaveLength(0);
  });
});

describe('종일 end 배타적', () => {
  it('하루짜리 종일 일정은 다음 날 조회에 나오지 않는다', () => {
    const e = decodeEventFile('daily-sync-v2-event-e1.json', file({ ...base, allDay: true, startDate: '2026-12-24', endDate: '2026-12-25' }))!.event!;
    expect(occurrencesInRange(e, '2026-12-25', '2026-12-26', 'UTC')).toHaveLength(0);
    expect(occurrencesInRange(e, '2026-12-24', '2026-12-25', 'UTC')).toHaveLength(1);
  });
});
