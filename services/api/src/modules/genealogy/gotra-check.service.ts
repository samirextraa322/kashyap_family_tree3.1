import { inFamilySql } from '../../database/repositories/families';
import { Injectable, NotFoundException } from '@nestjs/common';
import { ErrorCode, Role, type GotraToCheckDto } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import type { AuthenticatedUser } from '../auth';

const LIST_LIMIT = 100;

/**
 * People recorded before a gotra could be left unknown (migration 126) whose stored value is the old
 * default. It may be true or it may never have been asked. Nothing here changes a value.
 * $1: may see every branch; $2: otherwise these branches.
 */
const TO_CHECK = `
  FROM persons p
  LEFT JOIN branches b ON b.id = p.branch_id
 WHERE p.is_archived = FALSE AND p.gotra = 'कश्यप' AND p.gotra_checked_at IS NULL
   AND p.created_at < (SELECT applied_at FROM schema_migrations WHERE version = '126')
   AND ($1::boolean OR p.branch_id = ANY($2::uuid[]))`;

interface Row { id: string; name: string | null; generation: number | null; branch_name: string | null; total: number }

@Injectable()
export class GotraCheckService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
  ) {}

  async list(user: AuthenticatedUser): Promise<GotraToCheckDto> {
    const { rows } = await this.db.query<Row>(
      `SELECT p.id, p.generation, b.name_english AS branch_name, count(*) OVER ()::int AS total,
              (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id ORDER BY n.is_primary DESC, n.id LIMIT 1) AS name
       ${TO_CHECK} AND ${inFamilySql('$3::uuid', 'p.family_id')} ORDER BY p.generation NULLS LAST, p.created_at, p.id LIMIT ${LIST_LIMIT}`,
      [...this.reach(user), user.id]);
    return {
      total: rows[0]?.total ?? 0,
      items: rows.map((r) => ({ id: r.id, name: r.name, generation: r.generation, branchName: r.branch_name })),
    };
  }

  /** "The stored gotra is right." Saying it twice changes nothing. */
  async confirm(user: AuthenticatedUser, personId: string): Promise<void> {
    await this.db.transaction(async (client) => {
      const [all, branches] = this.reach(user);
      const { rows } = await client.query<{ checked: boolean }>(
        `SELECT gotra_checked_at IS NOT NULL AS checked FROM persons
          WHERE id = $3 AND is_archived = FALSE AND ($1::boolean OR branch_id = ANY($2::uuid[])) FOR UPDATE`,
        [all, branches, personId]);
      // The same answer for a person in another branch and for one that does not exist.
      if (!rows.length) {
        throw new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'This person was not found' });
      }
      if (rows[0].checked) return;
      await client.query('UPDATE persons SET gotra_checked_at = CURRENT_TIMESTAMP WHERE id = $1', [personId]);
      await this.audit.recordAuditIntent({
        actorId: user.id,
        actorRole: [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN].find((r) => user.roles.includes(r)) ?? Role.BRANCH_VERIFIER,
        action: 'GENEALOGY_CONFIRM_GOTRA', entityType: 'person', entityId: personId,
        oldValue: {}, newValue: { gotraConfirmed: true },
      }, client);
    });
  }

  private reach(user: AuthenticatedUser): [boolean, string[]] {
    return [
      user.roles.includes(Role.SUPER_ADMIN) || user.roles.includes(Role.CENTRAL_ADMIN),
      user.roleAssignments.flatMap((a) => ([Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER].includes(a.role) && a.branchId ? [a.branchId] : [])),
    ];
  }
}
