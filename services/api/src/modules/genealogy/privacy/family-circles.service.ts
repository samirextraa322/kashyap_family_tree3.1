import { requestPlace, selectedFamilySql } from '../../../common/family/request-place';
import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { Role } from '@kashyap/contracts';
import { DatabaseService } from '../../../database/database.service';
import { accountMinorSql, livingMinorSql } from '../../../common/privacy/known-minor';
import { ApplicationSettingsService } from '../../application-settings';
import {
  CircleReach, CircleSubject, FamilyCircle, FamilyCircles, FamilyGraph, NO_CIRCLES, circleSeen, classifyCircles, relativesAncestors,
} from './family-circles';
import type { ViewerContext } from './privacy-engine.service';

/** Bounds of one walk. The near family is always read whole; only far line relatives can be cut by the cap. */
const MAX_GENERATIONS_UP = 40;
const LINE_PEOPLE_CAP = 20000;

/** VERIFIED links between Persons that are not archived, and marriages that stand. */
const linksSql = (family = selectedFamilySql(), bounded = false) => `
  links AS ${bounded ? 'MATERIALIZED' : 'NOT MATERIALIZED'} (
    SELECT l.parent_id, l.child_id FROM parent_links l
      JOIN persons a ON a.id = l.parent_id AND a.is_archived = FALSE
      JOIN persons b ON b.id = l.child_id AND b.is_archived = FALSE
     WHERE l.confidence = 'VERIFIED' AND l.parent_type IN ('BIOLOGICAL', 'ADOPTIVE')${family ? ` AND l.family_id = ${family}` : ''}),
  marriages AS ${bounded ? 'MATERIALIZED' : 'NOT MATERIALIZED'} (
    SELECT s.person_id, s.spouse_id FROM spouse_links s
      JOIN persons a ON a.id = s.person_id AND a.is_archived = FALSE
      JOIN persons b ON b.id = s.spouse_id AND b.is_archived = FALSE
     WHERE s.confidence = 'VERIFIED' AND (s.status IS NULL OR s.status IN ('CURRENT', 'WIDOWED'))${family ? ` AND s.family_id = ${family}` : ''}),
  couples AS ${bounded ? 'MATERIALIZED' : 'NOT MATERIALIZED'} (
    SELECT person_id AS a, spouse_id AS b FROM marriages ${bounded ? 'UNION' : 'UNION ALL'} SELECT spouse_id, person_id FROM marriages)`;

/**
 * Everything {@link classifyCircles} needs for the viewer $1: blood relatives (up at most $2 generations; the
 * near ones by N = $3), their spouses, and the few links behind the viewer's own and the children's spouses.
 */
