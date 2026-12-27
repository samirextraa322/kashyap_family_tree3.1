import type { PoolClient } from 'pg';
import type {
  FamilyCodeJoinRelation,
  FamilyCodeNamesTreeDto,
  FamilyCodeTreeNodeDto,
} from '@kashyap/contracts';
import { branchHidden, branchMembershipCtes } from '../../database/repositories/branch-wall';
import { familyCodeTreeHideMinors } from '../../platform/config/family-code-join';
import { minorFromBirthFacts } from '../genealogy';

interface PersonRow {
  id: string;
  generation: number | null;
  is_claimed: boolean;
  claimed_user_id: string | null;
  is_minor_protected: boolean;
  living_status: string;
  birth_date_ad: string | null;
  birth_date_bs: string | null;
  birth_year_bs: number | null;
  full_name: string | null;
}

interface ParentLinkRow {
  parent_id: string;
  child_id: string;
}

interface SpouseLinkRow {
  person_id: string;
  spouse_id: string;
}

interface WaitingRow {
  id: string;
  kind: 'CLAIM_EXISTING' | 'ADD_SELF';
  target_person_id: string | null;
  relative_person_id: string | null;
  relation_to_relative: FamilyCodeJoinRelation | null;
  proposed_name: string | null;
}

interface ClosedBranchRow {
  id: string;
  name_nepali: string | null;
  name_english: string | null;
  first_ancestor_id: string | null;
}

/**
 * Builds the names-only family tree for Stage 0, Stage 1, and waiting dotted nodes.
 *
 * STRICT PRIVACY:
 * - Emits ONLY: id, name, state (JOINED | FREE | WAITING | CLOSED_BRANCH), generation, parentIds, spouseIds.
 * - NEVER emits: photos, dates, gender, places, contacts, notes, or posts.
 * - Private branches stay strictly closed: people inside are NEVER included by name or count.
 * - ONE single place reads familyCodeTreeHideMinors() (owner's decision 23: default false = minors shown).
 */
