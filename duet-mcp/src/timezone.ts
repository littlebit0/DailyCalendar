// 시간대 이름(IANA)으로 현지 시각을 계산한다. 서머타임이 바뀌어도 앱처럼 현지 시각을 지킨다.

const DAY_MS = 86_400_000;
const formatters = new Map<string, Intl.DateTimeFormat>();

function formatter(timeZone: string): Intl.DateTimeFormat {
  let f = formatters.get(timeZone);
  if (!f) {
    f = new Intl.DateTimeFormat('en-US', {
      timeZone, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric',
    });
    formatters.set(timeZone, f);
  }
  return f;
}

export function isTimeZone(name: string): boolean {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: name });
    return true;
  } catch {
    return false;
  }
}

function offsetAt(utcMs: number, timeZone: string): number {
  const p = Object.fromEntries(formatter(timeZone).formatToParts(utcMs).map((x) => [x.type, Number(x.value)]));
  return Date.UTC(p.year!, p.month! - 1, p.day!, p.hour!, p.minute!, p.second!) - Math.floor(utcMs / 1000) * 1000;
}

/** 현지 시계가 가리키는 값을 UTC처럼 적은 ms. */
export const toWallMs = (utcMs: number, timeZone: string): number => utcMs + offsetAt(utcMs, timeZone);

/** toWallMs의 반대. 서머타임으로 두 번 있는 시각은 앞의 것, 없는 시각은 전환 전 기준으로 센다(DST로 한 시간 뒤). */
export function fromWallMs(wallMs: number, timeZone: string): number {
  const before = wallMs - offsetAt(wallMs - DAY_MS, timeZone);
  if (toWallMs(before, timeZone) === wallMs) return before;
  const after = wallMs - offsetAt(wallMs + DAY_MS, timeZone);
  return toWallMs(after, timeZone) === wallMs ? after : before;
}
