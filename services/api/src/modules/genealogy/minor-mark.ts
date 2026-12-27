import type { PoolClient } from 'pg';
import type { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { minorFromBirthFacts } from './link-eligibility';

/**
 * The child mark (persons.is_minor_protected) after a correction of the recorded birth facts or of whether
 * somebody is living. It is set when a living person is by any recorded fact certainly under 18, and lifted only
 * when every recorded fact says certainly 18 or older and nothing on record says to keep it. An unknown or border
 * age changes nothing.
 */

interface Stored {
  living_status: string;
  is_minor_protected: boolean;
  birth_date_ad: string | null;
  birth_date_bs: string | null;
  birth_year_bs: number | null;
  unlinked_profile: unknown;
}

/** One answer for each recorded fact. A year that only repeats a recorded full date is not asked again. */
function answers(p: Stored): Array<boolean | null> {
  const found: Array<boolean | null> = [];
  const year = p.birth_year_bs === null ? null : Number(p.birth_year_bs);
  const fullBs = p.birth_date_bs && /^\d{4}-\d{2}-\d{2}$/.test(p.birth_date_bs) ? p.birth_date_bs : null;
  if (p.birth_date_ad) found.push(minorFromBirthFacts({}, p.birth_date_ad, null));
  if (fullBs) found.push(minorFromBirthFacts({}, null, null, fullBs));
  const adYear = p.birth_date_ad ? Number(p.birth_date_ad.slice(0, 4)) : null;
  const repeats = year !== null &&
    ((fullBs !== null && Number(fullBs.slice(0, 4)) === year) || (adYear !== null && (year === adYear + 56 || year === adYear + 57)));
  if (year !== null && !repeats) found.push(minorFromBirthFacts({}, null, year));
  return found;
}

/**
 * Why a mark stays whatever the date says: an active guardian, or somebody having put it there by hand. The admin
 * forms are the only way to do that, and they are in the audit record, also of records merged into this one. A
 * record made on the admin form before the mark was written down there cannot be told apart, so it keeps it.
 */
async function keptForReason(client: PoolClient, personId: string): Promise<boolean> {
  const found = await client.query(
    `WITH ids AS (
       SELECT $1::text AS id
       UNION SELECT id::text FROM persons WHERE archive_reason = 'MERGED_INTO:' || $1::text),
     said AS (
       SELECT DISTINCT ON (o.entity_id) o.entity_id, o.new_value->>'isMinorProtected' AS mark
         FROM audit_outbox o JOIN ids ON ids.id = o.entity_id
        WHERE o.action IN ('GENEALOGY_CREATE_PERSON', 'GENEALOGY_UPDATE_PERSON')
          AND (o.action = 'GENEALOGY_CREATE_PERSON' OR o.new_value->>'isMinorProtected' IS NOT NULL)
        ORDER BY o.entity_id, o.created_at DESC, (o.action = 'GENEALOGY_UPDATE_PERSON') DESC)
     SELECT 1 FROM said WHERE mark IS DISTINCT FROM 'false'
     UNION ALL
     SELECT 1 FROM person_guardians g JOIN ids ON ids.id = g.minor_person_id::text WHERE g.status = 'active'
     LIMIT 1`,
    [personId],
  );
  return !!found.rowCount;
}

/** The caller has just written the person, in this transaction, and so holds its row. */
export async function reconsiderMinorMark(
  client: PoolClient,
  audit: AuditOutboxRepository,
  input: { personId: string; actorId: string; actorRole: string; changeRequestId?: string },
): Promise<void> {
  const person = (await client.query<Stored>(
    `SELECT p.living_status, p.is_minor_protected, p.birth_date_ad::text AS birth_date_ad, p.birth_date_bs,
            p.birth_year_bs, u.unlinked_profile
       FROM persons p LEFT JOIN user_accounts u ON u.id = p.claimed_user_id
      WHERE p.id = $1`,
    [input.personId],
  )).rows[0];
  if (!person || person.living_status === 'DECEASED') return;
  const said = answers(person);
  let marked: boolean;
  if (said.includes(true)) marked = true;
  else if (said.length && said.every((minor) => minor === false) &&
    // Their own account saying under 18 is a reason too.
    minorFromBirthFacts(person.unlinked_profile, null, null) !== true &&
    !(await keptForReason(client, input.personId))) marked = false;
  else return;
  if (marked === person.is_minor_protected) return;
  await client.query('UPDATE persons SET is_minor_protected = $2, updated_at = NOW() WHERE id = $1', [input.personId, marked]);
  await audit.recordAuditIntent(
    {
      action: 'PERSON_MINOR_MARK_CHANGED',
      entityType: 'person',
      entityId: input.personId,
      actorId: input.actorId,
      actorRole: input.actorRole,
      oldValue: { isMinorProtected: !marked },
      newValue: { isMinorProtected: marked, ...(input.changeRequestId ? { changeRequestId: input.changeRequestId } : {}) },
    },
    client,
  );
}
