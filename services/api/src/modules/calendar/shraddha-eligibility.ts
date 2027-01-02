import { envOn } from '../../platform/config/env-read';
import { familySqlScopeEnabled } from '../../common/family/request-place';
/**
 * SHRADDHA notices: what they are called and when a stored one may still be delivered or opened.
 * The family-circle check needs the graph and is done by ShraddhaService; this is the rest.
 */
export const shraddhaRemindersEnabled = (env: NodeJS.ProcessEnv = process.env) => envOn('SHRADDHA_REMINDERS_ENABLED', env);

export const REMEMBRANCE_ACTIONS = ['REMEMBRANCE_WEEK', 'REMEMBRANCE_DAY', 'REMEMBRANCE_CHANGED', 'REMEMBRANCE_ASK'] as const;
export const isRemembranceAction = (action: string | null | undefined): boolean =>
  (REMEMBRANCE_ACTIONS as readonly string[]).includes(action ?? '');

/** Name-free: the same line on a lock screen, in an SMS and in the stored notice. */
export const REMEMBRANCE_MESSAGE = 'परिवारमा सम्झनाको दिन आउँदै छ। (A family remembrance is coming up)';

/** The persons a remembrance may exist for. Set back to living, everything hides. `alias` is an internal SQL name. */
export function remembrancePerson(alias = 'p'): string {
  return `${alias}.living_status='DECEASED' AND ${alias}.is_archived=FALSE AND ${alias}.privacy_redacted_at IS NULL`;
}

const NPT_TODAY = `(clock_timestamp() AT TIME ZONE 'Asia/Kathmandu')::date`;

/** Alias arguments are internal SQL identifiers, never request values. */
export function remembranceNoticeStillValid(outboxId: string, userId: string, today: string = NPT_TODAY, activeFamilyCheck?: (family: string) => string): string {
  if (!shraddhaRemindersEnabled()) return 'FALSE';
  const familyCheck = familySqlScopeEnabled()
    ? `AND ${activeFamilyCheck ? activeFamilyCheck('sp.family_id') : `EXISTS(SELECT 1 FROM family_memberships live_place WHERE live_place.account_id=${userId} AND live_place.family_id=sp.family_id AND live_place.status='ACTIVE')`}`
    : '';
  return `EXISTS(SELECT 1 FROM shraddha_notice_recipients sr
    JOIN persons sp ON sp.id=sr.person_id
    JOIN shraddha_people ss ON ss.person_id=sp.id AND ss.remember
    LEFT JOIN shraddha_days sd ON sd.id=sr.day_id
    WHERE sr.outbox_id=${outboxId} AND sr.user_id=${userId} AND ${remembrancePerson('sp')}
      ${familyCheck}
      AND CASE
        WHEN sr.kind='ASK' THEN NOT EXISTS(SELECT 1 FROM shraddha_days n WHERE n.person_id=sp.id AND n.date_ad>=${today})
        WHEN sr.kind='CHANGED' THEN sd.date_ad>=${today}
        ELSE sd.date_ad>${today} AND sr.marker=to_char(sd.date_ad,'YYYY-MM-DD')
      END)`;
}