const viewerLinksSql = (family = selectedFamilySql(), bounded = false) => `WITH RECURSIVE ${linksSql(family, bounded)},
  up(id, depth) AS (
    SELECT p.id, 0 FROM persons p WHERE p.id = $1 AND p.is_archived = FALSE
    UNION SELECT l.parent_id, up.depth + 1 FROM up JOIN links l ON l.child_id = up.id WHERE up.depth < $2),
  own(id) AS (SELECT id FROM up WHERE depth = 0 UNION SELECT l.child_id FROM own JOIN links l ON l.parent_id = own.id),
  near(id, room) AS (
    SELECT id, depth + 1 FROM up WHERE depth BETWEEN 1 AND $3
    UNION SELECT l.child_id, near.room - 1 FROM near JOIN links l ON l.parent_id = near.id WHERE near.room > 0),
  down(id) AS (SELECT id FROM up WHERE $4::boolean UNION SELECT l.child_id FROM down JOIN links l ON l.parent_id = down.id),
  blood AS MATERIALIZED (
    SELECT id FROM up UNION SELECT id FROM own UNION SELECT id FROM near
    UNION (SELECT id FROM down LIMIT ${LINE_PEOPLE_CAP})),
  mates AS MATERIALIZED (SELECT c.a, c.b FROM blood JOIN couples c ON c.a = blood.id),
  doors AS MATERIALIZED (
    SELECT b AS id, a = $1 AS mine FROM mates WHERE a = $1 OR a IN (SELECT child_id FROM links WHERE parent_id = $1)),
  in_laws AS MATERIALIZED (SELECT l.parent_id, l.child_id, d.mine FROM doors d JOIN links l ON l.child_id = d.id),
  siblings AS MATERIALIZED (SELECT l.parent_id, l.child_id FROM links l WHERE l.parent_id IN (SELECT parent_id FROM in_laws WHERE mine))
  SELECT 'P' AS kind, l.parent_id AS a, l.child_id AS b FROM links l
   WHERE l.parent_id IN (SELECT id FROM blood) AND l.child_id IN (SELECT id FROM blood)
  UNION SELECT 'P', parent_id, child_id FROM in_laws
  UNION SELECT 'P', parent_id, child_id FROM siblings
  UNION SELECT 'P', l.parent_id, l.child_id FROM links l WHERE l.parent_id IN (SELECT id FROM doors WHERE mine)
  UNION SELECT 'P', l.parent_id, l.child_id FROM links l WHERE l.parent_id IN (SELECT child_id FROM siblings)
  UNION SELECT 'S', a, b FROM mates`;

/**
 * The links that can connect the Person $1 to anyone whose near circles hold them: everyone within $2 steps,
 * and all ancestors of the Person and of their spouses (whose own descendants they and their spouses are).
 */
const aroundPersonSql = (family = selectedFamilySql(), bounded = false) => `WITH RECURSIVE ${linksSql(family, bounded)},
  steps(a, b) AS ${bounded ? 'MATERIALIZED' : 'NOT MATERIALIZED'} (
    SELECT parent_id, child_id FROM links ${bounded ? 'UNION' : 'UNION ALL'} SELECT child_id, parent_id FROM links ${bounded ? 'UNION' : 'UNION ALL'} SELECT a, b FROM couples),
  walk(id, depth) AS (
    SELECT p.id, 0 FROM persons p WHERE p.id = $1 AND p.is_archived = FALSE
    UNION SELECT s.b, walk.depth + 1 FROM walk JOIN steps s ON s.a = walk.id WHERE walk.depth < $2),
  above(id) AS (
    SELECT id FROM walk WHERE depth = 0 UNION SELECT b FROM couples WHERE a = $1
    UNION SELECT l.parent_id FROM above JOIN links l ON l.child_id = above.id),
  people AS MATERIALIZED (SELECT id FROM walk UNION SELECT id FROM above)
  SELECT 'P' AS kind, parent_id AS a, child_id AS b FROM links
   WHERE parent_id IN (SELECT id FROM people) AND child_id IN (SELECT id FROM people)
  UNION SELECT 'S', a, b FROM couples WHERE a IN (SELECT id FROM people) AND b IN (SELECT id FROM people)`;

const allLinksSql = () => `WITH ${linksSql()}
  SELECT 'P' AS kind, parent_id AS a, child_id AS b FROM links UNION SELECT 'S', a, b FROM couples`;

interface LinkRow { kind: 'P' | 'S'; a: string; b: string }
interface SubjectRow { id: string; profile_visibility: string; deceased: boolean; living_minor: boolean; show_in_family_line: boolean }

const graphOf = (rows: readonly LinkRow[]) => new FamilyGraph({
  parents: rows.filter((r) => r.kind === 'P').map((r) => [r.a, r.b] as const),
  couples: rows.filter((r) => r.kind === 'S').map((r) => [r.a, r.b] as const),
});

/**
 * Reads the family once per request and answers who the viewer sees, and in which circle. Nothing is kept
 * between requests: a removed link or a changed setting counts from the next one.
 */
@Injectable()
export class FamilyCirclesService {
  constructor(private readonly db: DatabaseService, private readonly settings: ApplicationSettingsService) {}

