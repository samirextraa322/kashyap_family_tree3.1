import { ForbiddenException, Injectable } from '@nestjs/common';
import { administeredFamilies, administersFamilyBranch } from '../../common/authority/may-administer';
import { accountMinorSql } from '../../common/privacy/known-minor';
import { isUuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { claimReviewers } from '../../database/repositories/addition-reviewers';
import type { ClaimRecord } from '../../database/repositories/claim.repository';
import type { AuthenticatedUser } from '../auth/decorators/current-user.decorator';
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
    if (typeof familyId !== 'string' || !isUuid(familyId) || !administeredFamilies(actor).includes(familyId.toLowerCase())) {
      throw new ForbiddenException({ errorCode: 'FAMILY_ADMIN_REQUIRED', message: 'Only a family admin can do this' });
    }
    const rows = (await this.db.query<Row>(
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
        ORDER BY c.created_at, c.id LIMIT 50`,
      [familyId, actor.id],
    )).rows.filter((row) => administersFamilyBranch(actor, row.branch_id));
    const photos = await this.photos.photoVersions(rows.map((row) => row.target_person_id), viewerOf(actor));
    return Promise.all(rows.map(async (row) => ({
      id: row.id,
      status: row.status,
      createdAt: row.created_at,
      claimantName: (await this.claims.accountName(row.claimant_user_id)) ?? null,
      claimantEmail: row.email,
      personId: row.target_person_id,
      personName: { ...(row.name_ne ? { ne: row.name_ne } : {}), ...(row.name_en ? { en: row.name_en } : {}) },
      photoVersion: photos.get(row.target_person_id) ?? null,
      said: row.relationship_description,
      firstYesBy: row.tier1_decision === 'VOUCHED' && row.tier1_reviewed_by
        ? { name: (await this.claims.accountName(row.tier1_reviewed_by)) ?? null, you: row.tier1_reviewed_by === actor.id }
        : null,
      // What the review itself would refuse this viewer; absent when they may decide.
      block: (await this.claims.reviewBlock(row, row.branch_id, actor)) ?? null,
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
