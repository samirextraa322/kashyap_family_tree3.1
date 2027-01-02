import { requestPlace, selectedFamilySql } from '../../../common/family/request-place';
import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { Role } from '@kashyap/contracts';
import { DatabaseService } from '../../../database/database.service';
import { accountMinorSql, livingMinorSql } from '../../../common/privacy/known-minor';
import { pureRequestRead } from '../../../database/request-query-budget';
import { ApplicationSettingsService, familyReachColumnsSql, familyReachOf, type FamilyReachRow } from '../../application-settings';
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

/** Each walk row probes one base-table endpoint, then both endpoint primary keys.
 * OFFSET 0 keeps these correlated lookups from flattening into whole-relation joins. */
const parentProbeSql = (id: string, endpoint: 'parent_id' | 'child_id', family: string) => `
  SELECT l.parent_id, l.child_id FROM
    LATERAL (SELECT parent_id, child_id FROM parent_links WHERE ${endpoint} = ${id}
      AND confidence = 'VERIFIED' AND parent_type IN ('BIOLOGICAL', 'ADOPTIVE')${family ? ` AND family_id = ${family}` : ''} OFFSET 0) l
    CROSS JOIN LATERAL (SELECT id FROM persons WHERE id = l.parent_id AND is_archived = FALSE OFFSET 0) a
    CROSS JOIN LATERAL (SELECT id FROM persons WHERE id = l.child_id AND is_archived = FALSE OFFSET 0) b`;

const coupleProbeSql = (id: string, family: string, bounded: boolean) => ['person_id', 'spouse_id'].map(endpoint => `
  SELECT ${endpoint === 'person_id' ? 'l.person_id AS a, l.spouse_id AS b' : 'l.spouse_id AS a, l.person_id AS b'} FROM
    LATERAL (SELECT person_id, spouse_id FROM spouse_links WHERE ${endpoint} = ${id}
      AND confidence = 'VERIFIED' AND (status IS NULL OR status IN ('CURRENT', 'WIDOWED'))${family ? ` AND family_id = ${family}` : ''} OFFSET 0) l
    CROSS JOIN LATERAL (SELECT id FROM persons WHERE id = l.person_id AND is_archived = FALSE OFFSET 0) a
    CROSS JOIN LATERAL (SELECT id FROM persons WHERE id = l.spouse_id AND is_archived = FALSE OFFSET 0) b`).join(bounded ? ' UNION ' : ' UNION ALL ');