  /** The viewer with their circles. Safe to call again in the same request: it reads the family only once. */
  async withCircles<V extends ViewerContext | undefined>(viewer: V, client?: PoolClient): Promise<V> {
    if (!viewer) return viewer;
    const place = requestPlace();
    if (place && viewer.userId === place.accountId && (viewer.personId ?? null) !== place.personId) {
      viewer = { ...viewer, personId: place.personId ?? undefined, circles: undefined };
    }
    if (viewer.circles) return viewer;
    const verified = Boolean(viewer.isVerifiedMember || viewer.roles?.includes(Role.VERIFIED_MEMBER));
    return { ...viewer, circles: viewer.personId ? await this.forPerson(viewer.personId, verified, client) : NO_CIRCLES };
  }

  /** A linked account that is not a verified member yet sees only its close family, as before. */
  async forPerson(personId: string, verified: boolean, client?: PoolClient): Promise<FamilyCircles> {
    const reach = await this.settings.familyReach(client);
    const up = reach.lineGenerations === null ? MAX_GENERATIONS_UP : Math.max(reach.lineGenerations, relativesAncestors(reach));
    const rows = (await this.db.query<LinkRow>(
      viewerLinksSql(), [personId, verified ? up : 2, reach.relativesGenerations, verified], client)).rows;
    const graph = graphOf(rows);
    const circles = classifyCircles(personId, graph, reach, { withLine: verified });
    if (!verified) for (const [id, circle] of circles) if (circle !== 'CLOSE') circles.delete(id);

    const subjects = await this.subjects([...circles.keys()], client);
    return projectCircles(personId,graph,circles,subjects);
  }

  /**
   * The other way round, for notices about one Person: which of these members (by Person id) see them as close
   * family or relatives. One read of the family, however many members are asked about.
   */
  async viewersOf(personId: string, viewerPersonIds: readonly string[], client?: PoolClient,
    options: { withLine?: boolean } = {}): Promise<Map<string, { circle: FamilyCircle; immediate: boolean }>> {
    const result = new Map<string, { circle: FamilyCircle; immediate: boolean }>();
    if (!viewerPersonIds.length) return result;
    const reach: CircleReach = await this.settings.familyReach(client);
    const subject = (await this.subjects([personId], client)).get(personId);
    if (!subject) return result;
    // The family line reaches any distance, so it needs every link.
    const graph = graphOf((options.withLine
      ? await this.db.query<LinkRow>(allLinksSql(), [], client)
      : await this.db.query<LinkRow>(aroundPersonSql(), [personId, 2 * reach.relativesGenerations + 2], client)).rows);
    const nearest = new Set([...graph.parentsOf(personId), ...graph.childrenOf(personId), ...graph.spousesOf(personId)]);
    for (const viewer of new Set(viewerPersonIds)) {
      const circle = circleSeen(classifyCircles(viewer, graph, reach, { withLine: options.withLine === true }).get(personId), subject);
      if (circle) result.set(viewer, { circle, immediate: nearest.has(viewer) });
    }
    return result;
  }

  private async subjects(ids: string[], client?: PoolClient): Promise<Map<string, CircleSubject>> {
    if (!ids.length) return new Map();
    const rows = (await this.db.query<SubjectRow>(
      `SELECT p.id, p.profile_visibility, p.living_status = 'DECEASED' AS deceased, p.show_in_family_line,
              (${livingMinorSql('p')} OR (p.living_status <> 'DECEASED' AND ${accountMinorSql('a')})) AS living_minor
         FROM persons p LEFT JOIN user_accounts a ON a.id = p.claimed_user_id
        WHERE p.id = ANY($1::uuid[]) AND p.is_archived = FALSE`, [ids], client)).rows;
    return new Map(rows.map((r) => [r.id, {
      profileVisibility: r.profile_visibility, deceased: r.deceased, livingMinor: r.living_minor, showInFamilyLine: r.show_in_family_line,
    }]));
  }
}

