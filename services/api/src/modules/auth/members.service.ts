import { accountPersonSql, selectedFamilySql } from '../../common/family/request-place';
import { sharesFamilySql } from '../../database/repositories/families';
import { BadRequestException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { MemberDetailDto, MemberPageDto, MemberSummaryDto, Role } from '@kashyap/contracts';
import type { PoolClient } from 'pg';
import { requireCurrentSuperAdmin } from '../../common/authority/super-admin';
import { lockSuperAdminRoster } from '../../common/authority/super-admin-roster';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { UserRepository } from '../../database/repositories/user.repository';

const PAGE_SIZE = 25;

/** Accounts with the name they gave themselves, or else the one on their linked family record. */
const accountsSql = () => `
  SELECT u.id, u.is_active, u.is_suspended, u.suspension_reason, u.created_at, ${accountPersonSql('u')} AS person_id,
         u.phone_number, e.email, pn.full_name AS person_name,
         ${selectedFamilySql() ? 'pn.full_name' : `COALESCE(NULLIF(BTRIM(u.unlinked_profile->'personalProfile'->>'fullName'), ''), pn.full_name)`} AS name,
         (SELECT max(s.created_at) FROM user_sessions s WHERE s.user_id = u.id) AS last_seen_at
  FROM user_accounts u
  LEFT JOIN account_email_identities e ON e.user_id = u.id
  LEFT JOIN LATERAL (SELECT n.full_name FROM person_names n WHERE n.person_id = ${accountPersonSql('u')}
                     ORDER BY (n.language = 'en') DESC, n.full_name LIMIT 1) pn ON TRUE
  WHERE u.deleted_at IS NULL`;

interface AccountRow {
  id: string;
  is_active: boolean;
  is_suspended: boolean;
  suspension_reason: string | null;
  created_at: Date;
  person_id: string | null;
  phone_number: string | null;
  email: string | null;
  person_name: string | null;
  name: string | null;
  last_seen_at: Date | null;
}

const hideEmail = (email: string | null) => {
  if (!email) return null;
  const at = email.lastIndexOf('@');
  return `${email.slice(0, Math.min(2, at))}***${email.slice(at)}`;
};
const hidePhone = (phone: string | null) =>
  phone ? `${phone.slice(0, 4)}******${phone.slice(-2)}` : null;

function reasonFrom(body: unknown): string {
  const reason = (body as { reason?: unknown } | null)?.reason;
  if (typeof reason !== 'string' || reason.trim().length < 5 || reason.trim().length > 500) {
    throw new BadRequestException('Write a reason of 5 to 500 characters');
  }
  return reason.trim();
}

@Injectable()
export class MembersService {
  constructor(
    private readonly db: DatabaseService,
    private readonly users: UserRepository,
    private readonly audit: AuditOutboxRepository,
  ) {}

  async list(actorId: string, query: unknown, pageText: unknown): Promise<MemberPageDto> {
    if (query !== undefined && (typeof query !== 'string' || query.length > 100)) {
      throw new BadRequestException('Invalid search');
    }
    const page = pageText === undefined ? 1 : Number(pageText);
    if (!Number.isInteger(page) || page < 1 || page > 10000) throw new BadRequestException('Invalid page');
    const term = typeof query === 'string' ? query.trim() : '';
    const pattern = term ? `%${term.replace(/[\\%_]/g, '\\$&')}%` : null;
    return this.db.transaction(async (tx) => {
      await requireCurrentSuperAdmin(tx, actorId);
      const found = await tx.query<AccountRow & { total: number }>(
        `SELECT m.*, count(*) OVER()::int AS total FROM (${accountsSql()}) m
         WHERE ($1::text IS NULL OR m.name ILIKE $1 OR m.person_name ILIKE $1 OR m.email ILIKE $1 OR m.phone_number LIKE $1)
           AND ${sharesFamilySql('$3::uuid', 'm.id')}
         ORDER BY lower(COALESCE(m.name, m.email, m.phone_number)), m.id
         LIMIT ${PAGE_SIZE} OFFSET $2`,
        [pattern, (page - 1) * PAGE_SIZE, actorId],
      );
      return {
        items: await this.summaries(tx, found.rows),
        total: found.rows[0]?.total ?? 0,
        page,
        pageSize: PAGE_SIZE,
      };
    });
  }

  async get(actorId: string, id: string): Promise<MemberDetailDto> {
    return this.db.transaction(async (tx) => {
      await requireCurrentSuperAdmin(tx, actorId);
      return this.detail(tx, id);
    });
  }

  async suspend(actorId: string, id: string, body: unknown): Promise<MemberDetailDto> {
    const reason = reasonFrom(body);
    return this.db.transaction(async (tx) => {
      // The actor is re-checked under this lock and cannot be the target, so an active Super Admin remains.
      await lockSuperAdminRoster(tx);
      await requireCurrentSuperAdmin(tx, actorId);
      if (actorId === id) throw new ForbiddenException('You cannot suspend your own account');
      const account = await this.lockAccount(tx, id);
      if (!account.is_suspended) {
        // Same order as session management, so a refresh in flight cannot leave a live successor behind.
        const families = await tx.query<{ session_family_id: string }>(
          'SELECT DISTINCT session_family_id FROM user_sessions WHERE user_id = $1 AND revoked_at IS NULL ORDER BY 1', [id]);
        for (const row of families.rows) {
          await tx.query('SELECT pg_advisory_xact_lock(hashtextextended($1, 0))', ['session-family:' + row.session_family_id]);
        }
        await this.users.setSuspension(id, true, reason, tx);
        await this.record(tx, 'ACCOUNT_SUSPEND', actorId, id, reason);
      }
      return this.detail(tx, id);
    });
  }

  async restore(actorId: string, id: string, body: unknown): Promise<MemberDetailDto> {
    const reason = reasonFrom(body);
    return this.db.transaction(async (tx) => {
      await requireCurrentSuperAdmin(tx, actorId);
      const account = await this.lockAccount(tx, id);
      if (account.is_suspended) {
        await this.users.setSuspension(id, false, undefined, tx);
        await this.record(tx, 'ACCOUNT_RESTORE', actorId, id, reason);
      }
      return this.detail(tx, id);
    });
  }

  private async lockAccount(tx: PoolClient, id: string) {
    const found = await tx.query<{ is_suspended: boolean }>(
      'SELECT is_suspended FROM user_accounts WHERE id = $1 AND deleted_at IS NULL FOR UPDATE', [id]);
    if (!found.rows[0]) throw new NotFoundException('Account not found');
    return found.rows[0];
  }

  private async record(tx: PoolClient, action: string, actorId: string, id: string, reason: string) {
    await this.audit.recordAuditIntent({
      action, entityType: 'user_accounts', entityId: id, actorId, actorRole: Role.SUPER_ADMIN, newValue: { reason },
    }, tx);
  }

  private async detail(tx: PoolClient, id: string): Promise<MemberDetailDto> {
    const found = await tx.query<AccountRow>(`SELECT m.* FROM (${accountsSql()}) m WHERE m.id = $1`, [id]);
    const row = found.rows[0];
    if (!row) throw new NotFoundException('Account not found');
    const [summary] = await this.summaries(tx, [row]);
    const sessions = await tx.query<{ count: number }>(
      'SELECT count(*)::int AS count FROM user_sessions WHERE user_id = $1 AND revoked_at IS NULL AND expires_at > CURRENT_TIMESTAMP', [id]);
    return {
      ...summary,
      suspensionReason: row.is_suspended ? row.suspension_reason : null,
      signedInDevices: sessions.rows[0].count,
      joinedAt: row.created_at.toISOString(),
    };
  }

  private async summaries(tx: PoolClient, rows: AccountRow[]): Promise<MemberSummaryDto[]> {
    const roles = await tx.query<{ user_id: string; role: Role; branch_id: string | null; branch_name: string | null }>(
      `SELECT r.user_id, r.role, r.branch_id, b.name_english AS branch_name
       FROM user_roles r LEFT JOIN branches b ON b.id = r.branch_id
       WHERE r.user_id = ANY($1::uuid[]) ORDER BY r.created_at, r.role`,
      [rows.map((row) => row.id)],
    );
    return rows.map((row) => ({
      id: row.id,
      name: row.name,
      email: hideEmail(row.email),
      phone: hidePhone(row.phone_number),
      personId: row.person_id,
      personName: row.person_name,
      roles: roles.rows.filter((r) => r.user_id === row.id)
        .map((r) => ({ role: r.role, branchId: r.branch_id, branchName: r.branch_name })),
      lastSeenAt: row.last_seen_at?.toISOString() ?? null,
      status: row.is_suspended ? 'SUSPENDED' : row.is_active ? 'ACTIVE' : 'CLOSED',
    }));
  }
}