/** Same depth/room states and blood cap as the original viewer walk. */
const viewerLinksSql = (family = selectedFamilySql(), bounded = false) => `WITH RECURSIVE
  up(id, depth) AS (
    SELECT p.id, 0 FROM persons p WHERE p.id = $1 AND p.is_archived = FALSE
    UNION SELECT l.parent_id, up.depth + 1 FROM up CROSS JOIN LATERAL (${parentProbeSql('up.id', 'child_id', family)}) l WHERE up.depth < $2),
  own(id) AS (SELECT id FROM up WHERE depth = 0 UNION SELECT l.child_id FROM own CROSS JOIN LATERAL (${parentProbeSql('own.id', 'parent_id', family)}) l),
  near(id, room) AS (
    SELECT id, depth + 1 FROM up WHERE depth BETWEEN 1 AND $3
    UNION SELECT l.child_id, near.room - 1 FROM near CROSS JOIN LATERAL (${parentProbeSql('near.id', 'parent_id', family)}) l WHERE near.room > 0),
  down(id) AS (SELECT id FROM up WHERE $4::boolean UNION SELECT l.child_id FROM down CROSS JOIN LATERAL (${parentProbeSql('down.id', 'parent_id', family)}) l),
  blood AS MATERIALIZED (
    SELECT id FROM up UNION SELECT id FROM own UNION SELECT id FROM near
    UNION (SELECT id FROM down LIMIT ${LINE_PEOPLE_CAP})),
  mates AS MATERIALIZED (SELECT c.a, c.b FROM blood CROSS JOIN LATERAL (${coupleProbeSql('blood.id', family, bounded)}) c),
  doors AS MATERIALIZED (
    SELECT b AS id, a = $1 AS mine FROM mates WHERE a = $1 OR a IN (SELECT child_id FROM (${parentProbeSql('$1', 'parent_id', family)}) children)),
  in_laws AS MATERIALIZED (SELECT l.parent_id, l.child_id, d.mine FROM doors d CROSS JOIN LATERAL (${parentProbeSql('d.id', 'child_id', family)}) l),
  siblings AS MATERIALIZED (SELECT l.parent_id, l.child_id FROM (SELECT DISTINCT parent_id FROM in_laws WHERE mine) i
    CROSS JOIN LATERAL (${parentProbeSql('i.parent_id', 'parent_id', family)}) l)
  SELECT 'P' AS kind, l.parent_id AS a, l.child_id AS b FROM blood x CROSS JOIN LATERAL (${parentProbeSql('x.id', 'parent_id', family)}) l
   WHERE l.child_id IN (SELECT id FROM blood)
  UNION SELECT 'P', parent_id, child_id FROM in_laws
  UNION SELECT 'P', parent_id, child_id FROM siblings
  UNION SELECT 'P', l.parent_id, l.child_id FROM doors d CROSS JOIN LATERAL (${parentProbeSql('d.id', 'parent_id', family)}) l WHERE d.mine
  UNION SELECT 'P', l.parent_id, l.child_id FROM siblings s CROSS JOIN LATERAL (${parentProbeSql('s.child_id', 'parent_id', family)}) l
  UNION SELECT 'S', a, b FROM mates`;