/** R13: the same bounded viewer walk, projected for all live places in one statement.
 * Identifiers are fixed by this module; no request text is interpolated. */
export function severalCircleDataSql(): string {
  const walk = viewerLinksSql('m.family_id', true)
    .replaceAll('$1', 'm.person_id').replaceAll('$2', 'GREATEST(COALESCE(reach.line_generations,40),reach.relatives_generations+1)')
    .replaceAll('$3', 'reach.relatives_generations').replaceAll('$4', 'TRUE');
  const around=aroundPersonSql('m.family_id', true).replaceAll('$1','m.person_id').replaceAll('$2','2*reach.relatives_generations+2');
  return `WITH graph AS MATERIALIZED (${walk}), around_graph AS MATERIALIZED (${around}),
    ids AS (SELECT a AS id FROM graph UNION SELECT b FROM graph UNION SELECT m.person_id)
    SELECT COALESCE((SELECT jsonb_agg(g) FROM graph g),'[]'::jsonb) AS links,
      COALESCE((SELECT jsonb_agg(g) FROM around_graph g),'[]'::jsonb) AS around_links,
      COALESCE((SELECT jsonb_agg(s) FROM (
        SELECT p.id,p.profile_visibility,p.living_status='DECEASED' AS deceased,p.show_in_family_line,
          (${livingMinorSql('p')} OR (p.living_status<>'DECEASED' AND ${accountMinorSql('a')})) AS living_minor
        FROM persons p LEFT JOIN user_accounts a ON a.id=p.claimed_user_id
        WHERE p.id IN (SELECT id FROM ids) AND p.is_archived=FALSE) s),'[]'::jsonb) AS subjects`;
}
export interface SeveralCircleData {
  links: LinkRow[]; around_links: LinkRow[]; subjects: SubjectRow[];
  relatives_generations: number; line_generations: number | null;
}
/** Uses the canonical classification and subject-consent rules, without another read. */
export function severalCircles(personId: string, data: SeveralCircleData): FamilyCircles {
  const graph = graphOf(data.links);
  const classified = classifyCircles(personId, graph, {
    relativesGenerations: data.relatives_generations, lineGenerations: data.line_generations,
  }, {withLine:true});
  const subjects = new Map<string,CircleSubject>(data.subjects.map(subject=>[subject.id,{
    profileVisibility:subject.profile_visibility,deceased:subject.deceased,livingMinor:subject.living_minor,showInFamilyLine:subject.show_in_family_line,
  }]));
  return projectCircles(personId,graph,classified,subjects);
}

/** Same reverse near-circle decision as viewersOf (used by reply-count notices). */
export function severalMaySeeAuthor(authorId:string,viewerId:string,data:SeveralCircleData):boolean {
  const subject=data.subjects.find(s=>s.id===authorId);
  if(!subject)return false;
  return Boolean(circleSeen(classifyCircles(viewerId,graphOf(data.around_links),{
    relativesGenerations:data.relatives_generations,lineGenerations:data.line_generations,
  },{withLine:false}).get(authorId),{
    profileVisibility:subject.profile_visibility,deceased:subject.deceased,livingMinor:subject.living_minor,showInFamilyLine:subject.show_in_family_line,
  }));
}

/** The subject projection is shared by single-place and batched circle reads. */
function projectCircles(personId:string,graph:FamilyGraph,circles:ReadonlyMap<string,FamilyCircle>,subjects:ReadonlyMap<string,CircleSubject>):FamilyCircles {
    const seen = new Map<string, FamilyCircle>();
    for (const [id, circle] of circles) {
      const subject = subjects.get(id);
      const shown = id === personId ? circle : subject && circleSeen(circle, subject);
      if (shown) seen.set(id, shown);
    }
    const immediate = [...graph.parentsOf(personId), ...graph.childrenOf(personId), ...graph.spousesOf(personId)];
    return { seen, immediate: new Set(immediate.filter((id) => seen.has(id))) };
}
