type Query = { query(text: string, params?: unknown[]): Promise<{ rows: LaterRow[] }> };
interface LaterRow { kind: 'JOIN' | 'ADDITION' | 'ACCESS_INVITE'; person_id: string | null; at: Date; standing: boolean }

export const LATER_THROUGH_LIMIT = 100;

export interface LaterThrough {
  personId: string | null;
  /** JOIN: brought in by that account. ADDITION: the relative to whom somebody was added because it said yes. ACCESS_INVITE: an access invite it gave out. */
  kind: 'JOIN' | 'ADDITION' | 'ACCESS_INVITE';
  at: Date;
  /** False once that join was undone, or once that invite was revoked, expired or its account closed. */
  standing: boolean;
}

export interface LaterThroughResult {
  items: LaterThrough[];
  truncated: boolean;
}

/** Whom an account brought in, whose additions it confirmed, and what access invites it gave out, while it held a place that was later undone. */
export async function laterThrough(db: Query, accountId: string, since: Date, until: Date): Promise<LaterThroughResult> {
  const { rows } = await db.query(
    `SELECT 'JOIN' AS kind, target_person_id AS person_id, used_at AS at, status = 'USED' AS standing
       FROM qr_join_codes WHERE inviter_user_id = $1 AND used_at >= $2 AND used_at <= $3
     UNION ALL
     SELECT 'JOIN', target_person_id, decided_at, status = 'JOINED' FROM relative_invitations
      WHERE inviter_user_id = $1 AND status IN ('JOINED', 'UNDONE') AND decided_at >= $2 AND decided_at <= $3
     UNION ALL
     SELECT 'JOIN', lr.created_person_id, COALESCE(GREATEST(lr.parent_accepted_at, lr.child_accepted_at), lr.created_at), COALESCE(p.claimed_user_id = lr.child_account_id, FALSE)
       FROM link_requests lr LEFT JOIN persons p ON p.id = lr.created_person_id
      WHERE lr.parent_account_id = $1 AND lr.status = 'committed' AND lr.created_person_id IS NOT NULL
        AND COALESCE(GREATEST(lr.parent_accepted_at, lr.child_accepted_at), lr.created_at) >= $2
        AND COALESCE(GREATEST(lr.parent_accepted_at, lr.child_accepted_at), lr.created_at) <= $3
     UNION ALL
     SELECT 'ADDITION', g.target_person_id, g.relative_decided_at, TRUE FROM genealogy_change_requests g
      WHERE g.relative_decided_by = $1 AND g.relative_state = 'CONFIRMED' AND g.relative_decided_at >= $2 AND g.relative_decided_at <= $3
     UNION ALL
     SELECT 'ACCESS_INVITE', u.person_id, COALESCE(i.used_at, i.created_at),
            (i.status = 'used' AND COALESCE(u.is_active AND u.deleted_at IS NULL, FALSE)) OR (i.status = 'issued' AND i.expires_at > CURRENT_TIMESTAMP)
       FROM access_invites i LEFT JOIN user_accounts u ON u.id = i.used_by
      WHERE i.issuer_account_id = $1 AND i.created_at >= $2 AND i.created_at <= $3
     ORDER BY 3 LIMIT ${LATER_THROUGH_LIMIT + 1}`, [accountId, since, until]);
  const truncated = rows.length > LATER_THROUGH_LIMIT;
  return {
    items: rows.slice(0, LATER_THROUGH_LIMIT).map((row) => ({ personId: row.person_id, kind: row.kind, at: row.at, standing: row.standing === true })),
    truncated,
  };
}
