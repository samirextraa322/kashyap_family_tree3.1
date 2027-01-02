import { ConflictException } from '@nestjs/common';

/**
 * Families joined under a shared ancestor (docs/22): who is inside which big family. This file is the only place
 * that reads or writes family_group_nodes. Whoever writes holds the lock of the family graph.
 *
 * A family, or a big family, is inside at most one other: its "root" is the outermost one it is in, written
 * 'G:<group>' for a big family and 'F:<family>' for a family that is in none. Every function asks the database a
 * fixed number of questions, however many families there are.
 */
type Queryable = { query(sql: string, params?: unknown[]): Promise<unknown> };
const rows = async <T>(db: Queryable, sql: string, params: unknown[]): Promise<T[]> => ((await db.query(sql, params)) as { rows: T[] }).rows;

export const familyKey = (familyId: string): string => `F:${familyId}`;
export const groupKey = (groupId: string): string => `G:${groupId}`;
export const groupOfKey = (key: string): string | null => (key.startsWith('G:') ? key.slice(2) : null);

/** The root of each family, read now. */
export async function familyRoots(db: Queryable, familyIds: readonly string[]): Promise<Map<string, string>> {
  const found = await rows<{ family_id: string; group_id: string }>(db,
    `WITH RECURSIVE up(family_id, group_id, depth) AS (
       SELECT n.family_id, n.group_id, 1 FROM family_group_nodes n WHERE n.family_id = ANY($1::uuid[]) AND n.status <> 'SEPARATED'
       UNION SELECT u.family_id, n.group_id, u.depth + 1 FROM up u
         JOIN family_group_nodes n ON n.child_group_id = u.group_id AND n.status <> 'SEPARATED')
     SELECT DISTINCT ON (family_id) family_id, group_id FROM up ORDER BY family_id, depth DESC`, [familyIds]);
  const out = new Map(familyIds.map((id) => [id, familyKey(id)]));
  for (const row of found) out.set(row.family_id, groupKey(row.group_id));
  return out;
}

/** Every family inside each of these big families, however deep. */
export async function familiesInGroups(db: Queryable, groupIds: readonly string[]): Promise<Map<string, string[]>> {
  const out = new Map<string, string[]>(groupIds.map((id) => [id, []]));
  if (!groupIds.length) return out;
  const found = await rows<{ top: string; family_id: string }>(db,
    `WITH RECURSIVE down(top, group_id) AS (
       SELECT g, g FROM unnest($1::uuid[]) AS g
       UNION SELECT d.top, n.child_group_id FROM down d
         JOIN family_group_nodes n ON n.group_id = d.group_id AND n.child_group_id IS NOT NULL AND n.status <> 'SEPARATED')
     SELECT d.top, n.family_id FROM down d JOIN family_group_nodes n ON n.group_id = d.group_id AND n.family_id IS NOT NULL
      AND n.status <> 'SEPARATED' ORDER BY d.top, n.family_id`, [groupIds]);
  for (const row of found) out.get(row.top)!.push(row.family_id);
  return out;
}

export interface GroupChild { familyId?: string; groupId?: string }

/** Refuses to put a big family inside itself or inside something it already contains. */
export async function assertNoGroupCycle(db: Queryable, groupId: string, childGroupIds: readonly string[]): Promise<void> {
  if (!childGroupIds.length) return;
  const cycle = childGroupIds.includes(groupId) || (await rows(db,
    `WITH RECURSIVE down(group_id) AS (
       SELECT unnest($1::uuid[])
       UNION SELECT n.child_group_id FROM down d
         JOIN family_group_nodes n ON n.group_id = d.group_id AND n.child_group_id IS NOT NULL AND n.status <> 'SEPARATED')
     SELECT 1 FROM down WHERE group_id = $2::uuid LIMIT 1`, [childGroupIds, groupId])).length > 0;
  if (cycle) {
    throw new ConflictException({ errorCode: 'GROUP_CYCLE_DETECTED', message: 'A big family cannot be inside itself.' });
  }
}

export async function addGroupChildren(db: Queryable, groupId: string, children: readonly GroupChild[], joinId: string): Promise<void> {
  await assertNoGroupCycle(db, groupId, children.flatMap((c) => (c.groupId ? [c.groupId] : [])));
  await db.query(
    `INSERT INTO family_group_nodes (group_id, family_id, child_group_id, joined_by_join_id)
     SELECT $1, c."familyId", c."groupId", $2 FROM jsonb_to_recordset($3::jsonb) AS c("familyId" uuid, "groupId" uuid)`,
    [groupId, joinId, JSON.stringify(children)]);
}

export const childOfKey = (key: string): GroupChild =>
  (key.startsWith('G:') ? { groupId: key.slice(2) } : { familyId: key.slice(2) });

/** A join that still holds two sides together. */
export interface StandingJoin { id: string; target_group_id: string; side_a_family_id: string; side_b_family_id: string }

/**
 * The big families these joins make, replayed in the order they were made: each join holds together whatever its
 * two families are in at that point. So taking one join out leaves no big family with only one branch.
 */
