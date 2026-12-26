import { inFamilySql } from '../../database/repositories/families';
import { ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { ErrorCode, Role, type WaitingMarriagesDto } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { WAITING_MARRIAGES_SQL, disputedMarriageSql } from '../../database/repositories/marriages';
import type { AuthenticatedUser } from '../auth';

const LIST_LIMIT = 200;

interface WaitingRow {
  a_id: string; b_id: string; a_name: string | null; b_name: string | null; a_generation: number | null; b_generation: number | null;
  status: string; marriage_date_bs: string | null; added_at: Date; disputed: boolean; total: number;
}
interface LinkRow { id: string; confidence: string; disputed: boolean }

/** Marriages nobody has verified yet: the list for the admin portal and its one Verify button. */
@Injectable()
export class MarriagesService {
  constructor(
    private readonly db: DatabaseService,
    private readonly links: GenealogyLinkRepository,
    private readonly audit: AuditOutboxRepository,
  ) {}

  async waiting(user: AuthenticatedUser): Promise<WaitingMarriagesDto> {
    const name = (person: string) =>
      `(SELECT n.full_name FROM person_names n WHERE n.person_id = ${person}.id ORDER BY n.is_primary DESC, n.id LIMIT 1)`;
    const { rows } = await this.db.query<WaitingRow>(
      `SELECT m.*, ${name('a')} AS a_name, ${name('b')} AS b_name, a.generation AS a_generation, b.generation AS b_generation,
              ${disputedMarriageSql('m.a_id', 'm.b_id')} AS disputed, count(*) OVER ()::int AS total
         ${WAITING_MARRIAGES_SQL} AND ${inFamilySql('$3::uuid', 'a.family_id')} ORDER BY m.added_at, m.a_id, m.b_id LIMIT ${LIST_LIMIT}`,
      [...this.reach(user), user.id]);
    return {
      total: rows[0]?.total ?? 0,
      items: rows.map((r) => ({
        people: [
          { id: r.a_id, name: r.a_name, generation: r.a_generation },
          { id: r.b_id, name: r.b_name, generation: r.b_generation },
        ],
        status: r.status, marriageDateBs: r.marriage_date_bs, addedAt: r.added_at.toISOString(), disputed: r.disputed,
      })),
    };
  }

  /** One admin's word is enough, as when they add a marriage themselves. Asking twice changes nothing. */
  async verify(user: AuthenticatedUser, personId: string, spouseId: string): Promise<void> {
    await this.db.transaction(async (client) => {
      await this.links.acquireGraphMutationLock(client);
      const [all, branches] = this.reach(user);
      const { rows } = await client.query<LinkRow>(
        `SELECT s.id, s.confidence, ${disputedMarriageSql('s.person_id', 's.spouse_id')} AS disputed
           FROM spouse_links s
           JOIN persons a ON a.id = s.person_id AND a.is_archived = FALSE
           JOIN persons b ON b.id = s.spouse_id AND b.is_archived = FALSE
          WHERE ((s.person_id = $3 AND s.spouse_id = $4) OR (s.person_id = $4 AND s.spouse_id = $3))
            AND ($1::boolean OR (a.branch_id = ANY($2::uuid[]) AND b.branch_id = ANY($2::uuid[])))
          ORDER BY s.id FOR UPDATE OF s`,
        [all, branches, personId, spouseId]);
      // The same answer for a marriage in another branch and for one that does not exist.
      if (!rows.length) {
        throw new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'This marriage was not found' });
      }
      if (rows.some((r) => r.confidence === 'VERIFIED')) return;
      if (rows.some((r) => r.disputed || r.confidence !== 'UNVERIFIED')) {
        throw new ConflictException('Someone disputes this marriage. Settle that first.');
      }
      await client.query(
        `UPDATE spouse_links SET confidence = 'VERIFIED', provenance = COALESCE(provenance, '{}'::jsonb) || $2::jsonb WHERE id = ANY($1::uuid[])`,
        [rows.map((r) => r.id), JSON.stringify({ verifiedBy: user.id, verifiedAt: new Date().toISOString() })]);
      await this.audit.recordAuditIntent({
        actorId: user.id, actorRole: this.role(user), action: 'GENEALOGY_VERIFY_SPOUSE_LINK',
        entityType: 'spouse_link', entityId: `${personId}_${spouseId}`,
        oldValue: { confidence: 'UNVERIFIED' }, newValue: { personId, spouseId, confidence: 'VERIFIED' },
      }, client);
    });
  }

  private role(user: AuthenticatedUser): Role {
    return [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN].find((r) => user.roles.includes(r)) ?? Role.BRANCH_VERIFIER;
  }

  private reach(user: AuthenticatedUser): [boolean, string[]] {
    return [
      user.roles.includes(Role.SUPER_ADMIN) || user.roles.includes(Role.CENTRAL_ADMIN),
      user.roleAssignments.flatMap((a) => ([Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER].includes(a.role) && a.branchId ? [a.branchId] : [])),
    ];
  }
}
