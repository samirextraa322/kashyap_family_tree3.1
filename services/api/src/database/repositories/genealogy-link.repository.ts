import { Injectable, Logger } from '@nestjs/common';
import { DatabaseService } from '../database.service';
import { ParentType, SpouseStatus } from '@kashyap/contracts';
import { PoolClient } from 'pg';
import { familyOfPersonSql } from './families';
import { alignGenerations } from './generations';
import { disputedMarriageSql } from './marriages';

export interface ParentLinkRecord {
  id: string;
  parent_id: string;
  child_id: string;
  parent_type: ParentType;
  confidence: string;
}

export interface SiblingLinkRecord {
  id: string;
  parent_id: string;
  child_id: string;
  parent_type: ParentType;
  created_at: Date | string;
}

export interface SpouseLinkRecord {
  id: string;
  person_id: string;
  spouse_id: string;
  status: SpouseStatus;
  marriage_date_bs?: string;
  marriage_date_ad?: string;
}

@Injectable()
export class GenealogyLinkRepository {
  private readonly logger = new Logger(GenealogyLinkRepository.name);

  constructor(private readonly db: DatabaseService) {}

  private async executeQuery<T = any>(
    sql: string,
    params?: any[],
    client?: PoolClient,
  ): Promise<{ rows: T[]; rowCount?: number }> {
    if (client) {
      const res = await client.query(sql, params);
      return { rows: res.rows as T[], rowCount: res.rowCount ?? undefined };
    }
    const res = await this.db.query<T>(sql, params);
    return { rows: res.rows, rowCount: res.rowCount ?? undefined };
  }

  /**
   * Acquires transaction-scoped advisory lock for graph mutation invariants (ADR-004 concurrency protection)
   */
  async acquireGraphMutationLock(client: PoolClient): Promise<void> {
    await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
  }

  async getParentsByChildId(childId: string, client?: PoolClient): Promise<ParentLinkRecord[]> {
    const res = await this.executeQuery<ParentLinkRecord>(
      'SELECT * FROM parent_links WHERE child_id = $1 ORDER BY created_at ASC',
      [childId],
      client,
    );
    return res.rows;
  }

  /** Current verified relationships only; never infer access from a display DTO. */
  async getVerifiedImmediateFamilyIds(personId: string, client?: PoolClient): Promise<Set<string>> {
    const result = await this.executeQuery<{ id: string }>(
      `SELECT parent_id AS id FROM parent_links WHERE child_id = $1 AND confidence = 'VERIFIED'
       UNION SELECT child_id AS id FROM parent_links WHERE parent_id = $1 AND confidence = 'VERIFIED'
       UNION SELECT spouse_id AS id FROM spouse_links
         WHERE person_id = $1 AND confidence = 'VERIFIED' AND (status IS NULL OR status <> 'CANCELLED')
       UNION SELECT person_id AS id FROM spouse_links
         WHERE spouse_id = $1 AND confidence = 'VERIFIED' AND (status IS NULL OR status <> 'CANCELLED')`,
      [personId],
      client,
    );
    return new Set(result.rows.map((row) => row.id));
  }

  async getChildrenByParentId(parentId: string, client?: PoolClient): Promise<ParentLinkRecord[]> {
    const res = await this.executeQuery<ParentLinkRecord>(
      'SELECT * FROM parent_links WHERE parent_id = $1 ORDER BY created_at ASC',
      [parentId],
      client,
    );
    return res.rows;
  }

  /**
   * Verified biological/adoptive sibling links sharing an unarchived parent with `childId`.
   * Returns one row per (parent, sibling) pair so callers can filter out parents hidden from
   * the viewer before deduplicating by `child_id`. Never orders by birth date or gender.
   */
  async getSiblingLinksByChildId(childId: string, client?: PoolClient): Promise<SiblingLinkRecord[]> {
    const res = await this.executeQuery<SiblingLinkRecord>(
      `SELECT sib_p.id, sib_p.parent_id, sib_p.child_id, sib_p.parent_type, sib_p.created_at
         FROM parent_links me_p
         JOIN persons par ON par.id = me_p.parent_id AND par.is_archived = FALSE
         JOIN parent_links sib_p ON sib_p.parent_id = me_p.parent_id
         JOIN persons sib ON sib.id = sib_p.child_id AND sib.is_archived = FALSE
        WHERE me_p.child_id = $1
          AND me_p.confidence = 'VERIFIED'
          AND me_p.parent_type IN ('BIOLOGICAL', 'ADOPTIVE')
          AND sib_p.confidence = 'VERIFIED'
          AND sib_p.parent_type IN ('BIOLOGICAL', 'ADOPTIVE')
          AND sib_p.child_id <> $1
        ORDER BY sib_p.child_id ASC, sib_p.id ASC`,
      [childId],
      client,
    );
    return res.rows;
  }

