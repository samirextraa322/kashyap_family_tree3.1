import { accountPersonSql } from '../../common/family/request-place';
/**
 * "Remind them": a newcomer's request that a relative has not answered. Who may be reminded is decided here,
 * both when it is asked and again when the notice goes out.
 */
export const LINK_REMINDER = 'LINK_REQUEST_REMINDER';
export const INVITE_REMINDER = 'RELATIVE_INVITE_REMINDER';
export const REMINDER_ACTIONS = [LINK_REMINDER, INVITE_REMINDER];
export const REMINDERS_PER_REQUEST = 3;
export const REMINDER_GAP_HOURS = 24;

export type ReminderKind = 'LINK' | 'INVITE';

type Query = { query(text: string, params?: unknown[]): Promise<{ rows: Record<string, unknown>[] }> };

const blocked = (a: string, b: string) =>
  `EXISTS (SELECT 1 FROM chat_blocks x WHERE (x.blocker_id = ${a} AND x.blocked_id = ${b}) OR (x.blocker_id = ${b} AND x.blocked_id = ${a}))`;
const usable = (a: string) => `${a}.is_active = TRUE AND ${a}.is_suspended = FALSE AND ${a}.deleted_at IS NULL`;

/**
 * The request this account made that still waits for one relative. Null when there is none. `recipient` is null
 * when that relative must not be told: they blocked the sender (or were blocked), said no before, or can no
 * longer answer. The sender is never told which.
 */
export async function reminderTarget(
  db: Query, accountId: string, kind: ReminderKind, id: string,
): Promise<{ since: Date; recipient: string | null; personId: string | null } | null> {
  const found = kind === 'LINK'
    ? await db.query(
      `SELECT lr.created_at AS since, NULL::uuid AS person_id, CASE WHEN ${usable('u')} AND p.is_archived = FALSE
                AND p.claimed_user_id = u.id AND ${accountPersonSql('u')} = p.id AND NOT ${blocked('u.id', '$1')}
                AND NOT EXISTS (SELECT 1 FROM link_requests no WHERE no.child_account_id = $1
                      AND no.parent_account_id = lr.parent_account_id AND no.status = 'declined')
              THEN u.id END AS recipient
         FROM link_requests lr JOIN user_accounts u ON u.id = lr.parent_account_id JOIN persons p ON p.id = lr.parent_person_id
        WHERE lr.id = $2 AND lr.child_account_id = $1 AND lr.proposer_account_id = $1
          AND lr.status IN ('proposed', 'half_accepted') AND lr.parent_accepted_at IS NULL AND lr.expires_at > CURRENT_TIMESTAMP`,
      [accountId, id])
    : await db.query(
      `SELECT r.opened_at AS since, r.target_person_id AS person_id, CASE WHEN ${usable('u')} AND p.is_archived = FALSE
                AND ${accountPersonSql('u')} = r.inviter_person_id AND t.is_archived = FALSE AND t.claimed_user_id IS NULL
                AND NOT ${blocked('u.id', '$1')}
                AND NOT EXISTS (SELECT 1 FROM relative_invitations no WHERE no.opened_by = $1
                      AND no.inviter_user_id = r.inviter_user_id AND no.status = 'DECLINED')
              THEN u.id END AS recipient
         FROM relative_invitations r JOIN user_accounts u ON u.id = r.inviter_user_id
         JOIN persons p ON p.id = r.inviter_person_id JOIN persons t ON t.id = r.target_person_id
        WHERE r.id = $2 AND r.opened_by = $1 AND r.status = 'WAITING' AND r.expires_at > CURRENT_TIMESTAMP`,
      [accountId, id]);
  const row = found.rows[0];
  if (!row) return null;
  return { since: row.since as Date, recipient: (row.recipient as string | null) ?? null, personId: (row.person_id as string | null) ?? null };
}

/** How many reminders are left for a request, and from when the next may go. */
export async function reminderState(db: Query, id: string, since: Date, now: Date): Promise<{ left: number; after?: string }> {
  const row = (await db.query(
    `SELECT count(*)::int AS sent, max(created_at) AS last FROM audit_outbox WHERE action = ANY($1::text[]) AND entity_id = $2`,
    [REMINDER_ACTIONS, id])).rows[0] as { sent: number; last: Date | null };
  const left = Math.max(0, REMINDERS_PER_REQUEST - row.sent);
  // Sending the request was that day's notice.
  const after = new Date(Math.max(new Date(since).getTime(), row.last ? new Date(row.last).getTime() : 0) + REMINDER_GAP_HOURS * 3_600_000);
  return { left, ...(left && after > now ? { after: after.toISOString() } : {}) };
}
