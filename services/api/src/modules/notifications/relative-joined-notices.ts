import type { DatabaseService } from '../../database/database.service';

export interface RelativeJoinedText {
  personId: string;
  messageNe: string;
  messageEn: string;
}

/**
 * "Sita joined the family. Invited by Hari." (or "Confirmed by Hari." when Sita asked without a link). Names are read when the notice is opened and only while the join
 * stands and the reader is still the parent, child or spouse it was sent to, so nothing is stored in the notice.
 */
export async function relativeJoinedTexts(db: DatabaseService, noticeIds: string[], readerId: string): Promise<Map<string, RelativeJoinedText>> {
  if (!noticeIds.length) return new Map();
  const name = (person: string, first: string, second: string) =>
    `(SELECT n.full_name FROM person_names n WHERE n.person_id = ${person} ORDER BY n.language = '${first}' DESC, n.language = '${second}' DESC, n.is_primary DESC, n.id LIMIT 1)`;
  const rows = (await db.query<{ id: string; person_id: string; invited: boolean; person_ne: string | null; person_en: string | null; inviter_ne: string | null; inviter_en: string | null }>(
    `SELECT n.id, p.id AS person_id, r.id IS NOT NULL AS invited,
            ${name('p.id', 'ne', 'en')} AS person_ne, ${name('p.id', 'en', 'ne')} AS person_en,
            ${name('COALESCE(r.inviter_person_id, lr.parent_person_id)', 'ne', 'en')} AS inviter_ne,
            ${name('COALESCE(r.inviter_person_id, lr.parent_person_id)', 'en', 'ne')} AS inviter_en
       FROM notification_inbox n JOIN audit_outbox o ON o.id = n.outbox_id
       LEFT JOIN relative_invitations r ON o.entity_type = 'RELATIVE_INVITATION' AND r.id::text = o.entity_id AND r.status = 'JOINED'
       LEFT JOIN link_requests lr ON o.entity_type = 'LINK_REQUEST' AND lr.id::text = o.entity_id AND lr.status = 'committed'
       JOIN user_accounts me ON me.id = n.recipient_user_id
       JOIN persons p ON p.id = COALESCE(r.target_person_id, lr.created_person_id) AND p.is_archived = FALSE
      WHERE n.id = ANY($1::uuid[]) AND n.recipient_user_id = $2 AND n.action = 'RELATIVE_JOINED'
        AND (EXISTS (SELECT 1 FROM parent_links l WHERE l.confidence = 'VERIFIED'
               AND ((l.parent_id = me.person_id AND l.child_id = p.id) OR (l.child_id = me.person_id AND l.parent_id = p.id)))
          OR EXISTS (SELECT 1 FROM spouse_links s WHERE s.confidence = 'VERIFIED' AND s.status = 'CURRENT'
               AND ((s.person_id = me.person_id AND s.spouse_id = p.id) OR (s.spouse_id = me.person_id AND s.person_id = p.id))))`,
    [noticeIds, readerId])).rows;
  return new Map(rows.flatMap((row) => row.person_ne && row.person_en && row.inviter_ne && row.inviter_en ? [[row.id, {
    personId: row.person_id,
    messageNe: `${row.person_ne} परिवारमा जोडिनुभयो। ${row.invited ? 'निम्तो पठाउने' : 'पक्का गर्ने'}: ${row.inviter_ne}।`,
    messageEn: `${row.person_en} joined the family. ${row.invited ? 'Invited' : 'Confirmed'} by ${row.inviter_en}.`,
  }] as const] : []));
}
