/** Freeze civil-date policy while leaving network/database timers running. Restore with jest.useRealTimers(). */
export function freezeDate(instant: string): void {
  jest.useFakeTimers({ doNotFake: [
    'hrtime', 'nextTick', 'performance', 'queueMicrotask', 'setImmediate', 'clearImmediate',
    'setInterval', 'clearInterval', 'setTimeout', 'clearTimeout',
  ] });
  jest.setSystemTime(new Date(instant));
}

/** Gregorian birthday fixture, clamped rather than inventing February 29 in a non-leap year. */
export function yearsBefore(years: number, day: Date): string {
  const year = day.getUTCFullYear() - years;
  const month = day.getUTCMonth();
  const last = new Date(Date.UTC(year, month + 1, 0)).getUTCDate();
  return `${year}-${String(month + 1).padStart(2, '0')}-${String(Math.min(day.getUTCDate(), last)).padStart(2, '0')}`;
}

/** A date just before/on/after the age cutoff, on the Nepal day; valid even around leap day. */
export function birthDateAtAge(years: number, daysAfterCutoff: number, now: Date = new Date()): string {
  const wall = new Date(now.getTime() + 345 * 60_000);
  const cutoff = yearsBefore(years, wall);
  return new Date(Date.parse(`${cutoff}T00:00:00Z`) + daysAfterCutoff * 86_400_000).toISOString().slice(0, 10);
}
