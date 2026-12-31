import { accountPersonSql, requestPlace, selectedFamilySql } from '../../common/family/request-place';
import { Injectable, NotFoundException, Optional } from '@nestjs/common';
import { createHash } from 'crypto';
import { LivingStatus, PersonDetailDto, PrivacyVisibility, Role } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { connectedPeople } from '../../database/repositories/family-door';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { MediaStorageService } from '../../media/media-storage.service';
import type { AuthenticatedUser } from '../auth';
import { PrivacyEngineService, ViewerContext } from './privacy/privacy-engine.service';
import { FamilyCirclesService } from './privacy/family-circles.service';

/** Person privacy columns and the READY thumbnail of its scoped photo (legacy account photo when off). */
export interface PersonPhotoRow {
  id: string;
  family_id?: string;
  branch_id: string | null;
  living_status: LivingStatus;
  birth_year_bs: number | null;
  birth_date_bs: string | null;
  birth_date_ad: string | Date | null;
  is_minor_protected: boolean;
  is_archived: boolean;
  claimed_user_id: string;
  profile_visibility: PrivacyVisibility;
  address_visibility: PrivacyVisibility;
  dob_visibility: PrivacyVisibility;
  phone_visibility: PrivacyVisibility;
  asset_id: string;
  thumbnail_id: string;
  thumbnail_checksum: string;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const PROBE = 'photo';

/**
 * Which media may ever leave through the Person photo route: the READY, clean thumbnail of the photo that
 * the selected Person has chosen; with the switch off, retain the account photo rule. Never an original,
 * evidence or any other asset. A chat
 * block in either direction between viewer and owner hides it, as it does elsewhere between two members.
 */
const candidatesSql = () => `
  SELECT p.id, ${selectedFamilySql() ? 'p.family_id,' : ''} p.branch_id, p.living_status, p.birth_year_bs, p.birth_date_bs, p.birth_date_ad,
         p.is_minor_protected, p.is_archived, p.claimed_user_id,
         p.profile_visibility, p.address_visibility, p.dob_visibility, p.phone_visibility,
         a.id AS asset_id, t.id AS thumbnail_id, t.sha256_checksum AS thumbnail_checksum
  FROM persons p
  JOIN user_accounts u ON u.id = p.claimed_user_id AND ${selectedFamilySql() ? `EXISTS (SELECT 1 FROM family_memberships photo_place WHERE photo_place.account_id = u.id AND photo_place.person_id = p.id AND photo_place.family_id = p.family_id AND photo_place.status = 'ACTIVE')` : 'u.person_id = p.id'}
  JOIN media_assets a ON a.id = ${selectedFamilySql() ? 'p.avatar_asset_id' : 'u.avatar_asset_id'} AND a.uploader_user_id = u.id
  JOIN media_image_jobs j ON j.source_asset_id = a.id AND j.status = 'READY'
  JOIN media_derivatives d ON d.source_asset_id = a.id AND d.kind = 'thumbnail'
       AND d.source_checksum = a.sha256_checksum
  JOIN media_assets t ON t.id = d.asset_id
  WHERE p.id = ANY($1::uuid[]) AND p.is_archived = FALSE AND p.is_claimed = TRUE
    AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
    AND a.bucket = 'private-profiles' AND a.quarantine_status = 'CLEAN'
    AND a.retention_status IN ('ACTIVE','LEGAL_HOLD') AND a.file_name NOT LIKE 'evidence%'
    AND NOT EXISTS (SELECT 1 FROM claim_evidence_attachments c WHERE c.media_asset_id = a.id)
    AND NOT EXISTS (SELECT 1 FROM change_request_evidence_attachments e WHERE e.media_asset_id = a.id)
    AND t.bucket = 'private-derivatives' AND t.mime_type = 'image/webp' AND t.quarantine_status = 'CLEAN'
    AND t.retention_status IN ('ACTIVE','LEGAL_HOLD')
    AND NOT EXISTS (SELECT 1 FROM chat_blocks b
      WHERE (b.blocker_id = $2 AND b.blocked_id = u.id) OR (b.blocker_id = u.id AND b.blocked_id = $2))`;

/** What the app needs to draw a member's photo: the Person route to ask and the version to ask for. */
export interface MemberPhoto {
  personId: string;
  version: string;
}

/** Opaque: changes when the photo changes and cannot be turned back into a media id. */
export function photoVersionOf(row: Pick<PersonPhotoRow, 'asset_id' | 'thumbnail_checksum'>): string {
  return createHash('sha256').update(`person-photo:${row.asset_id}:${row.thumbnail_checksum}`).digest('hex').slice(0, 16);
}

/** Pure privacy check matching {@link PersonPhotoService.canSeePhoto}. */
export function canSeePersonPhoto(
  person: PersonPhotoRow,
  viewer: ViewerContext | undefined,
  privacyEngine: PrivacyEngineService,
): boolean {
  const record = { ...person, branch_id: person.branch_id ?? undefined, claimed_user_id: person.claimed_user_id ?? undefined };
  if (!viewer?.userId || person.is_archived || !privacyEngine.isRecordVisible(record, viewer)) return false;
  const profile = {
    id: person.id,
    branchId: person.branch_id ?? undefined,
    livingStatus: person.living_status,
    birthYearBs: person.birth_year_bs ?? undefined,
    birthDateBs: person.birth_date_bs ?? undefined,
    birthDateAd: person.birth_date_ad ?? undefined,
    isMinorProtected: person.is_minor_protected,
    claimedByUserId: person.claimed_user_id,
    avatarUrl: PROBE,
    privacy: {
      phoneVisibility: person.phone_visibility,
      addressVisibility: person.address_visibility,
      dobVisibility: person.dob_visibility,
      profileVisibility: person.profile_visibility,
    },
  } as unknown as PersonDetailDto;
  return privacyEngine.filterPersonDetail(profile, viewer).avatarUrl === PROBE;
}

/**
 * Single-family-scoped author avatar subquery matching {@link candidatesSql}
 * for aggregate feeds. Never reads a photo from another family or a departed place.
 */
export function authorPhotoSubquerySql(familyExpr: string, authorExpr: string, viewerParam: string): string {
  return `SELECT pp.id, pp.family_id, pp.branch_id, pp.living_status,
      pp.birth_year_bs, pp.birth_date_bs, pp.birth_date_ad::text AS birth_date_ad,
      pp.is_minor_protected, pp.is_archived, pp.claimed_user_id,
      pp.profile_visibility, pp.address_visibility, pp.dob_visibility, pp.phone_visibility,
      a.id AS asset_id, t.id AS thumbnail_id, t.sha256_checksum AS thumbnail_checksum
    FROM persons pp
    JOIN user_accounts u ON u.id = pp.claimed_user_id
      AND EXISTS (SELECT 1 FROM family_memberships photo_place
                  WHERE photo_place.account_id = u.id AND photo_place.person_id = pp.id
                    AND photo_place.family_id = pp.family_id AND photo_place.status = 'ACTIVE')
    JOIN media_assets a ON a.id = pp.avatar_asset_id AND a.uploader_user_id = u.id
    JOIN media_image_jobs j ON j.source_asset_id = a.id AND j.status = 'READY'
    JOIN media_derivatives d ON d.source_asset_id = a.id AND d.kind = 'thumbnail'
         AND d.source_checksum = a.sha256_checksum
    JOIN media_assets t ON t.id = d.asset_id
    WHERE pp.family_id = ${familyExpr} AND pp.claimed_user_id = ${authorExpr}
      AND pp.is_archived = FALSE AND pp.is_claimed = TRUE
      AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
      AND a.bucket = 'private-profiles' AND a.quarantine_status = 'CLEAN'
      AND a.retention_status IN ('ACTIVE','LEGAL_HOLD') AND a.file_name NOT LIKE 'evidence%'
      AND NOT EXISTS (SELECT 1 FROM claim_evidence_attachments c WHERE c.media_asset_id = a.id)
      AND NOT EXISTS (SELECT 1 FROM change_request_evidence_attachments e WHERE e.media_asset_id = a.id)
      AND t.bucket = 'private-derivatives' AND t.mime_type = 'image/webp' AND t.quarantine_status = 'CLEAN'
      AND t.retention_status IN ('ACTIVE','LEGAL_HOLD')
      AND NOT EXISTS (SELECT 1 FROM chat_blocks b
        WHERE (b.blocker_id = ${viewerParam} AND b.blocked_id = u.id) OR (b.blocker_id = u.id AND b.blocked_id = ${viewerParam}))
      AND NOT EXISTS (SELECT 1 FROM hidden_people h WHERE h.family_id = ${familyExpr} AND h.person_id = pp.id)
    LIMIT 1`;
}

/**
 * Relatives' photos. Permission is the privacy engine's answer for the Person's normal profile, decided on
 * every request: nothing about it is stored or cached here.
 */
@Injectable()
export class PersonPhotoService {
  constructor(
    private readonly db: DatabaseService,
    private readonly privacyEngine: PrivacyEngineService,
    private readonly storage: MediaStorageService,
    @Optional() private readonly familyCircles?: FamilyCirclesService,
  ) {}