  async getSpousesByPersonId(personId: string, client?: PoolClient): Promise<SpouseLinkRecord[]> {
    const res = await this.executeQuery<SpouseLinkRecord>(
      'SELECT * FROM spouse_links WHERE person_id = $1 ORDER BY created_at ASC',
      [personId],
      client,
    );
    return res.rows;
  }

  async addParentLink(
    parentId: string,
    childId: string,
    parentType: ParentType = ParentType.BIOLOGICAL,
    client?: PoolClient,
  ): Promise<void> {
    const run = async (txClient: PoolClient) => {
      // 1. Acquire transaction graph lock to prevent concurrent cycle formation
      await this.acquireGraphMutationLock(txClient);

      // 2. Validate cycle invariant
      const wouldCycle = await this.checkWouldCreateCycle(parentId, childId, txClient);
      if (wouldCycle) {
        throw new Error('CYCLE_DETECTED');
      }

      await txClient.query(
        `INSERT INTO parent_links (parent_id, child_id, parent_type, family_id)
         VALUES ($1, $2, $3, ${familyOfPersonSql('$1')})
         ON CONFLICT (parent_id, child_id) DO NOTHING`,
        [parentId, childId, parentType],
      );
      await alignGenerations(txClient, parentId, childId, 1);
    };

    if (client) {
      return run(client);
    }
    return this.db.transaction(run);
  }

  async removeParentLink(parentId: string, childId: string, client?: PoolClient): Promise<boolean> {
    const run = async (txClient: PoolClient) => {
      await this.acquireGraphMutationLock(txClient);
      const res = await txClient.query(
        'DELETE FROM parent_links WHERE parent_id = $1 AND child_id = $2 RETURNING id',
        [parentId, childId],
      );
      return res.rowCount !== null && res.rowCount > 0;
    };

    if (client) {
      return run(client);
    }
    return this.db.transaction(run);
  }

  /**
   * An admin's own action: it verifies the marriage at the same time. A marriage already on record is verified
   * too, unless somebody disputes it.
   */
  async addSpouseLink(
    personId: string,
    spouseId: string,
    status: SpouseStatus = SpouseStatus.CURRENT,
    marriageDateBs?: string,
    client?: PoolClient,
    verifiedBy?: string,
  ): Promise<void> {
    const run = async (txClient: PoolClient) => {
      await this.acquireGraphMutationLock(txClient);
      const provenance = JSON.stringify({ source: 'ADMIN', verifiedBy: verifiedBy ?? null, verifiedAt: new Date().toISOString() });
      await txClient.query(
        `INSERT INTO spouse_links AS s (person_id, spouse_id, status, marriage_date_bs, confidence, created_by, provenance, family_id)
         SELECT p, q, $3, $4, 'VERIFIED', (SELECT id FROM user_accounts WHERE id::text = $5), $6::jsonb, ${familyOfPersonSql('$1')}
           FROM (VALUES ($1::uuid, $2::uuid), ($2::uuid, $1::uuid)) pair(p, q)
         ON CONFLICT (person_id, spouse_id) DO UPDATE SET
           status = EXCLUDED.status, marriage_date_bs = COALESCE(EXCLUDED.marriage_date_bs, s.marriage_date_bs),
           (confidence, provenance) = (SELECT
             CASE WHEN ok THEN 'VERIFIED' ELSE s.confidence END,
             CASE WHEN ok THEN COALESCE(s.provenance, '{}'::jsonb) || EXCLUDED.provenance ELSE s.provenance END
             FROM (SELECT s.confidence = 'UNVERIFIED' AND NOT ${disputedMarriageSql('s.person_id', 's.spouse_id')} AS ok) allowed)`,
        [personId, spouseId, status, marriageDateBs || null, verifiedBy ?? null, provenance],
      );
      await alignGenerations(txClient, personId, spouseId, 0);
    };

    if (client) {
      return run(client);
    }
    return this.db.transaction(run);
  }

