import type { Gender, LivingStatus, PrivacyVisibility, TreeNodeDto } from '@kashyap/contracts';
import { Gender as G, LivingStatus as L } from '@kashyap/contracts';
import { livingMinorSql } from '../../common/privacy/known-minor';
import type { DatabaseService } from '../../database/database.service';
import type { PrivacyEngineService, ViewerContext } from './privacy/privacy-engine.service';

/** Maximum person records retained and emitted, including the root and spouses. */
export const TREE_PEOPLE_BUDGET = 300;

interface TreePerson {
  id: string;
  gender: Gender;
  generation: number;
  living_status: LivingStatus;
  is_claimed: boolean;
  is_archived: boolean;
  is_minor_protected: boolean;
  branch_id?: string;
  profile_visibility: PrivacyVisibility;
  claimed_user_id?: string;
  birth_year_bs?: number;
  birth_date_bs?: string;
  birth_date_ad?: string;
}

const PEOPLE_SQL = `SELECT id, gender, generation, living_status, is_claimed, is_archived, is_minor_protected, branch_id,
  profile_visibility, claimed_user_id, birth_year_bs, birth_date_bs, birth_date_ad
  FROM persons WHERE id = ANY($1::uuid[]) AND is_archived = FALSE`;
/**
 * Only selected person records cross the SQL boundary. Counts scan visible edges in PostgreSQL,
 * but never materialize the unbounded neighbourhood in the application (or in a CTE).
 * $4 is the remaining record allowance, $5/$6 the viewer's visible people/admin branches,
 * $7 global authority, $8 the viewer's account. Names and links are restricted to the cache.
 * LATERAL with OFFSET 0 keeps every lookup on its index. With a plain join PostgreSQL read both whole tables for every
 * person when it had no statistics yet (new server, restored backup, big import): 86 seconds for one generation.
 */
function aroundSql(): string {
  return `WITH edges AS NOT MATERIALIZED (
    SELECT q.id, 'P'::text AS kind, l.parent_id AS a, l.child_id AS b, l.created_at, l.parent_id AS other, 0 AS priority
    FROM unnest($1::uuid[]) q(id) CROSS JOIN LATERAL (SELECT * FROM parent_links WHERE child_id = q.id OFFSET 0) l
    UNION ALL
    SELECT q.id, 'P', l.parent_id, l.child_id, l.created_at, l.child_id, 2
    FROM unnest($1::uuid[]) q(id) CROSS JOIN LATERAL (SELECT * FROM parent_links WHERE parent_id = q.id OFFSET 0) l
    UNION ALL
    SELECT q.id, 'S', l.person_id, l.spouse_id, l.created_at, l.spouse_id, 1
    FROM unnest($1::uuid[]) q(id) CROSS JOIN LATERAL (SELECT * FROM spouse_links WHERE person_id = q.id OFFSET 0) l
    WHERE l.status IS NULL OR l.status <> 'CANCELLED'
    UNION ALL
    SELECT q.id, 'S', l.person_id, l.spouse_id, l.created_at, l.person_id, 1
    FROM unnest($1::uuid[]) q(id) CROSS JOIN LATERAL (SELECT * FROM spouse_links WHERE spouse_id = q.id OFFSET 0) l
    WHERE l.status IS NULL OR l.status <> 'CANCELLED'
  ), visible AS NOT MATERIALIZED (
    SELECT e.* FROM edges e CROSS JOIN LATERAL (SELECT * FROM persons WHERE id = e.other OFFSET 0) p
    WHERE p.is_archived = FALSE AND (
      $7::boolean OR p.branch_id = ANY($6::uuid[]) OR p.id = ANY($5::uuid[])
      OR p.claimed_user_id = $8::uuid
      OR (COALESCE(p.profile_visibility::text, 'PUBLIC') = 'PUBLIC' AND NOT ${livingMinorSql('p')}))
  ), candidates AS MATERIALIZED (
    SELECT other FROM visible WHERE other <> ALL($2::uuid[])
    GROUP BY other ORDER BY min(CASE WHEN kind = 'P' AND a = ANY($9::uuid[]) AND b <> $10::uuid
      THEN -1 ELSE priority END), min(array_position($1::uuid[], id)), min(created_at), min(a::text), min(b::text), other
    LIMIT $4
  ), kept AS MATERIALIZED (
    SELECT unnest($2::uuid[]) AS id UNION SELECT other FROM candidates
  )
  SELECT 'persons' AS part, p.id, to_jsonb(p) AS person, NULL::jsonb AS links,
    NULL::jsonb AS totals, NULL::jsonb AS name, NULL::bigint AS place
  FROM (SELECT id, gender, generation, living_status, is_claimed, is_archived, is_minor_protected,
    branch_id, profile_visibility, claimed_user_id, birth_year_bs, birth_date_bs, birth_date_ad FROM persons) p
  JOIN candidates c ON p.id = c.other
  UNION ALL
  SELECT 'around', q.id, NULL,
    (SELECT COALESCE(jsonb_agg(jsonb_build_object('kind', v.kind, 'a', v.a, 'b', v.b)
       ORDER BY v.created_at, v.a, v.b, v.kind), '[]'::jsonb)
     FROM visible v WHERE v.id = q.id AND v.other IN (SELECT id FROM kept)),
    (SELECT jsonb_build_object(
       'parents', count(DISTINCT other) FILTER (WHERE kind = 'P' AND b = q.id),
       'children', count(DISTINCT other) FILTER (WHERE kind = 'P' AND a = q.id),
       'spouses', count(DISTINCT other) FILTER (WHERE kind = 'S')) FROM visible WHERE id = q.id), NULL, NULL
  FROM unnest($1::uuid[]) q(id)
  UNION ALL
  SELECT 'names', n.person_id, NULL, NULL, NULL,
    jsonb_build_object('person_id', n.person_id, 'language', n.language, 'full_name', n.full_name), n.place
  FROM (SELECT person_id, language, full_name,
    row_number() OVER (ORDER BY is_primary DESC, created_at ASC, id) AS place
    FROM person_names WHERE person_id = ANY($3::uuid[])) n
  ORDER BY part, place`;
}

