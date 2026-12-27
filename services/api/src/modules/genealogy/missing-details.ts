import { branchHidden } from '../../database/repositories/branch-wall';
import { inFamilySql } from '../../database/repositories/families';
import { Controller, Get, Header, Injectable, Query, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Role, type MissingDetailKind, type MissingDetailsDto } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard, Roles, RolesGuard } from '../auth';

const LIST_LIMIT = 200;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

interface Row {
  id: string;
  name: string | null;
  generation: number | null;
  branch_id: string | null;
  branch_name: string | null;
  missing_birth: boolean;
  missing_photo: boolean;
  missing_parents: boolean;
  total: number;
}

interface CountRow {
  missing_birth: number;
  missing_photo: number;
  missing_parents: number;
}

interface BranchRow {
  id: string;
  name: string;
}

@Injectable()
export class MissingDetailsService {
  constructor(private readonly db: DatabaseService) {}

  /** People missing a birth date, photo, or recorded parents, scoped to the admin's branches. */
  async list(
    user: AuthenticatedUser,
    query: { branchId?: string; missing?: string } = {},
  ): Promise<MissingDetailsDto> {
    const all = user.roles.includes(Role.SUPER_ADMIN) || user.roles.includes(Role.CENTRAL_ADMIN);
    const branches = user.roleAssignments.flatMap((a) =>
      [Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER].includes(a.role) && a.branchId ? [a.branchId] : [],
    );

    const branchFilter = query.branchId && UUID_RE.test(query.branchId) ? query.branchId : null;
    const missingFilter: MissingDetailKind | null =
      query.missing === 'birth' || query.missing === 'photo' || query.missing === 'parents'
        ? query.missing
        : null;

    const filterClause =
      missingFilter === 'birth'
        ? 'AND base.missing_birth'
        : missingFilter === 'photo'
          ? 'AND base.missing_photo'
          : missingFilter === 'parents'
            ? 'AND base.missing_parents'
            : 'AND (base.missing_birth OR base.missing_photo OR base.missing_parents)';

    const baseCte = `
      WITH base AS (
        SELECT p.id, p.generation, p.branch_id, b.name_english AS branch_name,
               (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id ORDER BY (n.language = 'en') DESC, n.is_primary DESC, n.id LIMIT 1) AS name,
               (p.birth_date_bs IS NULL AND p.birth_year_bs IS NULL AND p.birth_date_ad IS NULL) AS missing_birth,
               (p.avatar_asset_id IS NULL) AS missing_photo,
               (NOT EXISTS (SELECT 1 FROM parent_links pl WHERE pl.child_id = p.id)) AS missing_parents
          FROM persons p
          LEFT JOIN branches b ON b.id = p.branch_id
         WHERE p.is_archived = FALSE
           AND ($1::boolean OR p.branch_id = ANY($2::uuid[]))
           AND ($3::uuid IS NULL OR p.branch_id = $3::uuid)
           AND ${inFamilySql('$4::uuid', 'p.family_id')}
           AND NOT (p.id = ANY($5::uuid[]))
      )`;
    const behind = (await branchHidden(this.db, user.id)).persons;

    const [{ rows }, countRes, branchRes] = await Promise.all([
      this.db.query<Row>(
        `${baseCte}
         SELECT base.*, count(*) OVER ()::int AS total
           FROM base
          WHERE TRUE ${filterClause}
          ORDER BY base.branch_name NULLS LAST, base.generation NULLS LAST, base.name, base.id
          LIMIT ${LIST_LIMIT}`,
        [all, branches, branchFilter, user.id, behind],
      ),
      this.db.query<CountRow>(
        `${baseCte}
         SELECT
           count(*) FILTER (WHERE base.missing_birth)::int AS missing_birth,
           count(*) FILTER (WHERE base.missing_photo)::int AS missing_photo,
           count(*) FILTER (WHERE base.missing_parents)::int AS missing_parents
           FROM base`,
        [all, branches, branchFilter, user.id, behind],
      ),
      this.db.query<BranchRow>(
        `SELECT id, name_english AS name FROM branches
          WHERE ($1::boolean OR id = ANY($2::uuid[])) AND ${inFamilySql('$3::uuid', 'family_id')}
          ORDER BY name_english`,
        [all, branches, user.id],
      ),
    ]);

    return {
      total: rows[0]?.total ?? 0,
      counts: {
        birth: countRes.rows[0]?.missing_birth ?? 0,
        photo: countRes.rows[0]?.missing_photo ?? 0,
        parents: countRes.rows[0]?.missing_parents ?? 0,
      },
      branches: branchRes.rows,
      items: rows.map((r) => {
        const missing: MissingDetailKind[] = [];
        if (r.missing_birth) missing.push('birth');
        if (r.missing_photo) missing.push('photo');
        if (r.missing_parents) missing.push('parents');
        return {
          id: r.id,
          name: r.name,
          generation: r.generation,
          branchId: r.branch_id,
          branchName: r.branch_name,
          missing,
        };
      }),
    };
  }
}

@ApiTags('Genealogy')
@Controller('admin/missing-details')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles(Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER)
@ApiBearerAuth()
export class MissingDetailsController {
  constructor(private readonly missingDetails: MissingDetailsService) {}

  @Get()
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'People missing birth date, photo, or parents, within the admin\'s branches' })
  list(
    @CurrentUser() user: AuthenticatedUser,
    @Query('branchId') branchId?: string,
    @Query('missing') missing?: string,
  ): Promise<MissingDetailsDto> {
    return this.missingDetails.list(user, { branchId, missing });
  }
}
