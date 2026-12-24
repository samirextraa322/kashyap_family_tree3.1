import { ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { ErrorCode, KinshipPathDto, KinshipPathResponseDto, LivingStatus, PrivacyVisibility } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { FamilyCirclesService } from './privacy/family-circles.service';
import { KinshipReadPort, TYPED_EDGE_PREDICATE_SQL } from './privacy/kinship-read';
import { PrivacyEngineService, ViewerContext } from './privacy/privacy-engine.service';
import { findKinshipPaths, KINSHIP_PATH_MAX_DEPTH, PathEdge, RawPath } from './kinship-path';

interface PathPersonRow {
  id: string;
  branch_id: string | null;
  is_archived: boolean;
  profile_visibility: PrivacyVisibility;
  claimed_user_id: string | null;
  living_status: LivingStatus;
  is_minor_protected: boolean | null;
  birth_year_bs: number | null;
  birth_date_bs: string | null;
  birth_date_ad: string | Date | null;
}

/** The privacy engine types nullable columns as optional; map them without a cast. */
function privacyRecord(p: PathPersonRow) {
  return {
    id: p.id,
    branch_id: p.branch_id ?? undefined,
    is_archived: p.is_archived,
    profile_visibility: p.profile_visibility,
    claimed_user_id: p.claimed_user_id ?? undefined,
    living_status: p.living_status,
    is_minor_protected: Boolean(p.is_minor_protected),
    birth_year_bs: p.birth_year_bs ?? undefined,
    birth_date_bs: p.birth_date_bs ?? undefined,
    birth_date_ad: p.birth_date_ad,
  };
}

/**
 * KIN-04 (REL-FR-008/009). Kinship path from the signed-in member's own Person to a target, over VERIFIED
 * non-archived parent and spouse links only (the same edge definition the relatives distance uses).
 * Output is neutral relation steps; it never names a kinship term and never reveals a hidden Person.
 */
@Injectable()
export class KinshipPathService {
  constructor(
    private readonly db: DatabaseService,
    private readonly kinship: KinshipReadPort,
    private readonly privacy: PrivacyEngineService,
    private readonly circles: FamilyCirclesService,
  ) {}

  private notFound(): NotFoundException {
    return new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'No kinship path available' });
  }

  async getPath(targetId: string, viewer: ViewerContext | undefined, wantAlternates: boolean): Promise<KinshipPathResponseDto> {
    const origin = viewer?.personId;
    if (!viewer || !origin || !/^[0-9a-f-]{36}$/i.test(targetId)) throw this.notFound();

    const familyViewer = await this.circles.withCircles(viewer);
    // Persons within the depth bound over verified edges (non-archived, node-capped); the target must be among them.
    const reachable = await this.kinship.distancesFrom(origin, KINSHIP_PATH_MAX_DEPTH);
    if (!reachable.has(targetId)) throw this.notFound();
    const ids = [...reachable.keys()];

    const edgeRes = await this.db.query<PathEdge>(
      `WITH ${TYPED_EDGE_PREDICATE_SQL}
       SELECT a, b, kind FROM edges WHERE a = ANY($1::uuid[]) AND b = ANY($1::uuid[])`,
      [ids],
    );
    const found = findKinshipPaths(edgeRes.rows, origin, targetId, { maxAlternates: wantAlternates ? 3 : 0 });
    if (!found) throw this.notFound();

    const personRes = await this.db.query<PathPersonRow>(
      `SELECT id, branch_id, is_archived, profile_visibility, claimed_user_id, living_status, is_minor_protected,
              birth_year_bs, birth_date_bs, birth_date_ad
         FROM persons WHERE id = ANY($1::uuid[])`,
      [ids],
    );
    const persons = new Map(personRes.rows.map((p) => [p.id, p]));
    const target = persons.get(targetId);
    if (!target) throw this.notFound();

    // Someone the viewer may not see is only "a relative" on the way.
    const canSee = (id: string): boolean => {
      const p = persons.get(id);
      return id === origin || (!!p && this.privacy.isRecordVisible(privacyRecord(p), familyViewer));
    };
    if (!canSee(targetId)) throw this.notFound();

    const isAdmin = this.privacy.isAuthorizedAdmin(familyViewer, target.branch_id ?? undefined);
    if (wantAlternates && !isAdmin) {
      throw new ForbiddenException({ errorCode: ErrorCode.FORBIDDEN, message: 'Alternate paths are available to administrators only' });
    }

    const render = (p: RawPath): KinshipPathDto => ({
      nodes: p.nodes.map((id) => (canSee(id) ? { personId: id } : { hidden: true as const })),
      steps: p.steps,
      hops: p.steps.length,
    });
    const response: KinshipPathResponseDto = { path: render(found.canonical) };
    if (wantAlternates) response.alternates = found.alternates.map(render);
    return response;
  }
}
