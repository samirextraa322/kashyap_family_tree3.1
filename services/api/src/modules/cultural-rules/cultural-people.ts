import { selectedRoleSql } from '../../common/family/request-place';
import { ForbiddenException } from '@nestjs/common';
import { PoolClient } from 'pg';
import { Role } from '@kashyap/contracts';
import { onTrialSql } from '../../database/repositories/qr-trial';

/** Who may write culture stories, and check any of them. */
export const WRITER_ROLES: string[] = [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.CULTURAL_HISTORIAN];
export const ADMIN_ROLES: string[] = [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN];
export const isWriter = (roles: string[]) => roles.some((r) => WRITER_ROLES.includes(r));
export const isAdmin = (roles: string[]) => roles.some((r) => ADMIN_ROLES.includes(r));
export const isMemberRole = (roles: string[]) => roles.some((r) => r !== Role.REGISTERED_USER && r !== Role.GUEST);

/** An account as it is now: may it act at all, and with which roles. */
export interface Standing {
  /** Active, not suspended or deleted, and signed in with a verified phone or email. */
  ready: boolean;
  /** Joined by a QR code a short time ago: may read, and checks nothing yet. */
  onTrial: boolean;
  roles: string[];
}

/**
 * Reads the accounts and their roles under shared row locks, so a suspension or role removal cannot
 * slip in between this check and the commit. Ids are locked in one order.
 */
export async function standings(client: PoolClient, ids: string[]): Promise<Map<string, Standing>> {
  const unique = [...new Set(ids)].sort();
  const accounts = await client.query<{ id: string; ready: boolean; on_trial: boolean }>(
    `SELECT u.id, (u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL AND (u.is_phone_verified OR u.created_by_qr_at IS NOT NULL OR EXISTS(
        SELECT 1 FROM account_email_identities e WHERE e.user_id = u.id AND e.verified_at IS NOT NULL))) AS ready,
            ${onTrialSql('u.id')} AS on_trial
     FROM user_accounts u WHERE u.id = ANY($1::uuid[]) ORDER BY u.id FOR SHARE OF u`,
    [unique],
  );
  const roles = await client.query<{ user_id: string; role: string }>(
    `SELECT user_id, role FROM user_roles WHERE user_id = ANY($1::uuid[])${selectedRoleSql('user_roles')} ORDER BY user_id, role FOR SHARE`,
    [unique],
  );
  return new Map(
    accounts.rows.map((a) => [a.id, { ready: a.ready === true, onTrial: a.on_trial === true, roles: roles.rows.filter((r) => r.user_id === a.id).map((r) => r.role) }]),
  );
}

export async function requireWriter(client: PoolClient, userId: string): Promise<void> {
  const me = (await standings(client, [userId])).get(userId);
  if (!me || !isWriter(me.roles)) throw new ForbiddenException('Only an admin or a culture historian can write stories');
  if (!me.ready) throw new ForbiddenException('Your account must be active, with a verified phone or email');
}
