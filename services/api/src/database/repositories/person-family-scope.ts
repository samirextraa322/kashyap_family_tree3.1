import { getCurrentBsDate, NPT_OFFSET_MS } from '@kashyap/localization';
import { literalSearchPattern } from '../../modules/genealogy/search-normalization';

/** True when one of the Person's own names matches, and nothing else about them. SQL uses `p` for `persons`. */
export function nameMatchCondition(query: string, params: unknown[]): string {
  const likeAt = params.push(literalSearchPattern(query));
  const queryAt = params.push(query);
  const name = `lower(btrim(regexp_replace(normalize(fn.full_name, NFKC), '[[:space:]]+', ' ', 'g')))`;
  return `EXISTS (SELECT 1 FROM person_names fn WHERE fn.person_id = p.id
      AND (${name} LIKE $${likeAt} OR similarity(${name}, $${queryAt}) >= 0.3))`;
}

/**
 * JOIN-CODE: which extra Persons an account outside the tree may search when a relative invited it.
 * Only those within the inviter's family (`ids`), PUBLIC or VERIFIED_COMMUNITY, living, not archived or
 * redacted, and not a minor by any recorded date. Only their names may match `query`: the general candidate
 * search also matches village and birth place, which would let those be probed. SQL uses `p` for `persons`.
 */
export function familyScopeCondition(ids: string[], query: string, params: unknown[], now: Date = new Date()): string {
  const today = new Date(now.getTime() + NPT_OFFSET_MS).toISOString().slice(0, 10);
  // 29 February has no counterpart 18 years earlier; 28 February is one day stricter, as in known-minor.
  const monthDay = today.slice(4) === '-02-29' ? '-02-28' : today.slice(4);
  const adultBorn = `${Number(today.slice(0, 4)) - 18}${monthDay}`;
  const bs = getCurrentBsDate(now);
  // A birth year alone is adult only when the difference is more than 18; unknown calendar: none.
  const minorFromBsYear = bs ? bs.year - 18 : 0;
  const idsAt = params.push(ids);
  const adAt = params.push(adultBorn);
  const bsAt = params.push(minorFromBsYear);
  const self = `a.unlinked_profile->'personalProfile'->'birthDate'`;
  return `p.id = ANY($${idsAt}::uuid[])
    AND p.profile_visibility IN ('PUBLIC', 'VERIFIED_COMMUNITY')
    AND p.is_archived = FALSE AND p.privacy_redacted_at IS NULL AND p.living_status = 'LIVING'
    AND p.is_minor_protected IS NOT TRUE
    AND ${nameMatchCondition(query, params)}
    AND (p.birth_date_ad IS NULL OR p.birth_date_ad <= $${adAt}::date)
    AND (p.birth_date_ad IS NOT NULL OR p.birth_year_bs IS NULL OR p.birth_year_bs < $${bsAt}::int)
    AND NOT EXISTS (SELECT 1 FROM user_accounts a WHERE a.id = p.claimed_user_id AND (
      (${self}->>'calendar' = 'AD' AND ${self}->>'value' > $${adAt}::text)
      OR (${self}->>'calendar' = 'BS' AND left(${self}->>'value', 4) >= $${bsAt}::int::text)))`;
}