export async function buildNamesOnlyFamilyTree(
  tx: PoolClient,
  familyId: string,
  viewerAccountId: string | null,
): Promise<FamilyCodeNamesTreeDto> {
  const familyRow = (await tx.query<{
    id: string;
    name_nepali: string | null;
    name_english: string | null;
  }>(
    'SELECT id, name_nepali, name_english FROM families WHERE id = $1 AND status = $2',
    [familyId, 'ACTIVE'],
  )).rows[0];
  if (!familyRow) {
    return {
      familyId,
      familyNameNepali: null,
      familyNameEnglish: null,
      peopleCount: 0,
      nodes: [],
    };
  }

  // Private branch wall: for Stage 0/1 viewers (or members outside a private branch),
  // every person inside a private branch (except its first ancestor) is hidden.
  const behind = await branchHidden(tx, viewerAccountId);
  const hiddenSet = new Set(behind.persons.map((id) => id.toLowerCase()));

  // The ONE place that checks whether under-18s are hidden from the names-only tree.
  const hideMinors = familyCodeTreeHideMinors();

  const persons = (await tx.query<PersonRow>(
    `SELECT p.id, p.generation, p.is_claimed, p.claimed_user_id,
            p.is_minor_protected, p.living_status,
            p.birth_date_ad::text AS birth_date_ad,
            p.birth_date_bs, p.birth_year_bs,
            (SELECT NULLIF(BTRIM(n.full_name), '')
               FROM person_names n
              WHERE n.person_id = p.id
              ORDER BY n.is_primary DESC, CASE WHEN n.language = 'en' THEN 0 ELSE 1 END, n.id
              LIMIT 1) AS full_name
       FROM persons p
      WHERE p.family_id = $1 AND p.is_archived = FALSE
      ORDER BY p.generation ASC NULLS LAST, p.created_at ASC, p.id ASC`,
    [familyId],
  )).rows;

  const visiblePersons: PersonRow[] = [];
  const visibleIds = new Set<string>();
  for (const person of persons) {
    if (hiddenSet.has(person.id.toLowerCase())) continue;
    if (hideMinors && person.living_status === 'LIVING') {
      const isMinor = person.is_minor_protected || minorFromBirthFacts(
        null,
        person.birth_date_ad,
        person.birth_year_bs,
        person.birth_date_bs,
      ) === true;
      if (isMinor) continue;
    }
    visiblePersons.push(person);
    visibleIds.add(person.id);
  }

  const parentLinks = visibleIds.size
    ? (await tx.query<ParentLinkRow>(
        `SELECT parent_id, child_id
           FROM parent_links
          WHERE family_id = $1 AND confidence = 'VERIFIED'
            AND parent_id = ANY($2::uuid[]) AND child_id = ANY($2::uuid[])`,
        [familyId, [...visibleIds]],
      )).rows
    : [];

  const spouseLinks = visibleIds.size
    ? (await tx.query<SpouseLinkRow>(
        `SELECT person_id, spouse_id
           FROM spouse_links
          WHERE family_id = $1 AND confidence = 'VERIFIED'
            AND (status IS NULL OR status IN ('CURRENT', 'WIDOWED'))
            AND person_id = ANY($2::uuid[]) AND spouse_id = ANY($2::uuid[])`,
        [familyId, [...visibleIds]],
      )).rows
    : [];

  const parentsByChild = new Map<string, string[]>();
  for (const link of parentLinks) {
    const list = parentsByChild.get(link.child_id) ?? [];
    if (!list.includes(link.parent_id)) list.push(link.parent_id);
    parentsByChild.set(link.child_id, list);
  }

  const spousesByPerson = new Map<string, string[]>();
  for (const link of spouseLinks) {
    const a = spousesByPerson.get(link.person_id) ?? [];
    if (!a.includes(link.spouse_id)) a.push(link.spouse_id);
    spousesByPerson.set(link.person_id, a);
    const b = spousesByPerson.get(link.spouse_id) ?? [];
    if (!b.includes(link.person_id)) b.push(link.person_id);
    spousesByPerson.set(link.spouse_id, b);
  }

  // Closed private branches the viewer is NOT a member of (box only, zero member names or counts).
  const closedBranches = (await tx.query<ClosedBranchRow>(
    `WITH RECURSIVE ${branchMembershipCtes('$1::uuid')}
     SELECT b.id, b.name_nepali, b.name_english,
            (SELECT r.person_id FROM family_branch_roots r
              WHERE r.branch_id = b.id AND r.is_first = TRUE LIMIT 1) AS first_ancestor_id
       FROM family_branches b
      WHERE b.family_id = $1 AND b.status = 'ACTIVE' AND b.is_private = TRUE
        AND ($2::uuid IS NULL OR NOT EXISTS (
          SELECT 1 FROM bmembers m
            JOIN family_memberships fm ON fm.person_id = m.person_id
           WHERE m.branch_id = b.id AND fm.account_id = $2::uuid
             AND fm.status = 'ACTIVE' AND m.sure = TRUE
        ))
      ORDER BY b.created_at ASC, b.id ASC`,
    [familyId, viewerAccountId],
  )).rows;

  // Waiting requests for this family (never count as relatives; dotted only).
  const waitingRows = (await tx.query<WaitingRow>(
    `SELECT id, kind, target_person_id, relative_person_id, relation_to_relative, proposed_name
       FROM family_code_join_requests
      WHERE family_id = $1 AND status = 'WAITING'
      ORDER BY created_at ASC, id ASC`,
    [familyId],
  )).rows;

  const claimedWaitingTargets = new Set<string>();
  const addSelfWaiting: WaitingRow[] = [];
  for (const row of waitingRows) {
    if (row.kind === 'CLAIM_EXISTING' && row.target_person_id && visibleIds.has(row.target_person_id)) {
      claimedWaitingTargets.add(row.target_person_id);
    } else if (row.kind === 'ADD_SELF' && row.relative_person_id && visibleIds.has(row.relative_person_id)) {
      addSelfWaiting.push(row);
    }
  }

  const generationById = new Map<string, number | null>();
  const nodes: FamilyCodeTreeNodeDto[] = visiblePersons.map((person) => {
    generationById.set(person.id, person.generation);
    const isJoined = Boolean(person.is_claimed && person.claimed_user_id);
    const state = isJoined
      ? 'JOINED'
      : claimedWaitingTargets.has(person.id)
        ? 'WAITING'
        : 'FREE';
    return {
      id: person.id,
      name: person.full_name || 'Name not known',
      state,
      generation: person.generation,
      parentIds: parentsByChild.get(person.id) ?? [],
      spouseIds: spousesByPerson.get(person.id) ?? [],
    };
  });

  // Waiting ADD_SELF nodes (dotted, never real persons or edges; linked strictly to anchor relative).
  for (const waiting of addSelfWaiting) {
    const anchorId = waiting.relative_person_id!;
    const anchorGen = generationById.get(anchorId) ?? null;
    const rel = waiting.relation_to_relative ?? 'CHILD';
    let generation: number | null = anchorGen;
    let parentIds: string[] = [];
    let spouseIds: string[] = [];
    if (rel === 'CHILD') {
      generation = anchorGen === null ? null : anchorGen + 1;
      parentIds = [anchorId];
    } else if (rel === 'PARENT') {
      generation = anchorGen === null ? null : Math.max(1, anchorGen - 1);
    } else if (rel === 'SIBLING') {
      generation = anchorGen;
      parentIds = [...(parentsByChild.get(anchorId) ?? [])];
    } else if (rel === 'SPOUSE') {
      generation = anchorGen;
      spouseIds = [anchorId];
    }
    nodes.push({
      id: `waiting:${waiting.id}`,
      requestId: waiting.id,
      name: waiting.proposed_name || 'Name not known',
      state: 'WAITING',
      generation,
      parentIds,
      spouseIds,
      relationToRelative: rel,
    });
  }

  // Closed branch boxes (never reveal names or counts inside).
  for (const branch of closedBranches) {
    const label = branch.name_english?.trim() || branch.name_nepali?.trim() || 'Private branch';
    const ancestorId = branch.first_ancestor_id && visibleIds.has(branch.first_ancestor_id)
      ? branch.first_ancestor_id
      : null;
    nodes.push({
      id: `branch:${branch.id}`,
      name: label,
      state: 'CLOSED_BRANCH',
      generation: ancestorId ? (generationById.get(ancestorId) ?? null) : null,
      parentIds: ancestorId ? [ancestorId] : [],
      spouseIds: [],
      branchId: branch.id,
      branchNameNepali: branch.name_nepali,
      branchNameEnglish: branch.name_english,
    });
  }

  return {
    familyId: familyRow.id,
    familyNameNepali: familyRow.name_nepali,
    familyNameEnglish: familyRow.name_english,
    peopleCount: visiblePersons.length,
    nodes,
  };
}

/** Counts visible non-archived people in a family (respects private branches and hide-minors setting). */
export async function countVisibleFamilyPeople(
  tx: PoolClient,
  familyId: string,
  viewerAccountId: string | null,
): Promise<number> {
  const tree = await buildNamesOnlyFamilyTree(tx, familyId, viewerAccountId);
  return tree.peopleCount;
}
