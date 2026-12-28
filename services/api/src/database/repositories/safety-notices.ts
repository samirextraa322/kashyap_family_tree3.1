import { accountPersonSql, familySqlScopeEnabled } from '../../common/family/request-place';
import { runFamilyJob } from '../../common/family/family-job';
import type { PoolClient } from 'pg';
import type { AuditOutboxRepository } from './audit-outbox.repository';
import { CLOSE_RELATIVES_SQL } from './close-relatives-sql';

/**
 * Notices that let a family look after an account a QR code made. They go to the app's own notice page and as a
 * phone notification, never as a paid text message. They name nobody: the names are on the page they open.
 */
export const SAFETY_NOTICES = {
  FAMILY_SAFETY_EMAIL: {
    ne: 'तपाईंको परिवारका एक जनाको खातामा इमेल जोडिँदै छ। उहाँले नै गर्नुभएको हो भनी सोध्नुहोस्।',
    en: 'An email is being added to the account of someone in your family. Please ask them if they did it.',
  },
  FAMILY_SAFETY_DELETION: {
    ne: 'तपाईंको परिवारका एक जनाको खाता हटाउन अनुरोध आएको छ। उहाँले नै गर्नुभएको हो भनी सोध्नुहोस्।',
    en: 'Someone in your family asked to delete their account. Please ask them if they did it.',
  },
  FAMILY_SAFETY_LATER_JOINS: {
    ne: 'गलत व्यक्ति जोडिएको खाता हटाइयो। त्यस खाताले अरूलाई पनि भित्र ल्याएको छ। कृपया निम्तोको सूची हेर्नुहोस्।',
    en: 'A wrong join was undone. That account also brought others in. Please look at Family invitations in the admin portal.',
  },
} as const;
export type SafetyNotice = keyof typeof SAFETY_NOTICES;

export const isSafetyNotice = (action: string): action is SafetyNotice => Object.prototype.hasOwnProperty.call(SAFETY_NOTICES, action);

type Notice = { action: SafetyNotice; entityType: string; entityId: string; actorId: string };

/** The one who showed the code, and the close family who may see this person. Never the account itself. */
export async function tellAccountKeepers(tx: PoolClient, audit: AuditOutboxRepository, accountId: string, notice: Omit<Notice, 'actorId'>, scoped=false): Promise<void> {
  if (familySqlScopeEnabled() && !scoped) {
    const places=(await tx.query<{family_id:string}>("SELECT family_id FROM family_memberships WHERE account_id=$1 AND status='ACTIVE' ORDER BY family_id",[accountId])).rows;
    for(const place of places)await runFamilyJob(place.family_id,()=>tellAccountKeepers(tx,audit,accountId,notice,true));
    return;
  }
  const own = (await tx.query<{ person_id: string | null; hidden: boolean }>(
    `SELECT ${accountPersonSql('u')} AS person_id, p.profile_visibility = 'PRIVATE' AS hidden FROM user_accounts u LEFT JOIN persons p ON p.id = ${accountPersonSql('u')} WHERE u.id = $1`, [accountId])).rows[0];
  if (!own?.person_id) return;
  const near = (await tx.query<{ person_id: string; relation: string }>(CLOSE_RELATIVES_SQL, [own.person_id, null])).rows
    // Someone who keeps their page to themselves is not announced to their brothers and sisters.
    .filter((relative) => !own.hidden || relative.relation !== 'SIBLING').map((relative) => relative.person_id);
  const recipients = await tx.query<{ id: string }>(
    `SELECT u.id FROM user_accounts u
      WHERE u.id <> $1 AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
        AND (u.id IN (SELECT inviter_user_id FROM qr_join_codes WHERE used_by = $1 AND status = 'USED')
          OR u.id IN (SELECT p.claimed_user_id FROM persons p WHERE p.id = ANY($2::uuid[])))
      ORDER BY u.id`, [accountId, near]);
  await record(tx, audit, { ...notice, actorId: accountId }, recipients.rows.map((row) => row.id));
}

/** Every main admin but the one who has just done it. */
export async function tellMainAdmins(tx: PoolClient, audit: AuditOutboxRepository, notice: Notice): Promise<void> {
  const admins = await tx.query<{ id: string }>(
    `SELECT u.id FROM user_accounts u WHERE u.id <> $1 AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
        AND EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role = 'SUPER_ADMIN') ORDER BY u.id`, [notice.actorId]);
  await record(tx, audit, notice, admins.rows.map((row) => row.id));
}

async function record(tx: PoolClient, audit: AuditOutboxRepository, notice: Notice, recipientIds: string[]): Promise<void> {
  if (recipientIds.length) await audit.recordAuditIntent({ ...notice, newValue: { recipientIds } }, tx);
}
