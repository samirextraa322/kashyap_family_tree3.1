import { asBranchReviewer, branchHidden, hiddenChangeSql, looksAfterPrivateBranch } from '../../database/repositories/branch-wall';
import { ForbiddenException, Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { administeredFamilies, administersFamilyBranch } from '../../common/authority/may-administer';
import { memberNames } from '../../common/names/member-names';
import { isUuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { additionReviewers } from '../../database/repositories/addition-reviewers';
import { requestFamilySql } from '../../database/repositories/families';
import type { AuthenticatedUser } from '../auth';
import { PersonPhotoService, viewerOf } from '../genealogy';
import { ChangeRequestRecord, ChangeRequestsService, proposedBranchId, reviewPersonId } from './change-requests.service';
import { FamilyAddService, toProposal } from './family-add.service';
import { EXISTING_RELATIVE_KEYS } from './proposal-validation';

const ADDITIONS = ['ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE'];
type Name = { ne?: string; en?: string };

/**
 * The requests of one family that wait for an admin, as cards for the app: who asks, about whom, and what
 * would change. It only reads; every answer goes through the same review routes and rules as on the website.
 */
@Injectable()
export class ChangeReviewQueueService {
  constructor(
    private readonly db: DatabaseService,
    private readonly requests: ChangeRequestsService,
    private readonly familyAdd: FamilyAddService,
    private readonly photos: PersonPhotoService,
  ) {}

  async toDecide(actor: AuthenticatedUser, familyId: unknown) {
    const runs = typeof familyId === 'string' && isUuid(familyId) && administeredFamilies(actor).includes(familyId.toLowerCase());
    // An admin of a private branch of this family gets what waits inside it, and nothing else.
    if (typeof familyId !== 'string' || !isUuid(familyId) || (!runs && !(await looksAfterPrivateBranch(this.db, actor.id, familyId)))) {
      throw new ForbiddenException({ errorCode: 'FAMILY_ADMIN_REQUIRED', message: 'Only a family admin can do this' });
    }
    const behind = await branchHidden(this.db, actor.id);
    const items = await this.db.transaction(async (client) => {
      // One that still waits for a relative's yes is not yet an admin's job.
      const rows = (await client.query<ChangeRequestRecord>(
        `SELECT r.* FROM genealogy_change_requests r
          WHERE ${requestFamilySql('r')} = $1 AND r.requester_user_id <> $2
            AND r.status IN ('PENDING', 'RESUBMITTED', 'ESCALATED')
            AND NOT COALESCE(r.status = 'PENDING' AND r.relative_state = 'OPEN' AND r.relative_expires_at > NOW(), FALSE)
            -- Whom a private branch hides from this account is not listed (branch-wall.ts).
            AND NOT ${hiddenChangeSql('r', '$3::uuid[]', '$4::uuid[]')}
          ORDER BY r.created_at, r.id LIMIT 500`,
        [familyId, actor.id, behind.persons, behind.accounts],
      )).rows;
      const out = [];
      for (const row of rows) {
        const item = await this.card(client, actor, row);
        if (item) out.push(item);
        if (out.length === 50) break;
      }
      return out;
    });
    const photos = await this.photos.photoVersions(
      items.flatMap((item) => (item.personId ? [item.personId] : [])), viewerOf(actor));
    return items.map((item) => ({ ...item, photoVersion: (item.personId && photos.get(item.personId)) || null }));
  }

  private async card(client: PoolClient, actor: AuthenticatedUser, row: ChangeRequestRecord) {
    const changes = (row.proposed_changes ?? {}) as Record<string, unknown>;
    const personId = reviewPersonId(row);
    const person = personId
      ? (await client.query<{ branch_id: string | null; child: boolean }>(
          'SELECT branch_id, is_minor_protected AS child FROM persons WHERE id = $1', [personId])).rows[0]
      : undefined;
    // Only this family's branches: a request without one is the main admin's. An admin of the private branch it
    // is inside holds, for it, what the branch's admin holds.
    const records = personId ? person?.branch_id : proposedBranchId(row);
    if (!administersFamilyBranch(actor, records)) actor = await asBranchReviewer(client, actor, 'change', row.id);
    if (!administersFamilyBranch(actor, records)) return null;

    const type = row.request_type as string;
    const mayDecide = await this.requests.decides(client, actor, row);
    const relativeId = [...EXISTING_RELATIVE_KEYS].map((key) => changes[key])
      .find((id): id is string => typeof id === 'string' && isUuid(id));
    let relativeName: Name | null = null, relativeChild = false;
    if (relativeId && await this.familyAdd.canSee(client, actor.id, relativeId)) {
      relativeName = await this.familyAdd.names(client, relativeId);
      relativeChild = !!(await client.query('SELECT 1 FROM persons WHERE id = $1 AND is_minor_protected', [relativeId])).rowCount;
    }
    const secondId = changes.secondParentPersonId;
    // A name this admin may not see is left out, never the request: it still has to be answered.
    const secondParentName = typeof secondId === 'string' && await this.familyAdd.canSee(client, actor.id, secondId)
      ? await this.familyAdd.names(client, secondId) : {};
    const added: Name = {
      ...(typeof changes.primaryNameNepali === 'string' ? { ne: changes.primaryNameNepali } : {}),
      ...(typeof changes.primaryNameEnglish === 'string' ? { en: changes.primaryNameEnglish } : {}),
    };
    const similar = mayDecide && ADDITIONS.includes(type) && !relativeId && !!row.target_person_id &&
      (await this.familyAdd.similarPeople(client, toProposal(row))).length > 0;
    const requester = (await memberNames(this.db, [row.requester_user_id], actor.id, client)).get(row.requester_user_id);
    const snapshot = (row.current_snapshot ?? {}) as Record<string, unknown>;
    return {
      id: row.id,
      type,
      createdAt: row.created_at,
      requesterName: requester ? { ...(requester.nepali ? { ne: requester.nepali } : {}), ...(requester.english ? { en: requester.english } : {}) } : null,
      personId: row.target_person_id ?? null,
      personName: row.target_person_id ? await this.familyAdd.names(client, row.target_person_id) : added,
      linksExisting: !!relativeId,
      relativeName,
      ...(secondId ? { secondParentName } : {}),
      addedName: added,
      // Old and new, only what differs, and only for somebody who may decide it.
      changes: mayDecide
        ? Object.entries(changes)
            .filter(([key, value]) => !(EXISTING_RELATIVE_KEYS as readonly string[]).includes(key)
              && key !== 'secondParentPersonId'
              && !(ADDITIONS.includes(type) && key.startsWith('primaryName'))
              && (ADDITIONS.includes(type) ? value != null && value !== '' : (snapshot[key] ?? '') !== (value ?? '')))
            .map(([field, value]) => ({ field, old: ADDITIONS.includes(type) ? null : snapshot[field] ?? null, new: value ?? null }))
        : [],
      block: mayDecide ? null : 'CLOSE_FAMILY',
      otherReviewer: (await additionReviewers(client, row.id)).some((id) => id !== actor.id),
      warnings: [
        ...(row.status === 'ESCALATED' ? ['ESCALATED'] : []),
        ...(row.relative_state === 'OBJECTED' ? ['RELATIVE_OBJECTED'] : []),
        ...(similar ? ['POSSIBLE_DUPLICATE'] : []),
        ...(person?.child || relativeChild ? ['PROTECTED_CHILD'] : []),
      ],
    };
  }
}