  async removeSpouseLink(personId: string, spouseId: string, client?: PoolClient): Promise<boolean> {
    const run = async (txClient: PoolClient) => {
      await this.acquireGraphMutationLock(txClient);
      const res = await txClient.query(
        'DELETE FROM spouse_links WHERE (person_id = $1 AND spouse_id = $2) OR (person_id = $2 AND spouse_id = $1)',
        [personId, spouseId],
      );
      return res.rowCount !== null && res.rowCount > 0;
    };

    if (client) {
      return run(client);
    }
    return this.db.transaction(run);
  }

  /**
   * Directed Acyclic Graph Cycle Check:
   * Checks if candidate parentId is already a descendant of childId (or vice versa)
   * Fail-closed safety: throws MAX_TREE_DEPTH_EXCEEDED when depth exceeds safety bound (100)
   * Records agreed to be the same person in joined families count as one (never as a step down).
   */
  async checkWouldCreateCycle(parentId: string, childId: string, client?: PoolClient): Promise<boolean> {
    if (parentId === childId) return true;
    return this.isBelow(childId, parentId, 0, client);
  }

  /** Whether saying these two records are one person would make somebody their own ancestor. */
  async wouldLinkCreateCycle(oneId: string, twoId: string, client?: PoolClient): Promise<boolean> {
    return (await this.isBelow(oneId, twoId, 1, client)) || (await this.isBelow(twoId, oneId, 1, client));
  }

  /** Whether the person is already their own ancestor. */
  async isOwnAncestor(personId: string, client?: PoolClient): Promise<boolean> {
    return this.isBelow(personId, personId, 1, client);
  }

  /** Is `lowerId` found at least `steps` parent-to-child steps below `upperId` (identity links cost none)? */
  private async isBelow(upperId: string, lowerId: string, steps: number, client?: PoolClient): Promise<boolean> {
    const MAX_SEARCH_DEPTH = 100;
    const sql = `
      WITH RECURSIVE walk(node, depth) AS (
        SELECT $1::uuid, 0
        UNION
        SELECT step.node, w.depth + step.down FROM walk w CROSS JOIN LATERAL (
          SELECT pl.child_id AS node, 1 AS down FROM parent_links pl WHERE pl.parent_id = w.node
          UNION ALL SELECT same.person_b_id, 0 FROM family_ancestor_links same WHERE same.person_a_id = w.node AND same.status = 'ACTIVE'
          UNION ALL SELECT same.person_a_id, 0 FROM family_ancestor_links same WHERE same.person_b_id = w.node AND same.status = 'ACTIVE'
        ) step
        WHERE w.depth <= ${MAX_SEARCH_DEPTH}
      )
      SELECT node AS current_node, depth FROM walk WHERE (node = $2::uuid AND depth >= ${steps}) OR depth > ${MAX_SEARCH_DEPTH};
    `;

    try {
      const res = await this.executeQuery<{ current_node: string; depth: number }>(sql, [upperId, lowerId], client);
      const rows = res.rows;
      // A circle that is already there runs the walk to its end: finding it is the answer.
      if (steps > 0 && rows.some((r) => r.current_node === lowerId && Number(r.depth) >= steps)) return true;
      const exceededRow = rows.find((r) => Number(r.depth) > MAX_SEARCH_DEPTH);
      if (exceededRow) {
        throw new Error('MAX_TREE_DEPTH_EXCEEDED');
      }
      const cycleMatch = rows.find((r) => r.current_node === lowerId);
      return Boolean(cycleMatch);
    } catch (err) {
      if (err.message === 'MAX_TREE_DEPTH_EXCEEDED') {
        throw err;
      }
      this.logger.error('GENEALOGY_CYCLE_CHECK_FAILED');
      throw err; // Fail-closed on cycle detection error
    }
  }

