import { BadRequestException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';

/** One answer for a removed link and for a closed, joined or hidden record, in words an admin can act on. */
export const secondParentUnavailable = () => new BadRequestException({
  errorCode: 'SECOND_PARENT_UNAVAILABLE',
  message: 'The child cannot be added under both parents now: the link between the two parents, or one of the records, has changed. Decline this request; the child can then be added again.',
  messageNepali: 'अहिले सन्तानलाई दुवै अभिभावकमा जोड्न मिलेन: दुई अभिभावकको नाता वा विवरण बदलिएको छ। यो अनुरोध अस्वीकार गर्नुहोस्; सन्तान फेरि थप्न सकिन्छ।',
});

/** Caller owns the transaction. Graph writers hold the same lock through application. */
export async function assertSecondParent(
  client: PoolClient, links: GenealogyLinkRepository, firstId: string,
  changes: { secondParentPersonId?: unknown; childPersonId?: string },
): Promise<void> {
  const second = changes.secondParentPersonId;
  if (second === undefined || second === null) return;
  const refuse = secondParentUnavailable;
  if (typeof second !== 'string' || second === firstId) throw refuse();
  await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
  // Lock the people as well as the spouse edge: archive/merge and unlink cannot race this check.
  const people = (await client.query<{ id: string; family_id: string }>(
    `SELECT id, family_id FROM persons p WHERE id = ANY($1::uuid[]) AND NOT is_archived
       AND NOT EXISTS (SELECT 1 FROM duplicate_merges m WHERE m.merged_person_id = p.id)
       ORDER BY id FOR UPDATE`, [[firstId, second]],
  )).rows;
  if (people.length !== 2 || !people[0].family_id || people[0].family_id !== people[1].family_id) throw refuse();
  const spouse = await client.query(
    `SELECT id FROM spouse_links WHERE (person_id = $1 AND spouse_id = $2)
       OR (person_id = $2 AND spouse_id = $1) FOR UPDATE`, [firstId, second],
  );
  if (!spouse.rows.length) throw refuse();
  if (changes.childPersonId) {
    const childId = changes.childPersonId;
    const child = (await client.query<{ family_id: string }>(
      'SELECT family_id FROM persons WHERE id = $1 AND NOT is_archived FOR UPDATE', [childId],
    )).rows[0];
    if (!child || child.family_id !== people[0].family_id || childId === second || childId === firstId) throw refuse();
    const parents = (await client.query<{ parent_id: string }>(
      "SELECT parent_id FROM parent_links WHERE child_id = $1 AND parent_type = 'BIOLOGICAL' FOR UPDATE", [childId],
    )).rows;
    if (new Set([...parents.map((p) => p.parent_id), firstId, second]).size > 2) {
      throw new BadRequestException({
        errorCode: 'CHILD_HAS_TWO_PARENTS',
        message: 'This child already has a parent recorded who is not one of these two. Decline this request.',
        messageNepali: 'यो सन्तानको अर्कै अभिभावक लेखिएको छ। यो अनुरोध अस्वीकार गर्नुहोस्।',
      });
    }
    if (await links.checkWouldCreateCycle(firstId, childId, client) ||
        await links.checkWouldCreateCycle(second, childId, client)) throw refuse();
  }
}
