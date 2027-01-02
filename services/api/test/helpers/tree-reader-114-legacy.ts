// Frozen pre-J6 reader: parity oracle, fictional fixtures only.
import type { Gender, LivingStatus, PrivacyVisibility, TreeNodeDto } from '@kashyap/contracts';
import { Gender as G, LivingStatus as L } from '@kashyap/contracts';
import type { DatabaseService } from '../../src/database/database.service';
import type { PrivacyEngineService, ViewerContext } from '../../src/modules/genealogy/privacy/privacy-engine.service';

/** People one answer may hold before whole groups of brothers and sisters are folded behind a count. */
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
 * The links around $1, with the records of the people in them who are not yet read ($2), and, for the last
 * reading, the names of the people who are drawn ($3). One statement, so one trip to the database.
 */
const AROUND_SQL = `WITH l AS MATERIALIZED (
    SELECT 'P' AS kind, parent_id AS a, child_id AS b, created_at FROM parent_links WHERE parent_id = ANY($1::uuid[]) OR child_id = ANY($1::uuid[])
    UNION ALL SELECT 'S', person_id, spouse_id, created_at FROM spouse_links
     WHERE (person_id = ANY($1::uuid[]) OR spouse_id = ANY($1::uuid[])) AND (status IS NULL OR status <> 'CANCELLED'))
  SELECT 'persons' AS part, NULL::text AS kind, NULL::uuid AS a, NULL::uuid AS b, NULL::timestamptz AS created_at,
    id, gender, generation, living_status, is_claimed, is_archived, is_minor_protected, branch_id,
    profile_visibility, claimed_user_id, birth_year_bs, birth_date_bs, birth_date_ad,
    NULL::uuid AS person_id, NULL::text AS language, NULL::text AS full_name, NULL::bigint AS place
    FROM persons WHERE id IN (SELECT a FROM l UNION SELECT b FROM l) AND id <> ALL($2::uuid[]) AND is_archived = FALSE
  UNION ALL SELECT 'links', kind, a, b, created_at, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
    NULL, NULL, NULL, row_number() OVER (ORDER BY created_at, a, b) FROM l
  UNION ALL SELECT 'names', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
    person_id, language::text, full_name::text, row_number() OVER (ORDER BY is_primary DESC, created_at ASC)
    FROM person_names WHERE person_id = ANY($3::uuid[])
  ORDER BY part, place`;

type NameRow = { person_id: string; language: string; full_name: string };
type AroundRow = TreePerson & NameRow & { part: 'links' | 'names' | 'persons'; kind: 'P' | 'S'; a: string; b: string };

/** A person with a name in one language only is shown by that name, never as unknown. */
function treeNames(names: ReadonlyArray<{ language: string; full_name: string }>): { nameNepali: string; nameEnglish: string } {
  const pick = (language: string) => names.find((n) => n.language === language)?.full_name || names[0]?.full_name;
  return { nameNepali: pick('ne') || 'अज्ञात', nameEnglish: pick('en') || 'Unknown' };
}

/**
 * Reads one part of the tree, a generation at a time: one query per generation however many people are in it.
 * `viewer` already carries their circles. Only people the viewer may see are drawn or counted.
 */
export class LegacyTreeReader {
  private readonly parents = new Map<string, string[]>();
  private readonly children = new Map<string, string[]>();
  private readonly spouses = new Map<string, string[]>();
  private readonly linked = new Set<string>();
  /** Looked up already; null when the viewer may not see them. */
  private readonly people = new Map<string, TreePerson | null>();
  private readonly shown = new Set<string>();

  constructor(
    private readonly db: DatabaseService, private readonly privacy: PrivacyEngineService,
    private readonly viewer: ViewerContext | undefined, private readonly budget = TREE_PEOPLE_BUDGET,
  ) {}

  /** Null when the viewer may not see the person in the middle. */
  async read(rootId: string, up: number, down: number): Promise<TreeNodeDto | null> {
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
    const mates = (ids: string[]) => {
      for (const id of ids) {
        for (const mate of this.visible(this.spouses, id)) {
          if (this.shown.has(mate) || coParents.has(mate)) continue;
          this.shown.add(mate);
          node(id).spouses.push(mate);
        }
      }
    };

    let level = [rootId];
    for (let step = 0; step < up && level.length; step++) {
      const next: string[] = [];
      for (const id of level) {
        const group = this.visible(this.parents, id).filter((p) => !this.shown.has(p));
        if (step > 0 && this.shown.size + group.length > this.budget) continue;
        for (const parent of group) {
          this.shown.add(parent);
          coParents.add(parent);
          node(id).ancestors.push(parent);
          next.push(parent);
        }
      }
      await this.loadAround(next);
      if (step + 1 < up) mates(next);
      level = next;
    }

    level = [rootId];
    if (up > 0 || down > 0) mates(level);
    for (let step = 0; step < down && level.length; step++) {
      const next: string[] = [];
      for (const id of level) {
        const group = this.visible(this.children, id).filter((c) => !this.shown.has(c));
        if (step > 0 && this.shown.size + group.length > this.budget) continue;
        for (const child of group) {
          this.shown.add(child);
          node(id).children.push(child);
          next.push(child);
        }
      }
      await this.loadAround(next);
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
      const hiddenChildren = this.folded(this.children, id);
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

  /** People this viewer may see, next to `id`, who are not in this answer. */
  private folded(links: Map<string, string[]>, id: string): number {
    return this.visible(links, id).filter((other) => !this.shown.has(other)).length;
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
    const rows = (await this.db.query<AroundRow>(AROUND_SQL, [missing, [...this.people.keys()], named])).rows;
    const links = rows.filter((r) => r.part === 'links');
    for (const { kind, a, b } of links) {
      add(kind === 'P' ? this.children : this.spouses, a, b);
      add(kind === 'P' ? this.parents : this.spouses, b, a);
    }
    // Somebody linked who has no record here (archived) counts as looked up and not there.
    for (const id of links.flatMap((r) => [r.a, r.b])) if (!this.people.has(id)) this.people.set(id, null);
    for (const p of rows) {
      if (p.part === 'persons' && this.privacy.isRecordVisible(p, this.viewer)) this.people.set(p.id, p);
    }
    return rows.filter((r) => r.part === 'names');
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
