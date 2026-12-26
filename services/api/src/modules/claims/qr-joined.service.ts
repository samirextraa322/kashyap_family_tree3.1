import { ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { QrJoinMeDto, QrJoinRecentDto } from '@kashyap/contracts';
import { uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { notIndependentSql } from '../../database/repositories/brought-in';
import { endSessions } from '../../database/repositories/end-sessions';
import { applyDueFirstEmails, endFirstEmail, FIRST_EMAIL_REVERSE_DAYS, noWayBackSql } from '../../database/repositories/qr-first-email';
import { onTrialSql, QR_TRIAL_DAYS } from '../../database/repositories/qr-trial';
import { AuthenticatedUser, member } from '../auth';
import { closeRelatives, linkedAdultPersonId, LinkService } from '../genealogy';
import { MinorPolicyService } from '../profile';
import { identityTransaction } from './person-join';
import { QR_RECENT_DAYS, QR_UNDO_SECONDS } from './qr-join.policy';
import { RelativeInvitationsService } from './relative-invitations.service';

interface JoinedRow {
  id: string; target_person_id: string; inviter_person_id: string; inviter_user_id: string; used_by: string; used_at: Date; vouched_at: Date | null;
  seconds: number; on_trial: boolean; may_vouch: boolean; email_id: string | null; email_until: Date | null; deletion_at: Date | null;
}

const iso = (value: Date | string) => new Date(value).toISOString();
const notFound = () => new NotFoundException({ errorCode: 'QR_JOIN_NOT_FOUND', message: 'Not found' });

/**
 * Somebody whose word is their own: independent of the inviter and of the newcomer (see notIndependentSql),
 * not still in their own first days, and not blocked. `viewer` is a SQL expression.
 */
const mayVouchSql = (viewer: string) => `(q.vouched_at IS NULL AND ${viewer} <> q.inviter_user_id AND ${viewer} <> q.used_by
  AND q.inviter_person_id IS DISTINCT FROM (SELECT person_id FROM user_accounts WHERE id = ${viewer})
  AND NOT ${onTrialSql(viewer)} AND NOT ${notIndependentSql(viewer, 'q.inviter_user_id')} AND NOT ${notIndependentSql(viewer, 'q.used_by')}
  AND NOT EXISTS (SELECT 1 FROM link_requests lr WHERE lr.status = 'committed' AND lr.created_person_id IS NOT NULL
        AND ((lr.parent_account_id = ${viewer} AND lr.child_account_id IN (q.inviter_user_id, q.used_by))
          OR (lr.child_account_id = ${viewer} AND lr.parent_account_id IN (q.inviter_user_id, q.used_by))))
  AND NOT EXISTS (SELECT 1 FROM chat_blocks b WHERE (b.blocker_id = ${viewer} AND b.blocked_id IN (q.inviter_user_id, q.used_by))
          OR (b.blocked_id = ${viewer} AND b.blocker_id IN (q.inviter_user_id, q.used_by))))`;

/** A first email the family can still stop, or take back. */
const LIVE_EMAIL = `e.status IN ('WAITING', 'ADDED') AND e.requested_at > CURRENT_TIMESTAMP - INTERVAL '${FIRST_EMAIL_REVERSE_DAYS} days'`;

/**
 * QR-JOIN, after somebody joined. Works for joins already made even while joining by code is switched off: what
 * went wrong can always be seen, undone and stopped.
 */
@Injectable()
export class QrJoinedService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly invitations: RelativeInvitationsService,
    private readonly links: LinkService,
    private readonly minorPolicy: MinorPolicyService,
  ) {}

  async me(actor: AuthenticatedUser): Promise<QrJoinMeDto> {
    await applyDueFirstEmails(this.db, this.audit, { userId: actor.id });
    const row = (await this.db.query<{ needs: boolean; email_id: string | null; until: Date | null; deletion_at: Date | null; trial_until: Date | null }>(
      `SELECT ${noWayBackSql('u.id')} AS needs, e.id AS email_id, e.effective_at AS until, u.deletion_effective_at AS deletion_at,
              (SELECT max(q.used_at) + INTERVAL '${QR_TRIAL_DAYS} days' FROM qr_join_codes q WHERE q.used_by = u.id AND q.status = 'USED'
                 AND ${onTrialSql('u.id')}) AS trial_until
         FROM user_accounts u LEFT JOIN qr_first_emails e ON e.user_id = u.id AND e.status = 'WAITING' WHERE u.id = $1`, [actor.id])).rows[0];
    return {
      needsEmail: row?.needs === true,
      emailWaiting: row?.email_id ? { id: row.email_id, until: iso(row.until!) } : null,
      deletionAt: row?.deletion_at ? iso(row.deletion_at) : null,
      trialUntil: row?.trial_until ? iso(row.trial_until) : null,
    };
  }

  /** Who joined lately by a code: the caller's own codes, and close family the caller may see. */
  async recent(actor: AuthenticatedUser): Promise<{ joins: QrJoinRecentDto[] }> {
    return this.db.transaction(async (tx) => {
      const me = await this.viewer(tx, actor.id);
      if (!me) return { joins: [] };
      const near = (await closeRelatives(tx, me)).map((relative) => relative.personId);
      const rows = (await tx.query<JoinedRow>(
        `SELECT q.id, q.target_person_id, q.inviter_person_id, q.inviter_user_id, q.used_by, q.used_at, q.vouched_at,
                EXTRACT(EPOCH FROM CURRENT_TIMESTAMP - q.used_at)::float8 AS seconds, ${onTrialSql('q.used_by')} AS on_trial,
                ${mayVouchSql('$1::uuid')} AS may_vouch, e.id AS email_id, CASE WHEN e.status = 'WAITING' THEN e.effective_at END AS email_until,
                u.deletion_effective_at AS deletion_at
           FROM qr_join_codes q JOIN user_accounts u ON u.id = q.used_by AND u.deleted_at IS NULL
           LEFT JOIN qr_first_emails e ON e.user_id = q.used_by AND ${LIVE_EMAIL}
          WHERE q.status = 'USED' AND q.used_by <> $1 AND (q.inviter_user_id = $1 OR q.target_person_id = ANY($2::uuid[]))
            AND (q.used_at > CURRENT_TIMESTAMP - INTERVAL '${QR_RECENT_DAYS} days' OR e.id IS NOT NULL OR u.deletion_effective_at IS NOT NULL)
          ORDER BY q.used_at DESC LIMIT 20`, [actor.id, near])).rows;
      const seen = await this.links.visiblePeople(tx, actor.id, rows.map((row) => row.target_person_id));
      const adult = rows.some((row) => row.may_vouch) && await linkedAdultPersonId(tx, this.minorPolicy, actor.id).then(() => true, () => false);
      const joins: QrJoinRecentDto[] = [];
      for (const row of rows) {
        const mine = row.inviter_user_id === actor.id;
        if (!mine && !seen.has(row.target_person_id)) continue;
        joins.push({
          id: row.id, mine, joinedAt: iso(row.used_at),
          person: { id: row.target_person_id, ...(await this.invitations.names(tx, row.target_person_id)) },
          inviter: await this.invitations.names(tx, row.inviter_person_id),
          undoSecondsLeft: mine ? Math.max(0, Math.floor(QR_UNDO_SECONDS - row.seconds)) : 0,
          confirmed: !row.on_trial, canConfirm: adult && row.on_trial && row.may_vouch && near.includes(row.target_person_id),
          email: row.email_id ? { id: row.email_id, waitingUntil: row.email_until ? iso(row.email_until) : null } : null,
          deletionAt: row.deletion_at ? iso(row.deletion_at) : null,
        });
      }
      return { joins };
    });
  }

  /** "I know this person": a second relative's word ends the first days. */
  async confirm(actor: AuthenticatedUser, codeId: string): Promise<{ confirmed: true }> {
    member(actor);
    const id = uuid(codeId, 'join');
    return identityTransaction(this.db, async (tx) => {
      const me = await linkedAdultPersonId(tx, this.minorPolicy, actor.id);
      const row = (await tx.query<{ target_person_id: string; vouched_by: string | null; may_vouch: boolean }>(
        `SELECT q.target_person_id, q.vouched_by, ${mayVouchSql('$2::uuid')} AS may_vouch FROM qr_join_codes q WHERE q.id = $1 AND q.status = 'USED' FOR UPDATE OF q`,
        [id, actor.id])).rows[0];
      if (!row || !(await closeRelatives(tx, me, row.target_person_id)).length
        || !(await this.links.visiblePeople(tx, actor.id, [row.target_person_id])).has(row.target_person_id)) throw notFound();
      if (row.vouched_by) return { confirmed: true as const };
      if (!row.may_vouch) throw new ConflictException({ errorCode: 'QR_JOIN_OTHER_RELATIVE', message: 'Another relative, who did not join through the same person, must say this' });
      await tx.query('UPDATE qr_join_codes SET vouched_by = $2, vouched_at = CURRENT_TIMESTAMP WHERE id = $1', [id, actor.id]);
      await this.audit.recordAuditIntent({ action: 'QR_JOIN_VOUCHED', entityType: 'QR_JOIN_CODE', entityId: id, actorId: actor.id,
        newValue: { personId: row.target_person_id } }, tx);
      return { confirmed: true as const };
    });
  }

  /**
   * "Stop this email": by the account itself while it waits, and by the inviter or close family for seven days
   * from the asking, also when it is already added. Sign-ins made since it counted end with it.
   */
  async stopEmail(actor: AuthenticatedUser, emailId: string): Promise<{ stopped: true }> {
    const id = uuid(emailId, 'email');
    return identityTransaction(this.db, async (tx) => {
      const seen = (await tx.query<{ user_id: string; email: string | null }>('SELECT user_id, email FROM qr_first_emails WHERE id = $1', [id])).rows[0];
      if (!seen || !(await this.mayStop(tx, actor.id, seen.user_id))) throw notFound();
      // The order email sign-in takes them in: the address, the account, then the request.
      if (seen.email) await tx.query('SELECT pg_advisory_xact_lock(hashtextextended($1, 0))', [seen.email]);
      await tx.query('SELECT 1 FROM user_accounts WHERE id = $1 FOR UPDATE', [seen.user_id]);
      const row = (await tx.query<{ status: string; email: string; effective_at: Date; live: boolean }>(
        `SELECT e.status, e.email, e.effective_at, ${LIVE_EMAIL} AS live FROM qr_first_emails e WHERE e.id = $1 FOR UPDATE`, [id])).rows[0];
      if (row.status === 'STOPPED' || row.status === 'REVERSED') return { stopped: true as const };
      if (row.status === 'ADDED' && (!row.live || actor.id === seen.user_id)) {
        throw new ConflictException({ errorCode: 'QR_EMAIL_TOO_LATE', message: 'This email can no longer be stopped here. Ask an administrator.' });
      }
      if (row.status === 'ADDED') {
        await tx.query('DELETE FROM account_email_identities WHERE user_id = $1 AND email = $2', [seen.user_id, row.email]);
        await endSessions(tx, seen.user_id, row.effective_at);
      }
      await endFirstEmail(tx, id, row.status === 'ADDED' ? 'REVERSED' : 'STOPPED', actor.id);
      await this.audit.recordAuditIntent({ action: 'QR_FIRST_EMAIL_STOPPED', entityType: 'QR_FIRST_EMAIL', entityId: id, actorId: actor.id,
        newValue: { accountId: seen.user_id, wasAdded: row.status === 'ADDED' } }, tx);
      return { stopped: true as const };
    });
  }

  private async mayStop(tx: PoolClient, actorId: string, accountId: string): Promise<boolean> {
    if (actorId === accountId) return true;
    const me = await this.viewer(tx, actorId);
    if (!me) return false;
    const joined = (await tx.query<{ person_id: string | null; mine: boolean }>(
      `SELECT u.person_id, EXISTS (SELECT 1 FROM qr_join_codes q WHERE q.used_by = u.id AND q.status = 'USED' AND q.inviter_user_id = $2) AS mine
         FROM user_accounts u WHERE u.id = $1`, [accountId, actorId])).rows[0];
    if (joined?.mine) return true;
    return !!joined?.person_id && (await closeRelatives(tx, me, joined.person_id)).length > 0
      && (await this.links.visiblePeople(tx, actorId, [joined.person_id])).has(joined.person_id);
  }

  /** The Person of an open account; null for somebody who has no place. */
  private async viewer(tx: PoolClient, accountId: string): Promise<string | null> {
    return (await tx.query<{ person_id: string | null }>(
      'SELECT person_id FROM user_accounts WHERE id = $1 AND is_active AND NOT is_suspended AND deleted_at IS NULL', [accountId])).rows[0]?.person_id ?? null;
  }
}
