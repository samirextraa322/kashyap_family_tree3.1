import { PoolClient } from 'pg';
import { FIRST_FAMILY_ID } from './families';

/**
 * Generation numbers belong to a connected tree of one family: a parent is one less than the child, spouses are
 * equal. Call this inside the transaction that has just linked two people; `step` is 1 for parent and child and 0
 * for spouses. The side that would have to be higher up moves down as a whole, so no number ever goes below 1.
 * Where one person would need two numbers, everything stays as it is and that is recorded.
 */
export async function alignGenerations(client: PoolClient, upperId: string, lowerId: string, step: 0 | 1): Promise<void> {
  await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
  const rows = (await client.query<{ id: string; family_id: string; generation: number | null }>(
    'SELECT id, family_id, generation FROM persons WHERE id = ANY($1::uuid[])', [[upperId, lowerId]])).rows;
  const upper = rows.find((p) => p.id === upperId);
  const lower = rows.find((p) => p.id === lowerId);
  if (!upper || !lower || upper.family_id !== lower.family_id || upper.generation === null || lower.generation === null) return;
  const delta = upper.generation + step - lower.generation;
  if (delta === 0) return;

  const record = (action: string, moved?: number) => client.query(
    `INSERT INTO audit_outbox (action, entity_type, entity_id, new_value) VALUES ($1, 'PERSON', $2, $3)`,
    [action, lowerId, JSON.stringify({ upperPersonId: upperId, step, upper: upper.generation, lower: lower.generation, moved })]);

  // The first family's numbers were entered by people. There, only a parent with no number left above the child
  // (child and parent both 1) moves a tree; every other disagreement is for a person to decide.
  if (upper.family_id === FIRST_FAMILY_ID && !(step === 1 && upper.generation === 1 && lower.generation === 1)) {
    await record('GENERATION_CONTRADICTION');
    return;
  }

  // Everybody joined to the side that moves, other than through the link between these two.
  const [from, other] = delta > 0 ? [lowerId, upperId] : [upperId, lowerId];
  const side = (await client.query<{ id: string }>(
    `WITH RECURSIVE side(id) AS (
       SELECT $1::uuid
       UNION
       SELECT p.id FROM side s
        CROSS JOIN LATERAL (
          SELECT child_id AS id FROM parent_links WHERE parent_id = s.id
          UNION ALL SELECT parent_id FROM parent_links WHERE child_id = s.id
          UNION ALL SELECT spouse_id FROM spouse_links WHERE person_id = s.id AND status <> 'CANCELLED'
          UNION ALL SELECT person_id FROM spouse_links WHERE spouse_id = s.id AND status <> 'CANCELLED') next
        JOIN persons p ON p.id = next.id AND p.family_id = $2
        WHERE NOT (s.id = ANY($3::uuid[]) AND p.id = ANY($3::uuid[]))
     ) SELECT id FROM side`, [from, upper.family_id, [upperId, lowerId]])).rows.map((r) => r.id);
  const highest = (await client.query<{ n: number }>(
    'SELECT max(generation) AS n FROM persons WHERE id = ANY($1::uuid[])', [side])).rows[0].n;
  if (side.includes(other) || highest + Math.abs(delta) > 100) {
    await record('GENERATION_CONTRADICTION');
    return;
  }
  const moved = (await client.query<{ n: number }>(
    `SELECT kft_move_generation_numbers($1, jsonb_agg(jsonb_build_object('id', id, 'to', generation + $3::int))) AS n
       FROM persons WHERE id = ANY($2::uuid[]) AND generation IS NOT NULL`,
    [upper.family_id, side, Math.abs(delta)])).rows[0].n;
  await record('GENERATION_NUMBERS_MOVED', moved);
}

/** After links were moved onto a record or added in bulk: each of them, in turn. */
export async function alignLinks(client: PoolClient, where: { personId: string } | { parentLinkIds: string[]; spouseLinkIds: string[] }): Promise<void> {
  const one = 'personId' in where;
  const links = (await client.query<{ upper: string; lower: string; step: 0 | 1 }>(
    `SELECT parent_id AS upper, child_id AS lower, 1 AS step FROM parent_links
      WHERE ${one ? 'parent_id = $1 OR child_id = $1' : 'id = ANY($1::uuid[])'}
     UNION ALL
     SELECT person_id, spouse_id, 0 FROM spouse_links
      WHERE status <> 'CANCELLED' AND (${one ? 'person_id = $1 OR spouse_id = $1' : 'id = ANY($2::uuid[])'})`,
    one ? [where.personId] : [where.parentLinkIds, where.spouseLinkIds])).rows;
  for (const link of links) await alignGenerations(client, link.upper, link.lower, link.step);
}
