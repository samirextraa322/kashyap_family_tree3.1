import type { PoolClient } from 'pg';
import { branchesOfAccount, hideable } from '../../database/repositories/branch-wall';
import type { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { moveBranchRoot } from '../../database/repositories/person-merge';

/** What two records being one person means for the family branches. Who is in one is branch-wall.ts's to say. */
export interface MergeBranches {
  refusal?: { errorCode: string; message: string; messageNepali: string };
  /** Both records start an open branch: the merged record's is joined into the survivor's. */
  join?: { familyId: string; branchId: string; intoBranchId: string };
}

const BOTH = {
  errorCode: 'MERGE_BOTH_START_BRANCH',
  message: 'Both start a family branch. Join the two branches first.',
  messageNepali: 'दुवैबाट पारिवारिक शाखा सुरु हुन्छ। पहिले दुई शाखा जोड्नुहोस्।',
};
const HELP = {
  errorCode: 'MERGE_NEEDS_BRANCH_ADMIN',
  message: 'This merge needs the help of a branch admin.',
  messageNepali: 'यो जोड्न शाखाका व्यवस्थापकको सहयोग चाहिन्छ।',
};

/** Changes nothing. The caller is in a transaction and holds the graph lock and the family's row. */
export async function mergeBranches(
  client: PoolClient, links: GenealogyLinkRepository, m: { from: string; to: string; familyId: string; actorId?: string },
): Promise<MergeBranches> {
  const roots = (await client.query<{ person_id: string; branch_id: string; is_first: boolean; is_private: boolean }>(
    `SELECT r.person_id, r.branch_id, r.is_first, b.is_private FROM family_branch_roots r
       JOIN family_branches b ON b.id = r.branch_id AND b.status = 'ACTIVE' WHERE r.person_id IN ($1, $2)`, [m.from, m.to]))?.rows ?? [];
  const goes = roots.find((r) => r.person_id === m.from);
  const stays = roots.find((r) => r.person_id === m.to);
  const two = !!goes && !!stays && goes.branch_id !== stays.branch_id;
  if (two && (goes.is_private || stays.is_private)) {
    // Which branches these are is said only to somebody inside every private one of them.
    const mine = m.actorId ? await branchesOfAccount(client, m.familyId, m.actorId) : new Set<string>();
    return { refusal: [goes, stays].every((r) => !r.is_private || mine.has(r.branch_id)) ? BOTH : HELP };
  }
  // Whatever else the merge does to the tree, nobody a private branch hides may step out of it. It is tried and
  // taken back.
  const before = await hideable(client, m.familyId) ?? [];
  if (before.length) {
    await client.query('SAVEPOINT merge_branches');
    await moveBranchRoot(client, m.from, m.to);
    await links.migrateLinksForMerge(m.from, m.to, client);
    const after = new Set((await hideable(client, m.familyId)).map((r) => `${r.branchId} ${r.personId}`));
    await client.query('ROLLBACK TO SAVEPOINT merge_branches');
    if (before.some((r) => !after.has(`${r.branchId} ${r.personId === m.from ? m.to : r.personId}`))) return { refusal: HELP };
  }
  return two && (goes.is_first || stays.is_first)
    ? { join: { familyId: m.familyId, branchId: goes.branch_id, intoBranchId: stays.branch_id } } : {};
}