type NameRow = { person_id: string; language: string; full_name: string };
type LinkRow = { kind: 'P' | 'S'; a: string; b: string };
type AroundRow = {
  part: 'around' | 'names' | 'persons'; id: string; person: TreePerson;
  links: LinkRow[]; totals: { parents: number; children: number; spouses: number }; name: NameRow;
};

/** A person with a name in one language only is shown by that name, never as unknown. */
function treeNames(names: ReadonlyArray<{ language: string; full_name: string }>): { nameNepali: string; nameEnglish: string } {
  const pick = (language: string) => names.find((n) => n.language === language)?.full_name || names[0]?.full_name;
  return { nameNepali: pick('ne') || 'अज्ञात', nameEnglish: pick('en') || 'Unknown' };
}

/**
 * Reads one part of the tree, a generation at a time: one query per generation however many people are in it.
 * `viewer` already carries their circles. Only people the viewer may see are drawn or counted.
 */
export class TreeReader {
  private readonly parents = new Map<string, string[]>();
  private readonly children = new Map<string, string[]>();
  private readonly spouses = new Map<string, string[]>();
  private readonly linked = new Set<string>();
  /** Looked up already; null when the viewer may not see them. */
  private readonly people = new Map<string, TreePerson | null>();
  private readonly shown = new Set<string>();
  private capped = false;
  private rootId!: string;
  private readonly totals = new Map<string, AroundRow['totals']>();

  constructor(
    private readonly db: DatabaseService, private readonly privacy: PrivacyEngineService,
    private readonly viewer: ViewerContext | undefined, private readonly budget = TREE_PEOPLE_BUDGET,
  ) {}