/** Same bounded reverse walk, followed by the unbounded ancestor closure. */
const aroundPersonSql = (family = selectedFamilySql(), bounded = false) => `WITH RECURSIVE
  walk(id, depth) AS (
    SELECT p.id, 0 FROM persons p WHERE p.id = $1 AND p.is_archived = FALSE
    UNION SELECT s.b, walk.depth + 1 FROM walk CROSS JOIN LATERAL (
      SELECT child_id AS b FROM (${parentProbeSql('walk.id', 'parent_id', family)}) children
      ${bounded ? 'UNION' : 'UNION ALL'} SELECT parent_id FROM (${parentProbeSql('walk.id', 'child_id', family)}) parents
      ${bounded ? 'UNION' : 'UNION ALL'} SELECT b FROM (${coupleProbeSql('walk.id', family, bounded)}) partners
    ) s WHERE walk.depth < $2),
  above(id) AS (
    SELECT id FROM walk WHERE depth = 0 UNION SELECT b FROM (${coupleProbeSql('$1', family, bounded)}) partners
    UNION SELECT l.parent_id FROM above CROSS JOIN LATERAL (${parentProbeSql('above.id', 'child_id', family)}) l),
  people AS MATERIALIZED (SELECT id FROM walk UNION SELECT id FROM above)
  SELECT 'P' AS kind, l.parent_id AS a, l.child_id AS b FROM people x CROSS JOIN LATERAL (${parentProbeSql('x.id', 'parent_id', family)}) l
   WHERE l.child_id IN (SELECT id FROM people)
  UNION SELECT 'S', c.a, c.b FROM people x CROSS JOIN LATERAL (${coupleProbeSql('x.id', family, bounded)}) c
   WHERE c.b IN (SELECT id FROM people)`;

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
    // The two reach settings, the links and the facts about everyone in them in one statement. It only reads, so
    // what the request already knows (no private branch, no other family) stays known.
    const data = (await pureRequestRead(() => this.db.query<ViewerCircleData & { reach: FamilyReachRow[] }>(
      `WITH reach AS MATERIALIZED (SELECT ${familyReachColumnsSql()})
       SELECT reach.rows AS reach, circle.links, circle.subjects FROM reach
        CROSS JOIN LATERAL (${viewerCircleDataSql('$1::uuid', '$2::boolean', 'reach.relatives', 'reach.line')}) circle`,
      [personId, verified], client))).rows[0];
    return viewerCircles(personId, verified, familyReachOf(data.reach), data);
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
      circleSubjectsSql('$1::uuid[]'), [ids], client)).rows;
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
/** Aggregate feed walks share one verified edge set and carry family keys through recursion. */
export function severalCircleSetsSql():string {
  return `WITH RECURSIVE
    links AS MATERIALIZED (SELECT l.family_id,l.parent_id,l.child_id FROM parent_links l
      JOIN live m ON m.family_id=l.family_id JOIN persons a ON a.id=l.parent_id AND NOT a.is_archived
      JOIN persons b ON b.id=l.child_id AND NOT b.is_archived
      WHERE l.confidence='VERIFIED' AND l.parent_type IN ('BIOLOGICAL','ADOPTIVE')),
    marriages AS MATERIALIZED (SELECT s.family_id,s.person_id AS a,s.spouse_id AS b FROM spouse_links s
      JOIN live m ON m.family_id=s.family_id JOIN persons a ON a.id=s.person_id AND NOT a.is_archived
      JOIN persons b ON b.id=s.spouse_id AND NOT b.is_archived
      WHERE s.confidence='VERIFIED' AND (s.status IS NULL OR s.status IN ('CURRENT','WIDOWED'))),
    couples AS MATERIALIZED (SELECT * FROM marriages UNION SELECT family_id,b,a FROM marriages),
    parent_map AS MATERIALIZED (SELECT COALESCE(jsonb_object_agg(id,ids),'{}'::jsonb) AS data FROM
      (SELECT family_id::text||':'||child_id::text AS id,jsonb_agg(parent_id) AS ids FROM links GROUP BY family_id,child_id) edges),
    child_map AS MATERIALIZED (SELECT COALESCE(jsonb_object_agg(id,ids),'{}'::jsonb) AS data FROM
      (SELECT family_id::text||':'||parent_id::text AS id,jsonb_agg(child_id) AS ids FROM links GROUP BY family_id,parent_id) edges),
    up(family_id,id,depth) AS (SELECT family_id,person_id,0 FROM live
      UNION SELECT u.family_id,l.id::uuid,u.depth+1 FROM up u CROSS JOIN parent_map edges
        CROSS JOIN LATERAL jsonb_array_elements_text(edges.data->(u.family_id::text||':'||u.id::text)) l(id) CROSS JOIN reach WHERE u.depth<GREATEST(COALESCE(reach.line_generations,40),reach.relatives_generations+1)),
    own(family_id,id) AS (SELECT family_id,id FROM up WHERE depth=0
      UNION SELECT o.family_id,l.id::uuid FROM own o CROSS JOIN child_map edges CROSS JOIN LATERAL jsonb_array_elements_text(edges.data->(o.family_id::text||':'||o.id::text)) l(id)),
    near(family_id,id,room) AS (SELECT family_id,id,depth+1 FROM up CROSS JOIN reach WHERE depth BETWEEN 1 AND reach.relatives_generations
      UNION SELECT n.family_id,l.id::uuid,n.room-1 FROM near n CROSS JOIN child_map edges CROSS JOIN LATERAL jsonb_array_elements_text(edges.data->(n.family_id::text||':'||n.id::text)) l(id) WHERE n.room>0),
    down(family_id,id) AS (SELECT family_id,id FROM up
      UNION SELECT d.family_id,l.id::uuid FROM down d CROSS JOIN child_map edges CROSS JOIN LATERAL jsonb_array_elements_text(edges.data->(d.family_id::text||':'||d.id::text)) l(id)),
    blood AS MATERIALIZED (SELECT family_id,id FROM up UNION SELECT family_id,id FROM own UNION SELECT family_id,id FROM near
      UNION SELECT m.family_id,d.id FROM live m CROSS JOIN LATERAL (SELECT id FROM down WHERE family_id=m.family_id LIMIT ${LINE_PEOPLE_CAP}) d),
    mates AS MATERIALIZED (SELECT c.* FROM couples c JOIN blood b ON b.family_id=c.family_id AND b.id=c.a),
    doors AS MATERIALIZED (SELECT c.family_id,c.b AS id,c.a=m.person_id AS mine FROM mates c JOIN live m USING(family_id)
      WHERE c.a=m.person_id OR EXISTS(SELECT 1 FROM links l WHERE l.family_id=c.family_id AND l.parent_id=m.person_id AND l.child_id=c.a)),
    in_laws AS MATERIALIZED (SELECT l.*,d.mine FROM doors d JOIN links l ON l.family_id=d.family_id AND l.child_id=d.id),
    siblings AS MATERIALIZED (SELECT l.* FROM links l WHERE EXISTS(SELECT 1 FROM in_laws i WHERE i.family_id=l.family_id AND i.parent_id=l.parent_id AND i.mine)),
    graph AS MATERIALIZED (
      SELECT l.family_id,'P'::text AS kind,l.parent_id AS a,l.child_id AS b FROM links l
        JOIN blood a ON a.family_id=l.family_id AND a.id=l.parent_id JOIN blood b ON b.family_id=l.family_id AND b.id=l.child_id
      UNION SELECT family_id,'P',parent_id,child_id FROM in_laws
      UNION SELECT family_id,'P',parent_id,child_id FROM siblings
      UNION SELECT l.family_id,'P',l.parent_id,l.child_id FROM links l JOIN doors d ON d.family_id=l.family_id AND d.id=l.parent_id AND d.mine
      UNION SELECT l.family_id,'P',l.parent_id,l.child_id FROM links l JOIN siblings s ON s.family_id=l.family_id AND s.child_id=l.parent_id
      UNION SELECT family_id,'S',a,b FROM mates),
    steps AS MATERIALIZED (SELECT family_id,parent_id AS a,child_id AS b FROM links UNION SELECT family_id,child_id,parent_id FROM links UNION SELECT * FROM couples),
    step_map AS MATERIALIZED (SELECT COALESCE(jsonb_object_agg(id,ids),'{}'::jsonb) AS data FROM
      (SELECT family_id::text||':'||a::text AS id,jsonb_agg(b) AS ids FROM steps GROUP BY family_id,a) edges),
    walk(family_id,id,depth) AS (SELECT family_id,person_id,0 FROM live
      UNION SELECT w.family_id,s.id::uuid,w.depth+1 FROM walk w CROSS JOIN step_map edges
        CROSS JOIN LATERAL jsonb_array_elements_text(edges.data->(w.family_id::text||':'||w.id::text)) s(id) CROSS JOIN reach
        WHERE w.depth<2*reach.relatives_generations+2),
    above(family_id,id) AS (SELECT family_id,id FROM walk WHERE depth=0
      UNION SELECT c.family_id,c.b FROM couples c JOIN live m ON m.family_id=c.family_id AND m.person_id=c.a
      UNION SELECT a.family_id,l.id::uuid FROM above a CROSS JOIN parent_map edges CROSS JOIN LATERAL jsonb_array_elements_text(edges.data->(a.family_id::text||':'||a.id::text)) l(id)),
    people AS MATERIALIZED (SELECT family_id,id FROM walk UNION SELECT family_id,id FROM above),
    around_graph AS MATERIALIZED (SELECT l.family_id,'P'::text AS kind,l.parent_id AS a,l.child_id AS b FROM links l
      JOIN people a ON a.family_id=l.family_id AND a.id=l.parent_id JOIN people b ON b.family_id=l.family_id AND b.id=l.child_id
      UNION SELECT c.family_id,'S',c.a,c.b FROM couples c JOIN people a ON a.family_id=c.family_id AND a.id=c.a JOIN people b ON b.family_id=c.family_id AND b.id=c.b),
    ids AS (SELECT family_id,a AS id FROM graph UNION SELECT family_id,b FROM graph UNION SELECT family_id,person_id FROM live),
    subjects AS MATERIALIZED (SELECT ids.family_id,p.id,p.profile_visibility,p.living_status='DECEASED' AS deceased,p.show_in_family_line,
      (${livingMinorSql('p')} OR (p.living_status<>'DECEASED' AND ${accountMinorSql('a')})) AS living_minor
      FROM ids JOIN persons p ON p.id=ids.id AND NOT p.is_archived LEFT JOIN user_accounts a ON a.id=p.claimed_user_id)
    SELECT m.family_id,COALESCE(g.links,'[]'::jsonb) AS links,COALESCE(a.around_links,'[]'::jsonb) AS around_links,COALESCE(s.subjects,'[]'::jsonb) AS subjects FROM live m
      LEFT JOIN (SELECT family_id,jsonb_agg(g) AS links FROM graph g GROUP BY family_id) g USING(family_id)
      LEFT JOIN (SELECT family_id,jsonb_agg(edge) AS around_links FROM around_graph edge GROUP BY family_id) a USING(family_id)
      LEFT JOIN (SELECT family_id,jsonb_agg(s) AS subjects FROM subjects s GROUP BY family_id) s USING(family_id)`;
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

/** Shared subject consent/minor projection, also used by bounded bulk reads. */
const circleSubjectsSql = (ids: string) => `SELECT p.id, p.profile_visibility, p.living_status = 'DECEASED' AS deceased, p.show_in_family_line,
              (${livingMinorSql('p')} OR (p.living_status <> 'DECEASED' AND ${accountMinorSql('a')})) AS living_minor
         FROM persons p LEFT JOIN user_accounts a ON a.id = p.claimed_user_id
        WHERE p.id = ANY(${ids}) AND p.is_archived = FALSE`;

export interface ViewerCircleData { links: LinkRow[]; subjects: SubjectRow[] }
/** One viewer walk and subject projection, using the same SQL as forPerson. */
export function viewerCircleDataSql(person: string, verified: string, relatives: string, line: string): string {
  const expressions:Record<string,string>={
    '$1':person,
    '$2':`CASE WHEN ${verified} THEN GREATEST(COALESCE(${line},${MAX_GENERATIONS_UP}),${relatives}+1) ELSE 2 END`,
    '$3':relatives,'$4':verified,
  };
  const walk=viewerLinksSql().replace(/\$[1-4]\b/g,parameter=>expressions[parameter]);
  return `WITH graph AS MATERIALIZED (${walk}),
    ids AS (SELECT a AS id FROM graph UNION SELECT b FROM graph UNION SELECT ${person})
    SELECT COALESCE((SELECT jsonb_agg(g) FROM graph g),'[]'::jsonb) AS links,
      COALESCE((SELECT jsonb_agg(s) FROM (${circleSubjectsSql('ARRAY(SELECT id FROM ids)')}) s),'[]'::jsonb) AS subjects`;
}
export function viewerCircles(personId: string, verified: boolean,
  reach: {relativesGenerations: number; lineGenerations: number | null}, data: ViewerCircleData): FamilyCircles {
  const graph=graphOf(data.links);
  const circles=classifyCircles(personId,graph,reach,{withLine:verified});
  if(!verified)for(const [id,circle] of circles)if(circle!=='CLOSE')circles.delete(id);
  return projectCircles(personId,graph,circles,new Map(data.subjects.map(s=>[s.id,{
    profileVisibility:s.profile_visibility,deceased:s.deceased,livingMinor:s.living_minor,showInFamilyLine:s.show_in_family_line,
  }])));
}
