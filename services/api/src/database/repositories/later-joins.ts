type Query = { query(text: string, params?: unknown[]): Promise<{ rows: LaterRow[] }> };
interface LaterRow { kind: 'JOIN' | 'ADDITION'; person_id: string | null; at: Date; standing: boolean }

export interface LaterThrough {
  personId: string | null;
  /** JOIN: brought in by that account. ADDITION: the relative to whom somebody was added because it said yes. */
  kind: 'JOIN' | 'ADDITION';
  at: Date;
  /** False once that join was undone as well. */
  standing: boolean;
}

/** Whom an account brought in, and whose additions it confirmed, while it held a place that was later undone. */
export async function laterThrough(db: Query, accountId: string, since: Date, until: Date): Promise<LaterThrough[]> {
  const { rows } = await db.query(
    `SELECT 'JOIN' AS kind, target_person_id AS person_id, used_at AS at, status = 'USED' AS standing
       FROM qr_join_codes WHERE inviter_user_id = $1 AND used_at >= $2 AND used_at <= $3
     UNION ALL
     SELECT 'JOIN', target_person_id, decided_at, status = 'JOINED' FROM relative_invitations
      WHERE inviter_user_id = $1 AND status IN ('JOINED', 'UNDONE') AND decided_at >= $2 AND decided_at <= $3
     UNION ALL
     SELECT 'JOIN', lr.created_person_id, lr.updated_at, p.claimed_user_id = lr.child_account_id FROM link_requests lr LEFT JOIN persons p ON p.id = lr.created_person_id
      WHERE lr.parent_account_id = $1 AND lr.status = 'committed' AND lr.created_person_id IS NOT NULL AND lr.updated_at >= $2 AND lr.updated_at <= $3
     UNION ALL
     SELECT 'ADDITION', g.target_person_id, g.relative_decided_at, TRUE FROM genealogy_change_requests g
      WHERE g.relative_decided_by = $1 AND g.relative_state = 'CONFIRMED' AND g.relative_decided_at >= $2 AND g.relative_decided_at <= $3
     ORDER BY 3 LIMIT 100`, [accountId, since, until]);
  return rows.map((row) => ({ personId: row.person_id, kind: row.kind, at: row.at, standing: row.standing === true }));
}
