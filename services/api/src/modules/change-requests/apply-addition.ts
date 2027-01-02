import { BadRequestException, ForbiddenException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { ErrorCode, Gender, Role } from '@kashyap/contracts';
import type { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import type { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { mayAdminister } from '../../common/authority/may-administer';
import { familyOfPersonSql } from '../../database/repositories/families';
import { alignGenerations } from '../../database/repositories/generations';
import { isMinorProtectedOnCreate } from '../genealogy';
import { assertSecondParent } from './second-parent';
import type { ChangeRequestRecord } from './change-requests.service';

/**
 * Adding a parent, child or spouse, shared by the admin's approval and a relative's confirmation
 * (FAMILY-ADD). The caller holds the lineage graph lock and the request and target person rows.
 */

/** The stored proposal, already validated on the way in. */
export interface AdditionChanges {
  primaryNameNepali?: string;
  primaryNameEnglish?: string;
  gender?: string;
  livingStatus?: string;
  birthDateBs?: string;
  birthYearBs?: number;
  birthDateAd?: string;
  deathDateBs?: string;
  deathYearBs?: number;
  isChild?: boolean;
  childPersonId?: string;
  secondParentPersonId?: string;
  parentPersonId?: string;
  parentId?: string;
  spousePersonId?: string;
  spouseId?: string;
}

export interface AdditionActor {
  id: string;
  roles: Role[];
  roleAssignments?: Array<{ role: Role; branchId: string | null }>;
}

/** How a new record came to be. The default is the admin route. */
export interface AdditionOrigin {
  createdVia: 'admin_direct' | 'proposal';
  birthSource: 'verified' | 'self_reported';
  trust: 'verifier' | 'mutual_consent';
  minorProtected: boolean;
}

const ADMIN_ORIGIN: AdditionOrigin = { createdVia: 'admin_direct', birthSource: 'verified', trust: 'verifier', minorProtected: false };

/**
 * An admin needs authority over both people, and a record with no branch is the main admin's. A relative's or
 * inviter's confirmation carries no roles: it keeps its own rule, that the two are not in different branches.
 */
function mayLink(actor: AdditionActor, branchA: string | null, branchB: string | null, as?: Role[]): boolean {
  if (actor.roles.length === 0) return !branchA || !branchB || branchA === branchB;
  return mayAdminister(actor, branchA, as) && mayAdminister(actor, branchB, as);
}

const yearOf = (date?: string): number | null => (date ? Number(String(date).slice(0, 4)) : null);

/** In the branch and the family of `relative`. Keeps each date in the calendar it was typed in; nothing is converted. */
function insertRelative(
  client: PoolClient,
  changes: AdditionChanges,
  relative: { id: string; branch_id: string | null },
  generation: number | null,
  origin: AdditionOrigin,
) {
  return client.query(
    `INSERT INTO persons (gender, living_status, branch_id, generation, version,
       birth_date_bs, birth_year_bs, birth_date_ad, death_date_bs, death_year_bs, created_via, birth_source, is_minor_protected, family_id)
     VALUES ($1, $2, $3, $4, 1, $5, $6, $7, $8, $9, $10, $11, $12, ${familyOfPersonSql('$13')}) RETURNING *`,
    [
      changes.gender || Gender.UNKNOWN,
      changes.livingStatus || 'LIVING',
      relative.branch_id,
      generation,
      changes.birthDateBs || null,
      changes.birthYearBs || yearOf(changes.birthDateBs),
      changes.birthDateAd || null,
      changes.deathDateBs || null,
      changes.deathYearBs || yearOf(changes.deathDateBs),
      origin.createdVia,
      origin.birthSource,
      origin.minorProtected,
      relative.id,
    ],
  );
}

export interface AdditionInput {
  requestType: string;
  changes: AdditionChanges;
  targetPerson: { id: string; branch_id: string | null; generation: number };
  changeRequestId: string;
  /** The admin who approves, or the relative who confirms (with no roles). */
  actor: AdditionActor;
  notes?: string | null;
  origin?: AdditionOrigin;
}

/** Returns the relative that was added or linked. */
export async function applyAddition(
  client: PoolClient,
  linkRepo: GenealogyLinkRepository,
  input: AdditionInput,
): Promise<string | null> {
  const { requestType, changes, targetPerson, changeRequestId, actor: reviewer } = input;
  const origin = input.origin ?? ADMIN_ORIGIN;
  if (requestType === 'ADD_CHILD' || (requestType === 'ADD_PARENT_LINK' && changes.isChild)) {
    await assertSecondParent(client, linkRepo, targetPerson.id, changes);
    let childId = changes.childPersonId;
    if (!childId) {
      // Every route that adds a child applies the same minor-protection default (isMinorProtectedOnCreate).
      const childOrigin: AdditionOrigin = {
        ...origin,
        minorProtected:
          origin.minorProtected ||
          isMinorProtectedOnCreate({
            livingStatus: changes.livingStatus,
            birthDateAd: changes.birthDateAd,
            birthDateBs: changes.birthDateBs,
            birthYearBs: changes.birthYearBs ?? yearOf(changes.birthDateBs),
          }),
      };
      // Create child person
      const newChildRes = await insertRelative(client, changes, targetPerson, targetPerson.generation === null ? null : targetPerson.generation + 1, childOrigin);
      const newChild = newChildRes.rows[0];
      childId = newChild.id;

      if (changes.primaryNameNepali) {
        const parts = changes.primaryNameNepali.trim().split(/\s+/);
        await client.query(
          `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
           VALUES ($1, 'ne', $2, $3, $4, TRUE)`,
          [childId, parts[0] || 'अज्ञात', parts.slice(1).join(' '), changes.primaryNameNepali],
        );
      }
      if (changes.primaryNameEnglish) {
        const parts = changes.primaryNameEnglish.trim().split(/\s+/);
        await client.query(
          `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
           VALUES ($1, 'en', $2, $3, $4, TRUE)`,
          [childId, parts[0] || 'Unknown', parts.slice(1).join(' '), changes.primaryNameEnglish],
        );
      }
    }

    // Prevent self-link
    if (targetPerson.id === childId) {
      throw new BadRequestException({ errorCode: ErrorCode.SELF_LINK_PROHIBITED, message: 'Self-link prohibited' });
    }

    // Cycle detection check via M3 GenealogyLinkRepository
    const wouldCycle = await linkRepo.checkWouldCreateCycle(targetPerson.id, childId, client);
    if (wouldCycle) {
      throw new BadRequestException({
        errorCode: ErrorCode.CYCLE_DETECTED,
        message: 'Adding this parent-child link would create a directed cycle in the family tree graph',
      });
    }

    // Cross-branch link dual authority check
    const childBranchRes = await client.query('SELECT branch_id FROM persons WHERE id = $1', [childId]);
    const childBranchId = childBranchRes.rows[0]?.branch_id;
    if (!mayLink(reviewer, targetPerson.branch_id, childBranchId)) {
      throw new ForbiddenException({
        errorCode: ErrorCode.BRANCH_MISMATCH,
        message: 'Cross-branch relationship links require administrative authority for both branches',
      });
    }

    // The other parent's link needs the same authority as the first one's.
    if (changes.secondParentPersonId) {
      const other = (await client.query('SELECT branch_id FROM persons WHERE id = $1', [changes.secondParentPersonId])).rows[0];
      if (!mayLink(reviewer, other?.branch_id, childBranchId)) {
        throw new ForbiddenException({
          errorCode: ErrorCode.BRANCH_MISMATCH,
          message: 'Cross-branch relationship links require administrative authority for both branches',
        });
      }
    }

    // Insert parent_links
    await client.query(
      `INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, created_by, trust, family_id)
       VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED', $3, $4, ${familyOfPersonSql('$1')})
       ON CONFLICT (parent_id, child_id) DO NOTHING`,
      [targetPerson.id, childId, reviewer.id, origin.trust],
    );
    await alignGenerations(client, targetPerson.id, childId, 1);
    if (changes.secondParentPersonId) {
      await client.query(
        `INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, created_by, trust, family_id)
         VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED', $3, $4, ${familyOfPersonSql('$1')})
         ON CONFLICT (parent_id, child_id) DO NOTHING`,
        [changes.secondParentPersonId, childId, reviewer.id, origin.trust],
      );
      await alignGenerations(client, changes.secondParentPersonId, childId, 1);
      await client.query('UPDATE persons SET version = version + 1, updated_at = NOW() WHERE id = $1', [changes.secondParentPersonId]);
    }

    await client.query('UPDATE persons SET version = version + 1, updated_at = NOW() WHERE id = $1', [targetPerson.id]);
    return childId ?? null;
  } else if (requestType === 'ADD_PARENT' || requestType === 'ADD_PARENT_LINK') {
    let parentId = changes.parentPersonId || changes.parentId;
    if (!parentId) {
      // Create parent person
      const newParentRes = await insertRelative(client, changes, targetPerson, targetPerson.generation === null ? null : Math.max(1, targetPerson.generation - 1), origin);
      const newParent = newParentRes.rows[0];
      parentId = newParent.id;

      if (changes.primaryNameNepali) {
        const parts = changes.primaryNameNepali.trim().split(/\s+/);
        await client.query(
          `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
           VALUES ($1, 'ne', $2, $3, $4, TRUE)`,
          [parentId, parts[0] || 'अज्ञात', parts.slice(1).join(' '), changes.primaryNameNepali],
        );
      }
      if (changes.primaryNameEnglish) {
        const parts = changes.primaryNameEnglish.trim().split(/\s+/);
        await client.query(
          `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
           VALUES ($1, 'en', $2, $3, $4, TRUE)`,
          [parentId, parts[0] || 'Unknown', parts.slice(1).join(' '), changes.primaryNameEnglish],
        );
      }
    }

    if (targetPerson.id === parentId) {
      throw new BadRequestException({ errorCode: ErrorCode.SELF_LINK_PROHIBITED, message: 'Self-link prohibited' });
    }

    // Cycle detection check via M3 GenealogyLinkRepository
    const wouldCycleParent = await linkRepo.checkWouldCreateCycle(parentId, targetPerson.id, client);
    if (wouldCycleParent) {
      throw new BadRequestException({
        errorCode: ErrorCode.CYCLE_DETECTED,
        message: 'Adding this parent-child link would create a directed cycle in the family tree graph',
      });
    }

    // Cross-branch link dual authority check
    const parentBranchRes = await client.query('SELECT branch_id FROM persons WHERE id = $1', [parentId]);
    const parentBranchId = parentBranchRes.rows[0]?.branch_id;
    if (!mayLink(reviewer, targetPerson.branch_id, parentBranchId)) {
      throw new ForbiddenException({
        errorCode: ErrorCode.BRANCH_MISMATCH,
        message: 'Cross-branch relationship links require administrative authority for both branches',
      });
    }

    await client.query(
      `INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, created_by, trust, family_id)
       VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED', $3, $4, ${familyOfPersonSql('$1')})
       ON CONFLICT (parent_id, child_id) DO NOTHING`,
      [parentId, targetPerson.id, reviewer.id, origin.trust],
    );
    await alignGenerations(client, parentId, targetPerson.id, 1);

    await client.query('UPDATE persons SET version = version + 1, updated_at = NOW() WHERE id = $1', [targetPerson.id]);
    return parentId ?? null;
  } else if (requestType === 'ADD_SPOUSE' || requestType === 'ADD_SPOUSE_LINK') {
    let spouseId = changes.spousePersonId || changes.spouseId;
    if (!spouseId) {
      const newSpouseRes = await insertRelative(client, changes, targetPerson, targetPerson.generation, origin);
      const newSpouse = newSpouseRes.rows[0];
      spouseId = newSpouse.id;

      if (changes.primaryNameNepali) {
        const parts = changes.primaryNameNepali.trim().split(/\s+/);
        await client.query(
          `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
           VALUES ($1, 'ne', $2, $3, $4, TRUE)`,
          [spouseId, parts[0] || 'अज्ञात', parts.slice(1).join(' '), changes.primaryNameNepali],
        );
      }
      if (changes.primaryNameEnglish) {
        const parts = changes.primaryNameEnglish.trim().split(/\s+/);
        await client.query(
          `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
           VALUES ($1, 'en', $2, $3, $4, TRUE)`,
          [spouseId, parts[0] || 'Unknown', parts.slice(1).join(' '), changes.primaryNameEnglish],
        );
      }
    }

    if (targetPerson.id === spouseId) {
      throw new BadRequestException({ errorCode: ErrorCode.SELF_LINK_PROHIBITED, message: 'Self-link prohibited' });
    }

    // Enforce dual-branch authorization if existing spouse belongs to a different branch
    const spouseRes = await client.query('SELECT * FROM persons WHERE id = $1', [spouseId]);
    const spousePerson = spouseRes.rows[0];
    const spouseCrossBranch = !!spousePerson?.branch_id && spousePerson.branch_id !== targetPerson.branch_id;
    if (spousePerson && !mayLink(reviewer, targetPerson.branch_id, spousePerson.branch_id, spouseCrossBranch ? [Role.BRANCH_ADMIN] : undefined)) {
      throw new ForbiddenException({
        errorCode: ErrorCode.BRANCH_MISMATCH,
        message: 'Cross-branch spouse linking requires administrative authority over both branches',
      });
    }

    const spouseProvenance = {
      changeRequestId,
      approvedBy: reviewer.id,
      approvedAt: new Date().toISOString(),
      notes: input.notes || 'Approved via governed genealogy change request',
    };

    await client.query(
      `INSERT INTO spouse_links (person_id, spouse_id, status, created_by, confidence, provenance, trust, family_id)
       VALUES ($1, $2, 'CURRENT', $3, 'VERIFIED', $4, $5, ${familyOfPersonSql('$1')})
       ON CONFLICT (person_id, spouse_id) DO UPDATE SET confidence = 'VERIFIED', provenance = EXCLUDED.provenance`,
      [targetPerson.id, spouseId, reviewer.id, JSON.stringify(spouseProvenance), origin.trust],
    );
    await alignGenerations(client, targetPerson.id, spouseId, 0);

    await client.query('UPDATE persons SET version = version + 1, updated_at = NOW() WHERE id = $1', [targetPerson.id]);
    return spouseId ?? null;
  }
  return null;
}

export async function finalizeApproval(
  client: PoolClient,
  auditOutboxRepo: AuditOutboxRepository,
  input: {
    gcr: ChangeRequestRecord;
    requestType: string;
    reviewerId: string | null;
    actorId: string;
    actorRole: string;
    reviewNotes?: string | null;
    transitionNote: string;
    action: 'CHANGE_REQUEST_APPROVED_AND_MERGED' | 'CHANGE_REQUEST_CONFIRMED_BY_RELATIVE' | 'FOUNDING_ADDITION_APPLIED'
      | 'CHANGE_REQUEST_APPLIED_WITHOUT_SECOND_ADMIN';
  },
): Promise<ChangeRequestRecord> {
  const { gcr, requestType } = input;
  const updatedRes = await client.query<ChangeRequestRecord>(
    `UPDATE genealogy_change_requests 
     SET status = 'APPROVED',
         reviewed_by = $1,
         reviewed_at = NOW(),
         review_notes = $2,
         version = version + 1,
         updated_at = NOW()
     WHERE id = $3 RETURNING *`,
    [input.reviewerId, input.reviewNotes || null, gcr.id],
  );
  const updated = updatedRes.rows[0];

  await client.query(
    `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
     VALUES ('CHANGE_REQUEST', $1, $2, 'APPROVED', $3, $4)`,
    [gcr.id, gcr.status, input.actorId, input.transitionNote],
  );

  await auditOutboxRepo.recordAuditIntent(
    {
      action: input.action,
      entityType: 'CHANGE_REQUEST',
      entityId: gcr.id,
      actorId: input.actorId,
      actorRole: input.actorRole,
      oldValue: { status: gcr.status, baseVersion: gcr.base_version },
      newValue: {
        status: 'APPROVED',
        requestType,
        targetPersonId: gcr.target_person_id,
        reviewNotes: input.reviewNotes,
        ...(input.action === 'CHANGE_REQUEST_CONFIRMED_BY_RELATIVE' ? { confirmedBy: 'RELATIVE' } : {}),
        ...(input.action === 'CHANGE_REQUEST_APPLIED_WITHOUT_SECOND_ADMIN' ? { appliedWithoutSecondAdmin: true } : {}),
      },
    },
    client,
  );

  // Other additions waiting for a relative on the same person are not made stale by this one. Nor are the
  // others of the same family sending, wherever they wait: else an admin could approve only one parent.
  // The other parent of a child has a new version too.
  const second = (gcr.proposed_changes as AdditionChanges | undefined)?.secondParentPersonId;
  if (gcr.target_person_id && /^ADD_(PARENT|CHILD|SPOUSE)/.test(requestType)) {
    for (const changedId of second ? [gcr.target_person_id, second] : [gcr.target_person_id]) await client.query(
      `UPDATE genealogy_change_requests r SET base_version = p.version
         FROM persons p
        WHERE p.id = r.target_person_id AND r.target_person_id = $1 AND r.id <> $2
          AND r.base_version = p.version - 1
          AND ((r.status = 'PENDING' AND r.relative_state = 'OPEN')
            OR (r.status IN ('PENDING', 'RESUBMITTED', 'ESCALATED') AND r.family_sending_id = $3 AND r.requester_user_id = $4))`,
      [changedId, gcr.id, gcr.family_sending_id ?? null, gcr.requester_user_id],
    );
  }
  return updated;
}