  /** Null when the viewer may not see the person in the middle. */
  async read(rootId: string, up: number, down: number): Promise<TreeNodeDto | null> {
    this.rootId = rootId;
    await this.loadPeople([rootId]);
    if (!this.people.get(rootId)) return null;
    this.shown.add(rootId);
    const nodes = new Map<string, { children: string[]; ancestors: string[]; spouses: string[] }>();
    const node = (id: string) => {
      const known = nodes.get(id) ?? { children: [], ancestors: [], spouses: [] };
      nodes.set(id, known);
      return known;
    };
    await this.loadAround([rootId]);

    // Parents of the same child each get their own place, so neither is drawn as the other's spouse.
    const coParents = new Set<string>();
    const spouseFolds = new Set<string>();
    const mates = (ids: string[]) => {
      for (const id of ids) {
        spouseFolds.add(id);
        for (const mate of this.visible(this.spouses, id)) {
          if (this.shown.has(mate) || coParents.has(mate) || this.shown.size >= this.budget) continue;
          this.shown.add(mate);
          node(id).spouses.push(mate);
        }
      }
    };

    // Small trees retain the legacy shape. On a capped tree, siblings use their parent's
    // existing children array, ahead of remote generations, without adding a DTO field.
    const siblings = () => {
      if (!this.capped || up <= 0) return;
      for (const parent of this.visible(this.parents, rootId)) {
        if (!this.shown.has(parent)) continue;
        for (const sibling of this.visible(this.children, parent)) {
          if (this.shown.has(sibling) || this.shown.size >= this.budget) continue;
          this.shown.add(sibling);
          node(parent).children.push(sibling);
        }
      }
    };

    let level = [rootId];
    for (let step = 0; step < up && level.length; step++) {
      const next: string[] = [];
      for (const id of level) {
        let group = this.visible(this.parents, id).filter((p) => !this.shown.has(p));
        if (step > 0 && (this.partly(this.parents, id) || this.shown.size + group.length > this.budget)) continue;
        group = group.slice(0, Math.max(0, this.budget - this.shown.size));
        for (const parent of group) {
          this.shown.add(parent);
          coParents.add(parent);
          node(id).ancestors.push(parent);
          next.push(parent);
        }
      }
      await this.loadAround(next);
      siblings();
      if (step + 1 < up) mates(next);
      level = next;
    }

    level = [rootId];
    if (up > 0 || down > 0) mates(level);
    for (let step = 0; step < down && level.length; step++) {
      const next: string[] = [];
      for (const id of level) {
        let group = this.visible(this.children, id).filter((c) => !this.shown.has(c));
        if (step > 0 && (this.partly(this.children, id) || this.shown.size + group.length > this.budget)) continue;
        group = group.slice(0, Math.max(0, this.budget - this.shown.size));
        for (const child of group) {
          this.shown.add(child);
          node(id).children.push(child);
          next.push(child);
        }
      }
      await this.loadAround(next);
      siblings();
      if (step + 1 < down) mates(next);
      level = next;
    }
    // Spouses have relatives of their own to count; the names of everybody drawn come with them.
    const names = new Map<string, NameRow[]>();
    for (const row of await this.loadAround([...this.shown], [...this.shown])) {
      names.set(row.person_id, [...(names.get(row.person_id) ?? []), row]);
    }
    const draw = (id: string): TreeNodeDto => {
      const p = this.people.get(id)!;
      const place = nodes.get(id);
      // Released clients have no spouse-fold field: use their existing more-people signal.
      const omittedSpouses = spouseFolds.has(id) ? Math.max(0, (this.totals.get(id)?.spouses ?? 0)
        - this.visible(this.spouses, id).filter((other) => this.shown.has(other)).length) : 0;
      const hiddenChildren = this.folded(this.children, id) + omittedSpouses;
      const hiddenAncestors = this.folded(this.parents, id);
      const nameOnly = this.privacy.isNameOnly(this.viewer, id, p.branch_id);
      return {
        id,
        ...treeNames(names.get(id) ?? []),
        gender: nameOnly ? G.UNKNOWN : p.gender,
        generation: p.generation,
        livingStatus: nameOnly ? L.UNKNOWN : p.living_status,
        isClaimed: nameOnly ? false : p.is_claimed,
        spouses: (place?.spouses ?? []).map(draw),
        children: (place?.children ?? []).map(draw),
        ancestors: (place?.ancestors ?? []).map(draw),
        hasMoreAncestors: hiddenAncestors > 0,
        hasMoreDescendants: hiddenChildren > 0,
        hiddenChildren,
        hiddenAncestors,
        ...(nameOnly ? { nameOnly } : {}),
      };
    };
    return draw(rootId);
  }

