import { branchHidden } from '../../database/repositories/branch-wall';
import { Controller, Get, Header, Injectable, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Role, type NotJoinedDto } from '@kashyap/contracts';
import { livingMinorSql } from '../../common/privacy/known-minor';
import { DatabaseService } from '../../database/database.service';
import { inFamilySql } from '../../database/repositories/families';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard, Roles, RolesGuard } from '../auth';

const LIST_LIMIT = 200;

interface Row {
  id: string;
  name: string | null;
  generation: number | null;
  branch_name: string | null;
  total: number;
  last_invited_at: Date | string | null;
  last_invited_status: string | null;
  invite_count: number;
}

@Injectable()
export class NotJoinedService {
  constructor(private readonly db: DatabaseService) {}

  /** Living grown-ups in the tree who have no account yet: the people an admin can still invite. */
  async list(user: AuthenticatedUser): Promise<NotJoinedDto> {
    const all = user.roles.includes(Role.SUPER_ADMIN);
    const branches = user.roleAssignments.flatMap((a) =>
      [Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER].includes(a.role) && a.branchId ? [a.branchId] : []);
    const { rows } = await this.db.query<Row>(
      `SELECT p.id, p.generation, b.name_english AS branch_name, count(*) OVER ()::int AS total,
              (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id ORDER BY (n.language = 'en') DESC, n.is_primary DESC, n.id LIMIT 1) AS name,
              inv.last_invited_at,
              inv.last_invited_status,
              COALESCE(inv.invite_count, 0)::int AS invite_count
         FROM persons p
         LEFT JOIN branches b ON b.id = p.branch_id
         LEFT JOIN LATERAL (
           SELECT
             count(*)::int AS invite_count,
             (array_agg(all_inv.created_at ORDER BY all_inv.created_at DESC))[1] AS last_invited_at,
             (array_agg(all_inv.status ORDER BY all_inv.created_at DESC))[1] AS last_invited_status
           FROM (
             SELECT created_at,
               CASE
                 WHEN consumed_at IS NOT NULL THEN 'REDEEMED'
                 WHEN revoked_at IS NOT NULL THEN 'REVOKED'
                 WHEN expires_at <= CURRENT_TIMESTAMP THEN 'EXPIRED'
                 ELSE 'PENDING'
               END AS status
             FROM person_link_invitations
             WHERE target_person_id = p.id
             UNION ALL
             SELECT created_at,
               CASE
                 WHEN status IN ('OPEN', 'WAITING') AND expires_at <= CURRENT_TIMESTAMP THEN 'EXPIRED'
                 ELSE status
               END AS status
             FROM relative_invitations
             WHERE target_person_id = p.id
           ) all_inv
         ) inv ON TRUE
        WHERE p.is_archived = FALSE AND p.living_status = 'LIVING' AND p.claimed_user_id IS NULL
          AND NOT ${livingMinorSql('p')}
          AND ($1::boolean OR p.branch_id = ANY($2::uuid[]))
          AND ${inFamilySql('$3::uuid', 'p.family_id')}
          AND NOT (p.id = ANY($4::uuid[]))
        ORDER BY b.name_english NULLS LAST, p.generation NULLS LAST, name, p.id LIMIT ${LIST_LIMIT}`,
      [all, branches, user.id, (await branchHidden(this.db, user.id)).persons]);
    return {
      total: rows[0]?.total ?? 0,
      items: rows.map((r) => ({
        id: r.id,
        name: r.name,
        generation: r.generation,
        branchName: r.branch_name,
        lastInvitedAt: r.last_invited_at ? new Date(r.last_invited_at).toISOString() : null,
        lastInvitedStatus: r.last_invited_status ?? null,
        inviteCount: r.invite_count ?? 0,
      })),
    };
  }
}

/** The same roles that may send an invitation from a person's page. */
@ApiTags('Genealogy')
@Controller('admin/not-joined')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles(Role.SUPER_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER)
@ApiBearerAuth()
export class NotJoinedController {
  constructor(private readonly notJoined: NotJoinedService) {}

  @Get()
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Living grown-ups without an account, within the admin\'s branches' })
  list(@CurrentUser() user: AuthenticatedUser): Promise<NotJoinedDto> {
    return this.notJoined.list(user);
  }
}