  /** True only when the full profile the viewer would get for this Person keeps its avatar. */
  canSeePhoto(person: PersonPhotoRow, viewer: ViewerContext | undefined): boolean {
    return canSeePersonPhoto(person, viewer, this.privacyEngine);
  }

  /** photoVersion for each of the given Persons whose photo this viewer may see now. One batch query. */
  async photoVersions(personIds: string[], viewer: ViewerContext | undefined): Promise<Map<string, string>> {
    const rows = await this.allowedRows(personIds, viewer);
    return new Map(rows.map((row) => [row.id, photoVersionOf(row)]));
  }

  /** Puts photoVersion on each summary (in place) the viewer may see a photo for. */
  async addPhotoVersions(summaries: Array<{ id: string; photoVersion?: string }>, viewer: ViewerContext | undefined): Promise<void> {
    const versions = await this.photoVersions(summaries.map((s) => s.id), viewer);
    for (const summary of summaries) {
      const version = versions.get(summary.id);
      if (version) summary.photoVersion = version;
    }
  }

  /** photoVersion of each Person whose photo the signed-in member may see now. */
  personPhotos(personIds: string[], user: AuthenticatedUser): Promise<Map<string, string>> {
    return this.photoVersions(personIds, {
      // The same viewer the photo route builds, so a version is only given for a photo that will open.
      userId: user.id, personId: user.personId, roles: user.roles as Role[], roleAssignments: user.roleAssignments,
      branchId: user.branchIds?.[0], branchIds: user.branchIds ?? [],
      isVerifiedMember: [Role.VERIFIED_MEMBER, Role.SUPER_ADMIN, Role.BRANCH_ADMIN].some((role) => user.roles.includes(role)),
    });
  }