  private visible(links: Map<string, string[]>, id: string): string[] {
    return (links.get(id) ?? []).filter((other) => this.people.get(other));
  }

  /** Only some of this group were read: beyond the first step a group is drawn whole or folded whole. */
  private partly(links: Map<string, string[]>, id: string): boolean {
    return this.visible(links, id).length < (this.totals.get(id)?.[links === this.children ? 'children' : 'parents'] ?? 0);
  }

  /** People this viewer may see, next to `id`, who are not in this answer. */
  private folded(links: Map<string, string[]>, id: string): number {
    const total = this.totals.get(id)?.[links === this.children ? 'children' : 'parents'] ?? 0;
    return Math.max(0, total - this.visible(links, id).filter((other) => this.shown.has(other)).length);
  }

  /** Returns the name rows of `named`. */
  private async loadAround(ids: string[], named: string[] = []): Promise<NameRow[]> {
    const missing = ids.filter((id) => !this.linked.has(id));
    if (!missing.length && !named.length) return [];
    const asked = new Set(missing);
    for (const id of missing) this.linked.add(id);
    const add = (map: Map<string, string[]>, id: string, other: string) => {
      if (!asked.has(id)) return;
      const list = map.get(id) ?? [];
      if (!list.includes(other)) map.set(id, [...list, other]);
    };
    const viewer = this.viewer;
    // Delegate authority decisions to the same engine used by record visibility.
    const branches = [...new Set([
      ...(viewer?.branchIds ?? []), ...(viewer?.branchId ? [viewer.branchId] : []),
      ...(viewer?.roleAssignments ?? []).flatMap((r) => r.branchId ? [r.branchId] : []),
    ])].filter((id) => this.privacy.isAuthorizedAdmin(viewer, id));
    const visibleIds = viewer?.personId
      ? [viewer.personId, ...(viewer.circles?.seen.keys() ?? [])] : [];
    const rows = (await this.db.query<AroundRow>(aroundSql(), [
      missing, [...this.people.keys()], named, Math.max(0, this.budget - this.people.size),
      visibleIds, branches, this.privacy.isAuthorizedAdmin(viewer), viewer?.userId ?? null, this.visible(this.parents, this.rootId), this.rootId,
    ])).rows;
    for (const row of rows) {
      if (row.part === 'persons' && this.privacy.isRecordVisible(row.person, viewer)) {
        this.people.set(row.id, row.person);
      }
      if (row.part === 'around') {
        this.totals.set(row.id, row.totals);
        const distinct = (kind: 'P' | 'S', end: 'a' | 'b') => new Set(row.links
          .filter((l) => l.kind === kind && (kind === 'S' || l[end] === row.id))
          .map((l) => l.a === row.id ? l.b : l.a)).size;
        if (row.totals.parents > distinct('P', 'b') || row.totals.children > distinct('P', 'a')
          || row.totals.spouses > distinct('S', 'a')) this.capped = true;
        for (const { kind, a, b } of row.links) {
          add(kind === 'P' ? this.children : this.spouses, a, b);
          add(kind === 'P' ? this.parents : this.spouses, b, a);
        }
      }
    }
    return rows.filter((r) => r.part === 'names').map((r) => r.name);
  }

  private async loadPeople(ids: string[]): Promise<void> {
    const missing = [...new Set(ids)].filter((id) => !this.people.has(id));
    if (!missing.length) return;
    for (const id of missing) this.people.set(id, null);
    for (const p of (await this.db.query<TreePerson>(PEOPLE_SQL, [missing])).rows) {
      if (this.privacy.isRecordVisible(p, this.viewer)) this.people.set(p.id, p);
    }
  }
}
