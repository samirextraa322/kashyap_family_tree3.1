import type { DatabaseService } from '../../database/database.service';
import type { PoolClient } from 'pg';

export interface MemberName {
  /** Primary name, or null when this account's name may not be shown. */
  name: string | null;
  nepali: string | null;
  english: string | null;
}

export const HIDDEN_NAME: MemberName = { name: null, nepali: null, english: null };

/**
 * Names of members (post and comment authors, chat partners), by account id. A name is shown to fellow members only while the
 * account is active and holds a claimed, unarchived, unprotected Person whose profile is open to the community
 * (the rule group chats use). Members always see their own name. Everyone else is absent from the map.
 */
export async function memberNames(
  db: DatabaseService, accountIds: ReadonlyArray<string | null | undefined>, viewerId: string, client?: PoolClient,
): Promise<Map<string, MemberName>> {
  const ids = [...new Set(accountIds.filter((id): id is string => !!id))];
  if (!ids.length) return new Map();
  const rows = (await db.query<{ id: string; name: string | null; name_ne: string | null; name_en: string | null }>(
    `SELECT u.id,
       (SELECT n.full_name FROM person_names n WHERE n.person_id=person.id ORDER BY n.is_primary DESC,n.id LIMIT 1) AS name,
       (SELECT n.full_name FROM person_names n WHERE n.person_id=person.id AND n.language='ne' ORDER BY n.is_primary DESC,n.id LIMIT 1) AS name_ne,
       (SELECT n.full_name FROM person_names n WHERE n.person_id=person.id AND n.language='en' ORDER BY n.is_primary DESC,n.id LIMIT 1) AS name_en
     FROM user_accounts u JOIN persons person ON person.id=u.person_id
     WHERE u.id=ANY($1::uuid[]) AND u.deleted_at IS NULL AND person.is_archived=FALSE
       AND person.is_claimed=TRUE AND person.claimed_user_id=u.id
       AND (u.id=$2 OR (u.is_active=TRUE AND u.is_suspended=FALSE AND person.is_minor_protected=FALSE
         AND person.profile_visibility IN ('PUBLIC','VERIFIED_COMMUNITY')))`, [ids, viewerId], client)).rows;
  return new Map(rows.map(r => [r.id, {
    name: r.name, nepali: r.name_ne, english: r.name_en,
  }]));
}

/** The `authorName*` fields of a post or comment. */
export function authorFields(names: ReadonlyMap<string, MemberName>, accountId: string | null | undefined) {
  const { name, nepali, english } = names.get(accountId ?? '') ?? HIDDEN_NAME;
  return { authorName: name, authorNameNepali: nepali, authorNameEnglish: english };
}
