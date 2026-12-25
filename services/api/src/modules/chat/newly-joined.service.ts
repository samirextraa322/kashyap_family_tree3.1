import { Injectable } from '@nestjs/common';
import { DatabaseService } from '../../database/database.service';
import { member, type AuthenticatedUser } from '../auth';
import { FamilyCirclesService, PersonPhotoService, PrivacyEngineService, type ViewerContext } from '../genealogy';
import { directParticipantsEligible } from './direct-chat-safety';

/** How long a relative counts as newly joined. */
export const NEWLY_JOINED_DAYS = 7;
/** The app shows one at a time; a few more let it move on when a card is closed. */
const LIMIT = 5;

export interface NewlyJoined {
  personId: string;
  name: string | null;
  nameNepali: string | null;
  nameEnglish: string | null;
  joinedAt: Date;
  photoVersion?: string;
  /** A private chat with them would open. */
  canMessage: boolean;
}

interface JoinedRow { person_id: string; account_id: string; joined_at: Date; name: string | null; name_ne: string | null; name_en: string | null }

/** Relatives who joined this week, for the people in whose family circles they stand. */
@Injectable()
export class NewlyJoinedService {
  private readonly privacy = new PrivacyEngineService();

  constructor(
    private readonly db: DatabaseService,
    private readonly circles: FamilyCirclesService,
    private readonly photos: PersonPhotoService,
  ) {}

  async list(user: AuthenticatedUser): Promise<{ items: NewlyJoined[] }> {
    member(user);
    if (!user.personId) return { items: [] };
    const base: ViewerContext = {
      userId: user.id, personId: user.personId, roles: user.roles, roleAssignments: user.roleAssignments, branchIds: user.branchIds, isVerifiedMember: true,
    };
    const viewer = await this.circles.withCircles(base);
    const near = [...viewer.circles?.seen.keys() ?? []].filter((id) => id !== user.personId && this.privacy.isNearRelative(viewer, id));
    if (!near.length) return { items: [] };
    const name = (language?: 'ne' | 'en') => `(SELECT n.full_name FROM person_names n WHERE n.person_id = p.id
      ${language ? `AND n.language = '${language}'` : ''} ORDER BY n.is_primary DESC, n.id LIMIT 1)`;
    const rows = (await this.db.query<JoinedRow>(
      `SELECT p.id AS person_id, u.id AS account_id, max(c.joined_at) AS joined_at,
              ${name()} AS name, ${name('ne')} AS name_ne, ${name('en')} AS name_en
         FROM (SELECT target_person_id AS person_id, claimant_user_id AS account_id, reviewed_at AS joined_at
                 FROM profile_claims WHERE status = 'APPROVED' AND target_person_id = ANY($1::uuid[])
               UNION ALL
               SELECT target_person_id, consumed_by, consumed_at FROM person_link_invitations WHERE target_person_id = ANY($1::uuid[])) c
         JOIN persons p ON p.id = c.person_id AND p.claimed_user_id = c.account_id AND p.is_claimed AND p.is_archived = FALSE
         JOIN user_accounts u ON u.id = p.claimed_user_id AND u.person_id = p.id
        WHERE c.joined_at > NOW() - make_interval(days => $3) AND u.id <> $2
          AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM chat_blocks b WHERE (b.blocker_id = $2 AND b.blocked_id = u.id) OR (b.blocker_id = u.id AND b.blocked_id = $2))
        GROUP BY p.id, u.id ORDER BY joined_at DESC, p.id LIMIT ${LIMIT}`, [near, user.id, NEWLY_JOINED_DAYS])).rows.filter((row) => row.name);
    const versions = await this.photos.personPhotos(rows.map((row) => row.person_id), user);
    const items: NewlyJoined[] = [];
    for (const row of rows) {
      const photoVersion = versions.get(row.person_id);
      items.push({
        personId: row.person_id, name: row.name, nameNepali: row.name_ne, nameEnglish: row.name_en, joinedAt: row.joined_at,
        ...(photoVersion ? { photoVersion } : {}),
        canMessage: await directParticipantsEligible(this.db, [user.id, row.account_id]),
      });
    }
    return { items };
  }
}
