import { BadRequestException } from '@nestjs/common';
import { adToBs, bsToAd, isValidBsDate } from '@kashyap/localization';
import { allowedFields, textField } from '../../common/validation/request-fields';
import { nptDateString, nptInstant, shiftCalendarDate } from './calendar-notification-time';

/**
 * SHRADDHA policy, no I/O. The day is always the one a relative typed. Nothing here works out, suggests or
 * shows a shraddha date or tithi: {@link nextRound} only decides when to ask the family again.
 */
export type ShraddhaCalendar = 'BS' | 'AD';
export type ShraddhaAudience = 'CLOSE' | 'RELATIVES' | 'LINE';

export interface ShraddhaDayInput {
  calendar: ShraddhaCalendar;
  dateAd: string;
  dateBs: string | null;
  yearBs: number;
  time: string | null;
  place: string | null;
  note: string | null;
  audience: ShraddhaAudience;
}

/** How far ahead a day may be entered. */
export const ENTRY_DAYS_AHEAD = 400;
/** Ask this long before last year's day comes round, again after a week, three people at most. */
export const ASK_DAYS_BEFORE = 30;
export const ASK_GAP_DAYS = 7;
export const ASK_LIMIT = 3;

const YMD = /^(\d{4})-(\d{2})-(\d{2})$/;
const pad = (n: number) => String(n).padStart(2, '0');

function fail(errorCode: string, message: string): never {
  throw new BadRequestException({ errorCode, message });
}

/** The civil AD day of a BS day; null when the BS day does not exist. */
export function adDayOfBs(year: number, month: number, day: number): string | null {
  const instant = bsToAd(year, month, day);
  return instant ? nptDateString(instant) : null;
}

const bsYearOfAdDay = (ymd: string): number | null => adToBs(nptInstant(ymd, 12))?.year ?? null;

function optionalText(value: unknown, label: string, max: number): string | null {
  if (value === undefined || value === null || (typeof value === 'string' && !value.trim())) return null;
  return textField(value, label, max);
}

/** The day, time, place, note and audience a relative entered. `today` is the Nepal date. */
export function parseShraddhaDay(body: unknown, today: string, extraKeys: string[] = []): ShraddhaDayInput {
  allowedFields(body, ['calendar', 'date', 'time', 'place', 'note', 'audience', ...extraKeys]);
  const input = body as Record<string, unknown>;
  const calendar = input.calendar;
  if (calendar !== 'BS' && calendar !== 'AD') return fail('SHRADDHA_INVALID_DATE', 'Choose the date in the BS or AD calendar');
  const parts = typeof input.date === 'string' ? YMD.exec(input.date) : null;
  if (!parts) return fail('SHRADDHA_INVALID_DATE', 'The date must be written as YYYY-MM-DD');
  const [, y, m, d] = parts.map(Number);
  let dateAd: string;
  let yearBs: number | null;
  if (calendar === 'BS') {
    const ad = isValidBsDate(y, m, d) ? adDayOfBs(y, m, d) : null;
    if (!ad) return fail('SHRADDHA_INVALID_DATE', 'That day is not in the Nepali calendar');
    dateAd = ad;
    yearBs = y;
  } else {
    dateAd = input.date as string;
    if (shiftCalendarDate(dateAd, 0) !== dateAd) return fail('SHRADDHA_INVALID_DATE', 'That is not a real date');
    yearBs = bsYearOfAdDay(dateAd);
  }
  if (dateAd < today || dateAd > shiftCalendarDate(today, ENTRY_DAYS_AHEAD)) {
    return fail('SHRADDHA_DATE_OUT_OF_RANGE', 'Enter a day that is today or still to come, within the next year');
  }
  if (yearBs === null) return fail('SHRADDHA_INVALID_DATE', 'That day is not in the Nepali calendar');
  const time = optionalText(input.time, 'Time', 5);
  if (time !== null && !/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) return fail('SHRADDHA_INVALID_TIME', 'The time must be HH:MM');
  const audience = input.audience ?? 'RELATIVES';
  if (audience !== 'CLOSE' && audience !== 'RELATIVES' && audience !== 'LINE') return fail('SHRADDHA_INVALID_AUDIENCE', 'Choose who sees it');
  return {
    calendar, dateAd, dateBs: calendar === 'BS' ? (input.date as string) : null, yearBs, time,
    place: optionalText(input.place, 'Place', 200), note: optionalText(input.note, 'Note', 500), audience,
  };
}

/**
 * The first time the entered month and day come round again, in the calendar the relative used, on or after
 * `today`. Only the moment to ask the family; never shown. A shorter month uses its last day.
 */
export function nextRound(entry: { calendar: ShraddhaCalendar; dateAd: string; dateBs: string | null }, today: string): string | null {
  const [year, month, day] = (entry.calendar === 'BS' ? entry.dateBs! : entry.dateAd).split('-').map(Number);
  for (let k = 1; k <= 5; k++) {
    let found: string | null = null;
    for (let back = 0; back < 4 && !found; back++) {
      if (entry.calendar === 'BS') {
        found = adDayOfBs(year + k, month, day - back);
      } else {
        const candidate = `${year + k}-${pad(month)}-${pad(day - back)}`;
        if (shiftCalendarDate(candidate, 0) === candidate) found = candidate;
      }
    }
    if (!found) return null;
    if (found >= today) return found;
  }
  return null;
}

/** The BS year a coming round belongs to. */
export const roundYearBs = (round: string): number | null => bsYearOfAdDay(round);

/** Who hears of a day: the circle in which the viewer sees the person must be inside the chosen audience. */
export function withinAudience(circle: ShraddhaAudience | null | undefined, audience: ShraddhaAudience): boolean {
  if (!circle) return false;
  if (audience === 'CLOSE') return circle === 'CLOSE';
  if (audience === 'RELATIVES') return circle !== 'LINE';
  return true;
}

export const daysBetween = (from: string, to: string): number =>
  (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000;
