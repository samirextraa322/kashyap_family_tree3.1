import { asBranchReviewer, branchHidden, looksAfterPrivateBranch } from '../../database/repositories/branch-wall';
import { ForbiddenException, Injectable } from '@nestjs/common';
import { administeredFamilies, administersFamilyBranch } from '../../common/authority/may-administer';
import { accountMinorSql } from '../../common/privacy/known-minor';
import { isUuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { claimDecidableAlone, claimReviewers } from '../../database/repositories/addition-reviewers';
import type { ClaimRecord } from '../../database/repositories/claim.repository';
import type { AuthenticatedUser } from '../auth';
import { PersonPhotoService, viewerOf } from '../genealogy';
import { ClaimsService } from './claims.service';

type Row = ClaimRecord & {
  branch_id: string; name_ne: string | null; name_en: string | null; email: string | null; child: boolean;
  created_at: string;
};

/**
 * What a family's owner or admin has to answer about "this is me", as cards for the app. It only reads; every
 * answer goes through the same review routes and rules as on the admin website.
 */
@Injectable()
export class ClaimReviewQueueService {
  constructor(
    private readonly db: DatabaseService,
    private readonly claims: ClaimsService,
    private readonly photos: PersonPhotoService,
  ) {}

  async toDecide(actor: AuthenticatedUser, familyId: unknown) {
    const runs = typeof familyId === 'string' && isUuid(familyId) && administeredFamilies(actor).includes(familyId.toLowerCase());
    // An admin of a private branch of this family gets what waits inside it, and nothing else.
    if (typeof familyId !== 'string' || !isUuid(familyId) || (!runs && !(await looksAfterPrivateBranch(this.db, actor.id, familyId)))) {
      throw new ForbiddenException({ errorCode: 'FAMILY_ADMIN_REQUIRED', message: 'Only a family admin can do this' });
    }
    const found = (await this.db.query<Row>(
      `SELECT c.*, p.branch_id,
              (p.is_minor_protected OR ${accountMinorSql('u')}) AS child,
              (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'ne'
                ORDER BY n.is_primary DESC, n.id LIMIT 1) AS name_ne,
              (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'en'
                ORDER BY n.is_primary DESC, n.id LIMIT 1) AS name_en,
              (SELECT e.email FROM account_email_identities e WHERE e.user_id = c.claimant_user_id LIMIT 1) AS email
         FROM profile_claims c
         JOIN persons p ON p.id = c.target_person_id AND p.is_archived = FALSE
         JOIN user_accounts u ON u.id = c.claimant_user_id AND u.deleted_at IS NULL
        WHERE p.family_id = $1 AND c.claimant_user_id <> $2
          AND c.status IN ('PENDING_TIER1', 'PENDING_TIER2', 'RESUBMITTED', 'ESCALATED', 'DISPUTED')
        ORDER BY c.created_at, c.id LIMIT 500`,
      [familyId, actor.id],
    )).rows;
    // Whom a private branch hides from this account is not listed; what is inside one of theirs is theirs to decide.
    const behind = await branchHidden(this.db, actor.id);
    const rows: Array<Row & { as: AuthenticatedUser }> = [];
    for (const row of found) {
      if (behind.persons.includes(row.target_person_id) || behind.accounts.includes(row.claimant_user_id)) continue;
      const as = administersFamilyBranch(actor, row.branch_id) ? actor : await asBranchReviewer(this.db, actor, 'claim', row.id);
      if (administersFamilyBranch(as, row.branch_id)) rows.push({ ...row, as });
      if (rows.length === 50) break;
    }
    const named = async (id: string) => (behind.accounts.includes(id) ? null : (await this.claims.accountName(id)) ?? null);
    const photos = await this.photos.photoVersions(rows.map((row) => row.target_person_id), viewerOf(actor));
    return Promise.all(rows.map(async (row) => ({
      id: row.id,
      // Nobody else can confirm: this account's yes is enough, and can be undone.
      alone: row.status !== 'DISPUTED' && (await claimDecidableAlone(this.db, row.id, actor.id)),
      status: row.status,
      createdAt: row.created_at,
      claimantName: (await this.claims.accountName(row.claimant_user_id)) ?? null,
      claimantEmail: row.email,
      personId: row.target_person_id,
      personName: { ...(row.name_ne ? { ne: row.name_ne } : {}), ...(row.name_en ? { en: row.name_en } : {}) },
      photoVersion: photos.get(row.target_person_id) ?? null,
      said: row.relationship_description,
      firstYesBy: row.tier1_decision === 'VOUCHED' && row.tier1_reviewed_by
        ? { name: await named(row.tier1_reviewed_by), you: row.tier1_reviewed_by === actor.id }
        : null,
      // What the review itself would refuse this viewer; absent when they may decide.
      block: (await this.claims.reviewBlock(row, row.branch_id, row.as)) ?? null,
      // Whether anybody else could decide it: without one, the second yes of a "this is me" never comes.
      otherReviewer: (await claimReviewers(this.db, row.id)).some((id) => id !== actor.id),
      warnings: [
        ...(row.status === 'DISPUTED' ? ['DISPUTED'] : []),
        ...(row.status === 'ESCALATED' ? ['ESCALATED'] : []),
        ...(row.child ? ['PROTECTED_CHILD'] : []),
      ],
    })));
  }
}