export function replayJoins(joins: readonly StandingJoin[]): { groups: Map<string, { joinId: string; children: string[] }>; roots: Map<string, string> } {
  const parent = new Map<string, string>();
  const rootOf = (familyId: string): string => {
    let key = familyKey(familyId);
    while (parent.has(key)) key = parent.get(key)!;
    return key;
  };
  const groups = new Map<string, { joinId: string; children: string[] }>();
  for (const join of joins) {
    const children = [rootOf(join.side_a_family_id), rootOf(join.side_b_family_id)];
    if (children[0] === children[1]) continue;
    const key = groupKey(join.target_group_id);
    groups.set(join.target_group_id, { joinId: join.id, children });
    for (const child of children) parent.set(child, key);
  }
  const roots = new Map<string, string>();
  for (const join of joins) for (const family of [join.side_a_family_id, join.side_b_family_id]) roots.set(family, rootOf(family));
  return { groups, roots };
}

/**
 * Makes the nodes of the big families in `groupIds` what `joins` (all that are left among their families) make:
 * changed places are kept as SEPARATED, an emptied big family is DISSOLVED. Three or four statements.
 */
export async function rebuildGroups(db: Queryable, groupIds: readonly string[], joins: readonly StandingJoin[], now: Date): Promise<void> {
  const wanted = replayJoins(joins).groups;
  const current = await rows<{ id: string; group_id: string; family_id: string | null; child_group_id: string | null }>(db,
    `SELECT id, group_id, family_id, child_group_id FROM family_group_nodes WHERE group_id = ANY($1::uuid[]) AND status <> 'SEPARATED' FOR UPDATE`, [groupIds]);
  const keyOfNode = (n: { family_id: string | null; child_group_id: string | null }) =>
    (n.family_id ? familyKey(n.family_id) : groupKey(n.child_group_id!));
  const kept = new Set<string>();
  const gone: string[] = [];
  const changed = new Set<string>();
  for (const node of current) {
    const key = keyOfNode(node);
    if (wanted.get(node.group_id)?.children.includes(key)) kept.add(`${node.group_id}|${key}`);
    else { gone.push(node.id); changed.add(node.group_id); }
  }
  const added: Array<GroupChild & { group: string; join: string }> = [];
  for (const [group, { joinId, children }] of wanted) {
    for (const key of children) {
      if (!kept.has(`${group}|${key}`)) { added.push({ group, join: joinId, ...childOfKey(key) }); changed.add(group); }
    }
  }
  // A big family that lost somebody further down has changed too.
  for (let grew = true; grew;) {
    grew = false;
    for (const [group, { children }] of wanted) {
      if (!changed.has(group) && children.some((c) => changed.has(groupOfKey(c) ?? ''))) { changed.add(group); grew = true; }
    }
  }
  if (gone.length) {
    await db.query("UPDATE family_group_nodes SET status = 'SEPARATED', separated_at = $2 WHERE id = ANY($1::uuid[])", [gone, now]);
  }
  if (added.length) {
    await db.query(
      `INSERT INTO family_group_nodes (group_id, family_id, child_group_id, joined_by_join_id)
       SELECT c."group", c."familyId", c."groupId", c."join" FROM jsonb_to_recordset($1::jsonb) AS c("group" uuid, "familyId" uuid, "groupId" uuid, "join" uuid)`,
      [JSON.stringify(added)]);
  }
  await db.query(
    `UPDATE family_groups SET status = CASE WHEN id = ANY($2::uuid[]) THEN 'ACTIVE' ELSE 'DISSOLVED' END, version = version + 1, updated_at = $3
      WHERE id = ANY($1::uuid[])`, [[...changed], [...wanted.keys()], now]);
}

/**
 * The families that are close to `familyId`: they hold a record of the very same ancestor, linked through agreed
 * joins, in whatever order those were made. Everybody else in the big family is far.
 */
export async function closeFamilies(db: Queryable, familyId: string, familyIds: readonly string[]): Promise<Set<string>> {
  const links = await rows<{ family_a: string; person_a_id: string; family_b: string; person_b_id: string }>(db,
    `SELECT family_a, person_a_id, family_b, person_b_id FROM family_ancestor_links
      WHERE status = 'ACTIVE' AND link_kind = 'COMMON_ANCESTOR' AND family_a = ANY($1::uuid[]) AND family_b = ANY($1::uuid[])`, [familyIds]);
  const parent = new Map<string, string>();
  const find = (id: string): string => {
    while (parent.has(id)) id = parent.get(id)!;
    return id;
  };
  for (const link of links) {
    const [one, two] = [find(link.person_a_id), find(link.person_b_id)];
    if (one !== two) parent.set(one, two);
  }
  const ends = links.flatMap((l) => [{ family: l.family_a, person: l.person_a_id }, { family: l.family_b, person: l.person_b_id }]);
  const mine = new Set(ends.filter((e) => e.family === familyId).map((e) => find(e.person)));
  return new Set(ends.filter((e) => e.family !== familyId && mine.has(find(e.person))).map((e) => e.family));
}
