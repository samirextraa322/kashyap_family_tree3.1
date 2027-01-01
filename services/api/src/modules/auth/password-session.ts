import type { PoolClient } from 'pg';
import { Role } from '@kashyap/contracts';
import type { DatabaseService } from '../../database/database.service';
import type { UserSessionRecord } from '../../database/repositories/session.repository';
import { requestPlace } from '../../common/family/request-place';

export interface PasswordSessionReads {
  roles: Array<{ role: Role; branch_id: string | null }>;
  /** The hash that was just checked: a password changed meanwhile opens nothing. */
  passwordHash: string;
}

export async function readPasswordSession(db: DatabaseService, userId: string): Promise<Pick<PasswordSessionReads, 'roles'>> {
  return (await db.query<Pick<PasswordSessionReads, 'roles'>>(`SELECT
    ARRAY(SELECT json_build_object('role',role,'branch_id',branch_id)
      FROM user_roles WHERE user_id=$1 ORDER BY created_at) AS roles`, [userId])).rows[0];
}

/** One atomic write statement, always invoked inside the session transaction. */
export async function writePasswordSession(tx: PoolClient, data: {
  userId: string; reads: PasswordSessionReads; refreshTokenHash: string; expiresAt: Date;
  platform: string; deviceId: string | null; deviceName: string | null;
  ip: string; agent: string; operationId: string; roles: Role[]; actorRole: Role;
}): Promise<(UserSessionRecord & { deletion_cancelled: boolean }) | undefined> {
  // When the role set was empty, serialize the rare first assignment before
  // taking the write statement's snapshot (NULL branch IDs are not unique).
  if (data.reads.roles.length === 0) {
    await tx.query('SELECT id FROM user_accounts WHERE id=$1 FOR UPDATE', [data.userId]);
  }
  const result = await tx.query<UserSessionRecord & { deletion_cancelled: boolean }>(`
    WITH locked AS MATERIALIZED (
      SELECT id,is_active,is_suspended,deleted_at,deletion_effective_at
      FROM user_accounts WHERE id=$1 FOR UPDATE
    ), eligible AS MATERIALIZED (
      SELECT * FROM locked WHERE is_active AND NOT is_suspended AND deleted_at IS NULL
        AND (deletion_effective_at IS NULL OR deletion_effective_at > clock_timestamp())
        AND EXISTS (SELECT 1 FROM account_email_identities e WHERE e.user_id=$1 AND e.password_hash=$2)
    ), default_role AS (
      INSERT INTO user_roles(user_id,role)
      SELECT id,'REGISTERED_USER' FROM eligible WHERE $3::boolean
        AND NOT EXISTS(SELECT 1 FROM user_roles WHERE user_id=$1)
      RETURNING id
    ), cancelled AS (
      UPDATE user_accounts SET deletion_requested_at=NULL,deletion_effective_at=NULL,updated_at=NOW()
      WHERE id IN (SELECT id FROM eligible WHERE deletion_effective_at IS NOT NULL)
      RETURNING id
    ), created AS (
      INSERT INTO user_sessions(user_id,refresh_token_hash,device_platform,device_id,device_name,
        ip_address,user_agent,expires_at)
      SELECT id,$4,$5,$6,$7,$8::text::inet,$9,$10 FROM eligible RETURNING *
    ), intents AS (
      INSERT INTO audit_outbox(action,entity_type,entity_id,actor_id,actor_role,new_value,
        ip_address,user_agent,status,family_id)
      SELECT 'LOGIN','user_accounts',$1::text,$1::text,$11,
        jsonb_build_object('roles',$12::jsonb,'sessionId',id,'operationId',$13::text),
        $8::text,$9,'PENDING',$14::uuid FROM created
      UNION ALL
      SELECT 'PASSWORD_LOGIN_SUCCEEDED','user_accounts',$1::text,$1::text,NULL,NULL,
        $8::text,NULL,'PENDING',$14::uuid FROM created
      UNION ALL
      SELECT 'ACCOUNT_DELETION_CANCELLED','user_accounts',$1::text,$1::text,NULL,
        '{"cancelledBy":"sign_in"}'::jsonb,NULL::text,NULL,'PENDING',$14::uuid FROM cancelled
      RETURNING id
    ) SELECT created.*,EXISTS(SELECT 1 FROM cancelled) AS deletion_cancelled FROM created`, [
    data.userId, data.reads.passwordHash, data.reads.roles.length === 0,
    data.refreshTokenHash, data.platform, data.deviceId, data.deviceName, data.ip || null, data.agent || null,
    data.expiresAt, data.actorRole, JSON.stringify(data.roles), data.operationId,
    requestPlace()?.familyId ?? null,
  ]);
  return result.rows[0];
}
