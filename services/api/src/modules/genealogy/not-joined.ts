import { Controller, Get, Header, Injectable, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Role, type NotJoinedDto } from '@kashyap/contracts';
import { livingMinorSql } from '../../common/privacy/known-minor';
import { DatabaseService } from '../../database/database.service';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard, Roles, RolesGuard } from '../auth';

const LIST_LIMIT = 200;

interface Row { id: string; name: string | null; generation: number | null; branch_name: string | null; total: number }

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
              (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id ORDER BY n.is_primary DESC, n.id LIMIT 1) AS name
         FROM persons p
         LEFT JOIN branches b ON b.id = p.branch_id
        WHERE p.is_archived = FALSE AND p.living_status = 'LIVING' AND p.claimed_user_id IS NULL
          AND NOT ${livingMinorSql('p')}
          AND ($1::boolean OR p.branch_id = ANY($2::uuid[]))
        ORDER BY b.name_english NULLS LAST, p.generation NULLS LAST, name, p.id LIMIT ${LIST_LIMIT}`,
      [all, branches]);
    return {
      total: rows[0]?.total ?? 0,
      items: rows.map((r) => ({ id: r.id, name: r.name, generation: r.generation, branchName: r.branch_name })),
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
