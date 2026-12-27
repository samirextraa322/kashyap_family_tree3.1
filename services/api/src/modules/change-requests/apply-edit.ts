import type { PoolClient } from 'pg';
import type { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { reconsiderMinorMark } from '../genealogy';

/** A change to one of these can change whether somebody is a child. */
const AGE_KEYS = ['birthDateBs', 'birthDateAd', 'birthYearBs', 'livingStatus'] as const;

/** The stored proposal of an EDIT_PERSON, already validated on the way in. */
export interface EditedFacts {
  primaryNameNepali?: string;
  primaryNameEnglish?: string;
  gender?: string;
  livingStatus?: string;
  birthDateBs?: string;
  birthDateAd?: string;
  birthYearBs?: number;
  deathDateBs?: string;
  deathYearBs?: number;
  birthPlace?: string | null;
  occupation?: string | null;
  education?: string | null;
  biography?: string | null;
  currentAddress?: string | null;
  gotra?: string;
}

/**
 * Carrying out an accepted EDIT_PERSON, shared by the admin's approval and by a change nobody else could check.
 * The caller holds the lineage graph lock and the request and person rows.
 */
export async function applyPersonEdit(
  client: PoolClient,
  auditOutboxRepo: AuditOutboxRepository,
  input: { personId: string; changes: EditedFacts; changeRequestId: string; actorId: string; actorRole: string },
): Promise<void> {
  const { changes } = input;
  if (changes.primaryNameNepali) {
    const parts = changes.primaryNameNepali.trim().split(/\s+/);
    const firstName = parts[0] || 'अज्ञात';
    const lastName = parts.slice(1).join(' ');
    await client.query(
      `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
       VALUES ($1, 'ne', $2, $3, $4, TRUE)
       ON CONFLICT (person_id, language) WHERE is_primary = TRUE 
       DO UPDATE SET full_name = EXCLUDED.full_name, first_name = EXCLUDED.first_name, last_name = EXCLUDED.last_name`,
      [input.personId, firstName, lastName, changes.primaryNameNepali],
    );
  }
  if (changes.primaryNameEnglish) {
    const parts = changes.primaryNameEnglish.trim().split(/\s+/);
    const firstName = parts[0] || 'Unknown';
    const lastName = parts.slice(1).join(' ');
    await client.query(
      `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
       VALUES ($1, 'en', $2, $3, $4, TRUE)
       ON CONFLICT (person_id, language) WHERE is_primary = TRUE 
       DO UPDATE SET full_name = EXCLUDED.full_name, first_name = EXCLUDED.first_name, last_name = EXCLUDED.last_name`,
      [input.personId, firstName, lastName, changes.primaryNameEnglish],
    );
  }

  // A corrected birth date replaces the old one: the calendar not typed is cleared, never converted.
  const newBirthDay = !!(changes.birthDateBs || changes.birthDateAd);
  await client.query(
    `UPDATE persons 
     SET gender = COALESCE($1, gender),
         living_status = COALESCE($2, living_status),
         birth_date_bs = CASE WHEN $18 THEN $3 ELSE birth_date_bs END,
         birth_date_ad = CASE WHEN $18 THEN $19::date ELSE birth_date_ad END,
         birth_year_bs = CASE WHEN $18 THEN $4::int ELSE COALESCE($4::int, birth_year_bs) END,
         death_date_bs = COALESCE($5, death_date_bs),
         death_year_bs = COALESCE($6, death_year_bs),
         birth_place = CASE WHEN $8 THEN $9 ELSE birth_place END,
         occupation = CASE WHEN $10 THEN $11 ELSE occupation END,
         education = CASE WHEN $12 THEN $13 ELSE education END,
         biography = CASE WHEN $14 THEN $15 ELSE biography END,
         current_address = CASE WHEN $16 THEN $17 ELSE current_address END,
         gotra = COALESCE($20, gotra),
         gotra_checked_at = CASE WHEN $20::text IS NULL THEN gotra_checked_at ELSE NOW() END,
         version = version + 1,
         updated_at = NOW()
     WHERE id = $7`,
    [
      changes.gender || null,
      changes.livingStatus || null,
      changes.birthDateBs || null,
      changes.birthYearBs || (changes.birthDateBs ? Number(String(changes.birthDateBs).slice(0, 4)) : null),
      changes.deathDateBs || null,
      changes.deathYearBs || null,
      input.personId,
      Object.prototype.hasOwnProperty.call(changes, 'birthPlace'), changes.birthPlace ?? null,
      Object.prototype.hasOwnProperty.call(changes, 'occupation'), changes.occupation ?? null,
      Object.prototype.hasOwnProperty.call(changes, 'education'), changes.education ?? null,
      Object.prototype.hasOwnProperty.call(changes, 'biography'), changes.biography ?? null,
      Object.prototype.hasOwnProperty.call(changes, 'currentAddress'), changes.currentAddress ?? null,
      newBirthDay, changes.birthDateAd || null,
      // An accepted gotra has been said by a person on purpose, so it is no longer the old default.
      typeof changes.gotra === 'string' ? changes.gotra.trim() || null : null,
    ],
  );
  if (AGE_KEYS.some((key) => changes[key])) {
    await reconsiderMinorMark(client, auditOutboxRepo, input);
  }
}