  /**
   * Photos of members (chat partners, message senders, authors) by account id, under the same rule as every
   * other Person photo. An account without a photo this viewer may see is absent from the map.
   */
  async memberPhotos(accountIds: Iterable<string>, user: AuthenticatedUser): Promise<Map<string, MemberPhoto>> {
    const ids = [...new Set(accountIds)].filter((id) => UUID.test(id));
    if (ids.length === 0) return new Map();
    const accounts = (await this.db.query<{ id: string; person_id: string }>(
      `SELECT u.id, ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE u.id = ANY($1::uuid[]) AND ${accountPersonSql('u')} IS NOT NULL`, [ids])).rows;
    const versions = await this.personPhotos(accounts.map((a) => a.person_id), user);
    return new Map(accounts.flatMap((a) => {
      const version = versions.get(a.person_id);
      return version ? [[a.id, { personId: a.person_id, version }] as const] : [];
    }));
  }

  /** "Not allowed", "no photo", "not ready" and "no such person" are the same 404. */
  async open(personId: string, viewer: ViewerContext | undefined): Promise<{ version: string; read: () => Promise<Buffer> }> {
    const [row] = await this.allowedRows([personId], viewer);
    if (!row) throw this.unavailable();
    return {
      version: photoVersionOf(row),
      read: async () => {
        const asset = (await this.db.query('SELECT * FROM media_assets WHERE id = $1', [row.thumbnail_id])).rows[0];
        if (!asset) throw this.unavailable();
        try {
          return await this.storage.read(asset, 5 * 1024 * 1024);
        } catch (error) {
          if (error instanceof NotFoundException) throw this.unavailable();
          throw error;
        }
      },
    };
  }

  /**
   * The photo of a member who invited this account, for the page that asks "is this you?". Sending the
   * invitation is the member's permission; the caller has checked the invitation. Null when there is none.
   */
  async inviterPhoto(personId: string, accountId: string): Promise<Buffer | null> {
    const row = (await this.db.query<PersonPhotoRow>(candidatesSql(), [[personId], accountId])).rows[0];
    if (!row || row.is_minor_protected) return null;
    const asset = (await this.db.query('SELECT * FROM media_assets WHERE id = $1', [row.thumbnail_id])).rows[0];
    return asset ? this.storage.read(asset, 1024 * 1024).catch(() => null) : null;
  }

  private unavailable(): NotFoundException {
    return new NotFoundException('Photo not found');
  }

  private async allowedRows(personIds: string[], viewer: ViewerContext | undefined): Promise<PersonPhotoRow[]> {
    const ids = [...new Set(personIds)].filter((id) => UUID.test(id));
    if (!viewer?.userId || ids.length === 0) return [];
    const rows = (await this.db.query<PersonPhotoRow>(candidatesSql(), [ids, viewer.userId])).rows;
    if (rows.length === 0) return [];
    const context = this.familyCircles ? await this.familyCircles.withCircles(viewer) : viewer;
    // A person of a connected family: the circle the connection gives, and no role of the viewer's own family.
    const across = await connectedPeople(this.db, viewer.userId, rows.map((row) => row.id));
    return rows.filter((row) => {
      const through = across.get(row.id);
      if (selectedFamilySql() && row.family_id !== requestPlace()?.familyId && !through) return false;
      return this.canSeePhoto(row, through ? {
        userId: viewer.userId, personId: viewer.personId ?? viewer.userId, roles: [], isVerifiedMember: true,
        circles: { seen: new Map([[row.id, through.circle]]), immediate: new Set() },
      } : context);
    });
  }
}
