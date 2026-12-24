import { getCurrentBsDate, NPT_OFFSET_MS } from '@kashyap/localization';

/** The persons columns the rule reads. */
export interface MinorFacts {
  living_status?: string | null;
  is_minor_protected?: boolean | null;
  birth_date_ad?: string | Date | null;
  birth_date_bs?: string | null;
  birth_year_bs?: number | null;
}

const DAY = /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/;
const pad = (n: number) => String(n).padStart(2, '0');

/** Born after these days means under `years` today in Nepal. A year alone is older only when it is clearly earlier. */
function cutoffs(now: Date, years = 18): { ad: string; bs: string; bsYear: number } {
  const today = new Date(now.getTime() + NPT_OFFSET_MS).toISOString().slice(0, 10);
  const bs = getCurrentBsDate(now);
  // 29 February has no counterpart in most years; 28 February is one day stricter.
  const monthDay = today.slice(4) === '-02-29' ? '-02-28' : today.slice(4);
  return {
    ad: `${Number(today.slice(0, 4)) - years}${monthDay}`,
    // Outside the calendar table nobody can be shown to be an adult by a BS date alone.
    bs: bs ? `${bs.year - years}-${pad(bs.month)}-${pad(bs.day)}` : '0000-00-00',
    bsYear: bs ? bs.year - years : 0,
  };
}

const isoDay = (value: string | Date | null | undefined): string | null =>
  value instanceof Date
    ? `${value.getFullYear()}-${pad(value.getMonth() + 1)}-${pad(value.getDate())}`
    : value?.slice(0, 10) ?? null;

/** Marked as protected, or by any recorded date possibly younger than `years`. No date and no mark: false. */
export function isProtectedOrUnder(p: MinorFacts, years: number, now: Date = new Date()): boolean {
  if (p.is_minor_protected) return true;
  const limit = cutoffs(now, years);
  const ad = isoDay(p.birth_date_ad);
  const bs = p.birth_date_bs && DAY.test(p.birth_date_bs) ? p.birth_date_bs : null;
  if (ad && ad > limit.ad) return true;
  if (bs && bs > limit.bs) return true;
  return !ad && !bs && !!p.birth_year_bs && Number(p.birth_year_bs) >= limit.bsYear;
}

/**
 * Living and under 18: marked as protected, or by any recorded date. A person without any date counts only
 * when marked. {@link livingMinorSql} is the same rule in SQL; keep the two together.
 */
export function isLivingMinor(p: MinorFacts, now: Date = new Date()): boolean {
  if (p.living_status === 'DECEASED') return false;
  return isProtectedOrUnder(p, 18, now);
}

/** `alias` is an internal SQL name. The dates are digits built above, never a request value. */
export function livingMinorSql(alias: string, now: Date = new Date()): string {
  const limit = cutoffs(now);
  const bsDay = `COALESCE(${alias}.birth_date_bs ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$', FALSE)`;
  return `(${alias}.living_status IS DISTINCT FROM 'DECEASED' AND (COALESCE(${alias}.is_minor_protected, FALSE)
    OR COALESCE(${alias}.birth_date_ad > DATE '${limit.ad}', FALSE)
    OR (${bsDay} AND ${alias}.birth_date_bs COLLATE "C" > '${limit.bs}')
    OR (${alias}.birth_date_ad IS NULL AND NOT ${bsDay} AND COALESCE(${alias}.birth_year_bs >= ${limit.bsYear}, FALSE))))`;
}

/** The same rule for the date a member gave on their own account, for a Person whose record has none. */
export function accountMinorSql(alias: string, now: Date = new Date()): string {
  const limit = cutoffs(now);
  const self = `${alias}.unlinked_profile->'personalProfile'->'birthDate'`;
  return `COALESCE((${self}->>'calendar' = 'AD' AND ${self}->>'value' COLLATE "C" > '${limit.ad}')
    OR (${self}->>'calendar' = 'BS' AND ${self}->>'value' COLLATE "C" > '${limit.bs}'), FALSE)`;
}
