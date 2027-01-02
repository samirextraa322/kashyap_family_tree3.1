import { accountPersonSql } from '../../common/family/request-place';
import { accountMinorSql, livingMinorSql } from '../../common/privacy/known-minor';
import type { DatabaseService } from '../../database/database.service';
import { FIRST_FAMILY_ID } from '../../database/repositories/families';
import { accountsWalledFrom } from '../auth';
import { type FamilyCircle, type FamilyCirclesService, PrivacyEngineService } from '../genealogy';
import { BIRTHDAY_ACTION, recipientMaySeeBirthday } from './birthday-policy';
import { isRemembranceAction } from './shraddha-eligibility';
import { type ShraddhaAudience, withinAudience } from './shraddha-policy';

/**
 * A notice about one Person (a birthday, a remembrance day): it may reach, show and point only while its reader may
 * still be told of that Person. This is the one place that asks it, for one notice and many readers when sending,
 * and for one reader and many notices when listing.
 */
export const isPersonNotice = (action: string): boolean => action === BIRTHDAY_ACTION || isRemembranceAction(action);

export interface PersonNoticeFact {
  outbox_id: string;
  account_id: string;
  person_id: string;
  family_id: string | null;
  in_family: boolean;
  /** The reader's own Person. */
  me: string | null;
  reader_minor: boolean;
  /** Null for a birthday. */
  kind: string | null;
  audience: ShraddhaAudience | null;
  dob_visibility: string;
  profile_visibility: string;
  is_minor_protected: boolean;
  birth_date_ad: string | null;
  birth_date_bs: string | null;
  birth_year_bs: number | null;
  living_status: string;
}
export type PersonSight = { circle: FamilyCircle; immediate: boolean } | undefined;

/** `source` yields outbox_id and account_id. The other arguments are internal SQL, never request values. */
export function personNoticeFactsSql(source: string, inFamily = 'TRUE', me = accountPersonSql('reader')): string {
  return `SELECT x.outbox_id, x.account_id, p.id AS person_id, p.family_id, (${inFamily}) AS in_family, mine.id AS me,
      (${accountMinorSql('reader')} OR COALESCE(${livingMinorSql('mine')}, FALSE)) AS reader_minor,
      sr.kind, sd.audience, p.dob_visibility, p.profile_visibility, p.is_minor_protected,
      p.birth_date_ad::text AS birth_date_ad, p.birth_date_bs, p.birth_year_bs, p.living_status
    FROM (${source}) x
    JOIN user_accounts reader ON reader.id = x.account_id
    LEFT JOIN (birthday_notification_recipients bnr JOIN birthday_occurrences bo ON bo.id = bnr.occurrence_id)
      ON bnr.outbox_id = x.outbox_id AND bnr.user_id = x.account_id
    LEFT JOIN shraddha_notice_recipients sr ON sr.outbox_id = x.outbox_id AND sr.user_id = x.account_id
    LEFT JOIN shraddha_days sd ON sd.id = sr.day_id
    JOIN persons p ON p.id = COALESCE(bo.person_id, sr.person_id)
    LEFT JOIN persons mine ON mine.id = ${me}`;
}

/** "In a family of theirs", as the family wall has it: with one family there is nothing to hide between families. */
export const personInFamiliesSql = (families: string): string =>
  `p.family_id = ANY(${families}) OR NOT EXISTS (SELECT 1 FROM families WHERE id <> '${FIRST_FAMILY_ID}')`;

const privacy = new PrivacyEngineService();

/** The privacy, circle and age rules of the sending, asked again with what is so now. */
function mayBeTold(fact: PersonNoticeFact, sight: PersonSight): boolean {
  if (fact.kind === null) {
    const minor = privacy.isMinorOrUncertainAge({
      is_minor_protected: fact.is_minor_protected, birth_date_ad: fact.birth_date_ad, birth_date_bs: fact.birth_date_bs ?? undefined,
      birth_year_bs: fact.birth_year_bs ?? undefined, living_status: fact.living_status as never,
    });
    return recipientMaySeeBirthday({ dobVisibility: fact.dob_visibility, profileVisibility: fact.profile_visibility, minor,
      circle: sight && sight.circle !== 'LINE' ? sight.circle : null, immediate: sight?.immediate ?? false });
  }
  // One close adult is asked for the next day; everybody else was told by the day's own audience.
  if (fact.kind === 'ASK') return !fact.reader_minor && withinAudience(sight?.circle, 'CLOSE');
  return withinAudience(sight?.circle, fact.audience ?? 'RELATIVES');
}

/** The notices among these that stay back. Without a way to know the circles, all of them do. */
export function heldNotices(
  facts: readonly PersonNoticeFact[], hiddenPersons: ReadonlySet<string>, sightOf: (fact: PersonNoticeFact) => PersonSight,
): string[] {
  return facts.filter((f) => !f.in_family || hiddenPersons.has(f.person_id) || !mayBeTold(f, sightOf(f))).map((f) => f.outbox_id);
}

/** One reader's notices. `hiddenPersons` is what branchHidden answers for the reader. */
export async function heldForReader(
  circles: FamilyCirclesService | undefined, facts: readonly PersonNoticeFact[], hiddenPersons: readonly string[],
): Promise<string[]> {
  if (!facts.length) return [];
  const me = facts[0].me;
  const mine = me && circles ? await circles.forPerson(me, true) : null;
  return heldNotices(facts, new Set(hiddenPersons), (fact) => {
    const circle = mine?.seen.get(fact.person_id);
    return circle ? { circle, immediate: mine!.immediate.has(fact.person_id) } : undefined;
  });
}

/** Of these accounts, those who may be sent this notice now. The same number of reads for one account or thousands. */
export async function personNoticeReaders(
  db: DatabaseService, circles: FamilyCirclesService | undefined, outboxId: string, accountIds: readonly string[],
): Promise<string[]> {
  if (!accountIds.length || !circles) return [];
  const facts = (await db.query<PersonNoticeFact>(
    personNoticeFactsSql('SELECT $1::uuid AS outbox_id, unnest($2::uuid[]) AS account_id'), [outboxId, accountIds])).rows;
  if (!facts.length) return [];
  const { person_id: person, audience } = facts[0];
  const walled = await accountsWalledFrom(db, accountIds, person);
  const seen = await circles.viewersOf(person, facts.flatMap((f) => f.me ?? []), undefined, { withLine: audience === 'LINE' });
  return facts.filter((f) => !walled.has(f.account_id) && mayBeTold(f, f.me ? seen.get(f.me) : undefined)).map((f) => f.account_id);
}