  /**
   * Re-parents parent, child, and spouse links during governed duplicate merge
   */
  async migrateLinksForMerge(
    mergedPersonId: string,
    survivingPersonId: string,
    client: PoolClient,
  ): Promise<{ parentsMigrated: number; childrenMigrated: number; spousesMigrated: number }> {
    let parentsMigrated = 0;
    let childrenMigrated = 0;
    let spousesMigrated = 0;
    const survivor = (id: string) => (id === mergedPersonId ? survivingPersonId : id);

    // Who is the same person in another family, and joins naming this record, follow the record that stays.
    // First, so that the cycle check after a merge already sees them on the survivor.
    await client.query(
      `WITH a AS (UPDATE family_ancestor_links SET person_a_id = $2 WHERE person_a_id = $1),
            b AS (UPDATE family_ancestor_links SET person_b_id = $2 WHERE person_b_id = $1),
            c AS (UPDATE family_joins SET a_ancestor_person_id = $2 WHERE a_ancestor_person_id = $1)
       UPDATE family_joins SET b_ancestor_person_id = $2 WHERE b_ancestor_person_id = $1`,
      [mergedPersonId, survivingPersonId]);

    // 1 and 2. Parent links, whichever end the merged person is on.
    const parents = await client.query<ParentLinkRecord>(
      'SELECT * FROM parent_links WHERE child_id = $1 OR parent_id = $1 ORDER BY id', [mergedPersonId]);
    for (const link of parents.rows) {
      const [parent, child] = [survivor(link.parent_id), survivor(link.child_id)];
      const kept = parent === child ? undefined : (await client.query<{ id: string }>(
        'SELECT id FROM parent_links WHERE parent_id = $1 AND child_id = $2', [parent, child])).rows[0];
      if (parent === child || kept) {
        if (kept) {
          // The survivor's link stays, with what only the other one knew.
          await client.query(
            `UPDATE parent_links k SET notes = COALESCE(k.notes, d.notes),
                    confidence = CASE WHEN k.confidence = 'UNVERIFIED' AND d.confidence = 'VERIFIED' THEN d.confidence ELSE k.confidence END
               FROM parent_links d WHERE k.id = $1 AND d.id = $2`, [kept.id, link.id]);
          await client.query('UPDATE person_guardians SET basis_parent_link_id = $1 WHERE basis_parent_link_id = $2', [kept.id, link.id]);
          await client.query('UPDATE link_requests SET committed_edge_id = $1 WHERE committed_edge_id = $2', [kept.id, link.id]);
        }
        await client.query('DELETE FROM parent_links WHERE id = $1', [link.id]);
        continue;
      }
      await client.query('UPDATE parent_links SET parent_id = $1, child_id = $2 WHERE id = $3', [parent, child, link.id]);
      if (link.child_id === mergedPersonId) parentsMigrated++;
      else childrenMigrated++;
    }

    // 3. Marriages. A row may be written in one direction or in both, so each row is carried over on its own.
    const marriages = await client.query<SpouseLinkRecord>(
      'SELECT * FROM spouse_links WHERE person_id = $1 OR spouse_id = $1 ORDER BY id', [mergedPersonId]);
    const spouses = new Set<string>();
    for (const link of marriages.rows) {
      const [person, spouse] = [survivor(link.person_id), survivor(link.spouse_id)];
      const kept = person === spouse ? undefined : (await client.query<{ id: string }>(
        'SELECT id FROM spouse_links WHERE person_id = $1 AND spouse_id = $2', [person, spouse])).rows[0];
      if (person === spouse || kept) {
        if (kept) {
          await client.query(
            `UPDATE spouse_links k SET notes = COALESCE(k.notes, d.notes),
                    marriage_date_bs = CASE WHEN k.marriage_date_bs IS NULL AND k.marriage_date_ad IS NULL THEN d.marriage_date_bs ELSE k.marriage_date_bs END,
                    marriage_date_ad = CASE WHEN k.marriage_date_bs IS NULL AND k.marriage_date_ad IS NULL THEN d.marriage_date_ad ELSE k.marriage_date_ad END,
                    confidence = CASE WHEN k.confidence = 'UNVERIFIED' AND d.confidence = 'VERIFIED' AND k.status IS NOT DISTINCT FROM d.status
                                       AND NOT ${disputedMarriageSql('k.person_id', 'k.spouse_id')} THEN d.confidence ELSE k.confidence END
               FROM spouse_links d WHERE k.id = $1 AND d.id = $2`, [kept.id, link.id]);
        }
        await client.query('DELETE FROM spouse_links WHERE id = $1', [link.id]);
        continue;
      }
      await client.query('UPDATE spouse_links SET person_id = $1, spouse_id = $2 WHERE id = $3', [person, spouse, link.id]);
      spouses.add(person === survivingPersonId ? spouse : person);
    }
    spousesMigrated = spouses.size;

    return { parentsMigrated, childrenMigrated, spousesMigrated };
  }
}
