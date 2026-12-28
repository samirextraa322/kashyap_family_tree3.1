import { accountPersonSql } from '../../common/family/request-place';
import type { DatabaseService } from '../../database/database.service';
import { branchHidden } from '../../database/repositories/branch-wall';
import type { FamilyCirclesService } from '../genealogy';

export interface RelativeJoinedText {
  personId: string;
  messageNe: string;
  messageEn: string;
}

/**
 * "Sita joined the family. Invited by Hari." (or "Confirmed by Hari." when Sita asked without a link). Names are read when the notice is opened and only while the join
 * stands and the reader is still the parent, child, spouse, brother or sister it was sent to, so nothing is stored in the
 * notice. A brother or sister reads a name only while the family circles let them see that person.
 */
export async function relativeJoinedTexts(db: DatabaseService, noticeIds: string[], readerId: string, circles?: FamilyCirclesService): Promise<Map<string, RelativeJoinedText>> {
  if (!noticeIds.length) return new Map();
  const name = (person: string, first: string, second: string) =>
    `(SELECT n.full_name FROM person_names n WHERE n.person_id = ${person} ORDER BY n.language = '${first}' DESC, n.language = '${second}' DESC, n.is_primary DESC, n.id LIMIT 1)`;
  const parentChildOrSpouse = `(EXISTS (SELECT 1 FROM parent_links l WHERE l.confidence = 'VERIFIED'
               AND ((l.parent_id = ${accountPersonSql('me')} AND l.child_id = p.id) OR (l.child_id = ${accountPersonSql('me')} AND l.parent_id = p.id)))
          OR EXISTS (SELECT 1 FROM spouse_links s WHERE s.confidence = 'VERIFIED' AND s.status = 'CURRENT'
               AND ((s.person_id = ${accountPersonSql('me')} AND s.spouse_id = p.id) OR (s.spouse_id = ${accountPersonSql('me')} AND s.person_id = p.id))))`;
  const rows = (await db.query<{ id: string; person_id: string; invited: boolean; reader_person_id: string; inviter_id: string | null; near: boolean; person_ne: string | null; person_en: string | null; inviter_ne: string | null; inviter_en: string | null }>(
    `SELECT n.id, p.id AS person_id, (r.id IS NOT NULL OR q.id IS NOT NULL) AS invited, ${accountPersonSql('me')} AS reader_person_id,
            COALESCE(r.inviter_person_id, q.inviter_person_id, lr.parent_person_id) AS inviter_id, ${parentChildOrSpouse} AS near,
            ${name('p.id', 'ne', 'en')} AS person_ne, ${name('p.id', 'en', 'ne')} AS person_en,
            ${name('COALESCE(r.inviter_person_id, q.inviter_person_id, lr.parent_person_id)', 'ne', 'en')} AS inviter_ne,
            ${name('COALESCE(r.inviter_person_id, q.inviter_person_id, lr.parent_person_id)', 'en', 'ne')} AS inviter_en
       FROM notification_inbox n JOIN audit_outbox o ON o.id = n.outbox_id
       LEFT JOIN relative_invitations r ON o.entity_type = 'RELATIVE_INVITATION' AND r.id::text = o.entity_id AND r.status = 'JOINED'
       LEFT JOIN qr_join_codes q ON o.entity_type = 'QR_JOIN_CODE' AND q.id::text = o.entity_id AND q.status = 'USED'
       LEFT JOIN link_requests lr ON o.entity_type = 'LINK_REQUEST' AND lr.id::text = o.entity_id AND lr.status = 'committed'
       JOIN user_accounts me ON me.id = n.recipient_user_id
       JOIN persons p ON p.id = COALESCE(r.target_person_id, q.target_person_id, lr.created_person_id) AND p.is_archived = FALSE
      WHERE n.id = ANY($1::uuid[]) AND n.recipient_user_id = $2 AND n.action = 'RELATIVE_JOINED'
        AND (${parentChildOrSpouse}
          OR EXISTS (SELECT 1 FROM parent_links mine JOIN parent_links theirs ON theirs.parent_id = mine.parent_id AND theirs.confidence = 'VERIFIED'
               JOIN persons shared ON shared.id = mine.parent_id AND shared.is_archived = FALSE
              WHERE mine.child_id = ${accountPersonSql('me')} AND mine.confidence = 'VERIFIED' AND theirs.child_id = p.id))`,
    [noticeIds, readerId])).rows;
  const siblingRow = rows.find((row) => !row.near);
  const seen = siblingRow && circles ? (await circles.forPerson(siblingRow.reader_person_id, true)).seen : undefined;
  // The line carries names, so whom a private branch keeps from the reader is asked here (branch-wall.ts).
  const behind = new Set(rows.length ? (await branchHidden(db, readerId)).persons : []);
  return new Map(rows.flatMap((row) => {
    if (!row.person_ne || !row.person_en || behind.has(row.person_id) || (!row.near && !seen?.has(row.person_id))) return [];
    const inviter = row.inviter_ne && row.inviter_en && !(row.inviter_id && behind.has(row.inviter_id)) &&
      (row.near || (row.inviter_id && seen?.has(row.inviter_id)));
    if (row.near && !(row.inviter_ne && row.inviter_en)) return [];
    return [[row.id, {
      personId: row.person_id,
      messageNe: `${row.person_ne} परिवारमा जोडिनुभयो।${inviter ? ` ${row.invited ? 'निम्तो पठाउने' : 'पक्का गर्ने'}: ${row.inviter_ne}।` : ''}`,
      messageEn: `${row.person_en} joined the family.${inviter ? ` ${row.invited ? 'Invited' : 'Confirmed'} by ${row.inviter_en}.` : ''}`,
    }] as const];
  }));
}
