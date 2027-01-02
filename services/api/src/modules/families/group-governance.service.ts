import { BadRequestException, Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { FamilyGroupDto, FamilyGroupsDto } from '@kashyap/contracts';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { ProfileService } from '../profile';
import { DatabaseService } from '../../database/database.service';
import { closeFamilies, familiesInGroups, familyRoots, groupKey, groupOfKey } from '../../database/repositories/family-groups';
import { JoinNotice, tellFamilies, TREE_LOCK_SQL } from '../../database/repositories/family-joins';
import { FAMILY_NAME_LENGTH, plainName } from './families.service';
import { assertAdult, familyNames, JoinClock, PlaceRole, refusal, roleIn } from './join-common';

interface Proposal {
  id: string;
  group_id: string;
  proposal_kind: 'NAME' | 'PICTURE';
  proposed_name_nepali: string | null;
  proposed_name_english: string | null;
  proposed_picture_asset_id: string | null;
  base_group_version: number;
  proposed_by_family_id: string;
  proposed_by: string | null;
  approved_by: string | null;
  status: string;
  created_at: Date;
}

/**
 * The shared name and picture of a big family (decision 31b): an owner of one family proposes, an owner of another
 * family, with another account, agrees. No owner can do it alone. Nothing here gives power over another family.
 */
@Injectable()
export class FamilyGroupsService {
  constructor(private readonly db: DatabaseService, private readonly clock: JoinClock, private readonly profile: ProfileService) {}

  /** An owner of a family inside may put a picture forward; it is shown to nobody until it is proposed. */
  async uploadPicture(accountId: string, groupId: string, body: unknown): Promise<{ pictureAssetId: string }> {
    allowedFields(body, ['familyId', 'mimeType', 'dataBase64']);
    const input = body as Record<string, unknown>;
    const familyId = uuid(input.familyId, 'familyId').toLowerCase();
    const group = uuid(groupId, 'group').toLowerCase();
    if (typeof input.mimeType !== 'string' || typeof input.dataBase64 !== 'string') throw new BadRequestException('Image data required');
    return this.profile.uploadGroupPicture(accountId, group, input.mimeType, input.dataBase64, async (tx) => {
      await tx.query(TREE_LOCK_SQL);
      await this.ownerIn(tx, accountId, familyId, group);
    });
  }

  /**
   * The picture in use, for anybody of the big family; a proposed one, for the owners who decide about it.
   * Anything else is not found.
   */
  async readPicture(accountId: string, groupId: string, familyIdValue: unknown, assetId: unknown, variant: string) {
    const familyId = uuid(familyIdValue, 'familyId').toLowerCase();
    const group = uuid(groupId, 'group').toLowerCase();
    if (assetId === undefined) throw refusal('GROUP_NOT_FOUND');
    const picture = uuid(assetId, 'picture').toLowerCase();
    return this.db.transaction(async (tx) => {
      const role = await roleIn(tx, accountId, familyId);
      if ((await familyRoots(tx, [familyId])).get(familyId) !== groupKey(group)) throw refusal('GROUP_NOT_FOUND');
      const asset = (await tx.query(
        `SELECT a.* FROM media_assets a JOIN family_groups g ON g.id = a.family_group_picture_group_id
          WHERE g.id = $1 AND g.status = 'ACTIVE' AND a.id = $2 AND a.bucket = 'private-family-pictures' AND a.is_private
            AND a.quarantine_status = 'CLEAN' AND a.retention_status IN ('ACTIVE', 'LEGAL_HOLD')
            AND (g.picture_asset_id = a.id OR ($3::boolean AND EXISTS (SELECT 1 FROM family_group_change_proposals p
                  WHERE p.group_id = g.id AND p.status = 'PENDING' AND p.proposed_picture_asset_id = a.id)))
          FOR SHARE OF a`, [group, picture, role === 'OWNER'])).rows[0];
      if (!asset) throw refusal('GROUP_PICTURE_NOT_AVAILABLE');
      return this.profile.readPicture(asset, variant);
    });
  }

  async mine(accountId: string, familyIdValue: unknown): Promise<FamilyGroupsDto> {
    const familyId = uuid(familyIdValue, 'familyId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const role = await roleIn(tx, accountId, familyId);
      const group = groupOfKey((await familyRoots(tx, [familyId])).get(familyId)!);
      return { groups: group ? [await this.dto(tx, accountId, familyId, role, group)] : [] };
    });
  }

  async propose(accountId: string, groupId: string, body: unknown): Promise<FamilyGroupDto> {
    allowedFields(body, ['familyId', 'kind', 'nameNepali', 'nameEnglish', 'pictureAssetId']);
    const input = body as Record<string, unknown>;
    const familyId = uuid(input.familyId, 'familyId').toLowerCase();
    const group = uuid(groupId, 'group').toLowerCase();
    const kind = input.kind;
    if (kind !== 'NAME' && kind !== 'PICTURE') throw new BadRequestException('kind must be NAME or PICTURE');
    const nameNepali = kind === 'NAME' ? plainName(input.nameNepali, 'nameNepali', FAMILY_NAME_LENGTH) : null;
    const nameEnglish = kind === 'NAME' ? plainName(input.nameEnglish, 'nameEnglish', FAMILY_NAME_LENGTH) : null;
    if (kind === 'NAME' && !nameNepali && !nameEnglish) throw refusal('GROUP_NAME_INVALID');
    const picture = kind === 'PICTURE' ? uuid(input.pictureAssetId, 'pictureAssetId').toLowerCase() : null;
    return this.change(async (tx) => {
      const { families, version } = await this.ownerIn(tx, accountId, familyId, group);
      if (picture && !(await this.usablePicture(tx, group, picture))) throw refusal('GROUP_PICTURE_NOT_AVAILABLE');
      const now = this.clock.now();
      await tx.query(
        "UPDATE family_group_change_proposals SET status = 'SUPERSEDED', decided_at = $3 WHERE group_id = $1 AND proposal_kind = $2 AND status = 'PENDING'",
        [group, kind, now]);
      const id = (await tx.query<{ id: string }>(
        `INSERT INTO family_group_change_proposals (group_id, proposal_kind, proposed_name_nepali, proposed_name_english, proposed_picture_asset_id,
           base_group_version, proposed_by_family_id, proposed_by, created_at) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9) RETURNING id`,
        [group, kind, nameNepali, nameEnglish, picture, version, familyId, accountId, now])).rows[0].id;
      await tellFamilies(tx, accountId, this.notices('FAMILY_GROUP_PROPOSAL_MADE', id, families.filter((f) => f !== familyId), 'PENDING'));
      return this.dto(tx, accountId, familyId, 'OWNER', group);
    });
  }

  async decide(accountId: string, groupId: string, proposalId: string, body: unknown, approve: boolean): Promise<FamilyGroupDto> {
    allowedFields(body, ['familyId']);
    const familyId = uuid((body as { familyId?: unknown }).familyId, 'familyId').toLowerCase();
    const group = uuid(groupId, 'group').toLowerCase();
    const id = uuid(proposalId, 'proposal');
    const result = await this.change(async (tx): Promise<FamilyGroupDto | 'OUTDATED'> => {
      const { families, version } = await this.ownerIn(tx, accountId, familyId, group);
      const proposal = (await tx.query<Proposal>(
        'SELECT * FROM family_group_change_proposals WHERE id = $1 AND group_id = $2 FOR UPDATE', [id, group])).rows[0];
      if (!proposal) throw refusal('GROUP_PROPOSAL_NOT_FOUND');
      // Pressed twice.
      if (approve && proposal.status === 'APPLIED' && proposal.approved_by === accountId) return this.dto(tx, accountId, familyId, 'OWNER', group);
      if (!approve && proposal.status === 'REJECTED') return this.dto(tx, accountId, familyId, 'OWNER', group);
      if (proposal.status !== 'PENDING') throw refusal('GROUP_PROPOSAL_NOT_FOUND');
      const now = this.clock.now();
      if (approve) {
        if (familyId === proposal.proposed_by_family_id || accountId === proposal.proposed_by) throw refusal('GROUP_PROPOSAL_NEEDS_OTHER_BRANCH');
        const proposerStands = families.includes(proposal.proposed_by_family_id) && (await tx.query(
          `SELECT 1 FROM family_memberships m JOIN user_accounts u ON u.id = m.account_id
            WHERE m.account_id = $1 AND m.family_id = $2 AND m.status = 'ACTIVE' AND m.role = 'OWNER'
              AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL FOR SHARE OF m`,
          [proposal.proposed_by, proposal.proposed_by_family_id])).rows.length > 0;
        const pictureStands = proposal.proposal_kind !== 'PICTURE' || await this.usablePicture(tx, group, proposal.proposed_picture_asset_id!);
        if (!proposerStands || !pictureStands || proposal.base_group_version !== version) {
          await tx.query("UPDATE family_group_change_proposals SET status = 'SUPERSEDED', decided_at = $2 WHERE id = $1", [id, now]);
          return 'OUTDATED';
        }
        await tx.query(
          "UPDATE family_group_change_proposals SET status = 'APPLIED', approved_by_family_id = $2, approved_by = $3, decided_at = $4 WHERE id = $1",
          [id, familyId, accountId, now]);
        const replaced = proposal.proposal_kind === 'PICTURE'
          ? (await tx.query<{ picture: string | null }>('SELECT picture_asset_id AS picture FROM family_groups WHERE id = $1', [group])).rows[0].picture : null;
        await tx.query(
          proposal.proposal_kind === 'NAME'
            ? 'UPDATE family_groups SET name_nepali = $2, name_english = $3, version = version + 1, updated_at = $4 WHERE id = $1'
            : 'UPDATE family_groups SET picture_asset_id = $2, version = version + 1, updated_at = $3 WHERE id = $1',
          proposal.proposal_kind === 'NAME'
            ? [group, proposal.proposed_name_nepali, proposal.proposed_name_english, now]
            : [group, proposal.proposed_picture_asset_id, now]);
        if (replaced && replaced !== proposal.proposed_picture_asset_id) await this.profile.retirePicture(tx, replaced);
        // What was proposed against the old name or picture has to be asked again.
        await tx.query("UPDATE family_group_change_proposals SET status = 'SUPERSEDED', decided_at = $2 WHERE group_id = $1 AND status = 'PENDING'", [group, now]);
      } else {
        await tx.query("UPDATE family_group_change_proposals SET status = 'REJECTED', decided_at = $2 WHERE id = $1", [id, now]);
      }
      await tellFamilies(tx, accountId, this.notices('FAMILY_GROUP_PROPOSAL_DECIDED', id, families.filter((f) => f !== familyId), approve ? 'APPLIED' : 'REJECTED'));
      return this.dto(tx, accountId, familyId, 'OWNER', group);
    });
    if (result === 'OUTDATED') throw refusal('GROUP_PROPOSAL_OUTDATED');
    return result;
  }

  private notices(action: string, proposalId: string, families: string[], status: string): JoinNotice[] {
    return families.map((familyId) => ({ action, entityType: 'FAMILY_GROUP_PROPOSAL', entityId: proposalId, familyId, ownersOnly: true, status }));
  }

  /** The caller owns a family that is inside this big family, which is not itself inside a bigger one. */
  private async ownerIn(tx: PoolClient, accountId: string, familyId: string, groupId: string): Promise<{ families: string[]; version: number }> {
    const role = await roleIn(tx, accountId, familyId);
    if ((await familyRoots(tx, [familyId])).get(familyId) !== groupKey(groupId)) throw refusal('GROUP_NOT_FOUND');
    if (role !== 'OWNER') throw refusal('JOIN_OWNER_REQUIRED');
    await assertAdult(tx, accountId);
    const version = (await tx.query<{ version: number }>('SELECT version FROM family_groups WHERE id = $1 FOR UPDATE', [groupId])).rows[0].version;
    return { families: (await familiesInGroups(tx, [groupId])).get(groupId)!, version };
  }

  private async usablePicture(tx: PoolClient, groupId: string, assetId: string): Promise<boolean> {
    return (await tx.query(
      `SELECT 1 FROM media_assets WHERE id = $1 AND family_group_picture_group_id = $2 AND quarantine_status = 'CLEAN'
          AND retention_status <> 'PURGED' FOR SHARE`, [assetId, groupId])).rows.length > 0;
  }

  private async dto(tx: PoolClient, accountId: string, familyId: string, role: PlaceRole, groupId: string): Promise<FamilyGroupDto> {
    const group = (await tx.query<{ ne: string | null; en: string | null; picture: string | null; version: number }>(
      'SELECT name_nepali AS ne, name_english AS en, picture_asset_id AS picture, version FROM family_groups WHERE id = $1', [groupId])).rows[0];
    const families = (await familiesInGroups(tx, [groupId])).get(groupId)!;
    const names = await familyNames(tx, families);
    const close = await closeFamilies(tx, familyId, families);
    const proposals = (await tx.query<Proposal>(
      "SELECT * FROM family_group_change_proposals WHERE group_id = $1 AND status = 'PENDING' ORDER BY created_at, id", [groupId])).rows;
    const owner = role === 'OWNER';
    return {
      groupId, nameNepali: group.ne, nameEnglish: group.en, pictureAssetId: group.picture, version: group.version,
      families: families.map((f) => ({ ...names.get(f)!, closeness: f === familyId ? 'OWN' : close.has(f) ? 'CLOSE' : 'FAR' })),
      proposals: proposals.map((p) => ({
        proposalId: p.id, kind: p.proposal_kind, nameNepali: p.proposed_name_nepali, nameEnglish: p.proposed_name_english,
        pictureAssetId: p.proposed_picture_asset_id, proposedByFamilyId: p.proposed_by_family_id, createdAt: p.created_at.toISOString(),
        canApprove: owner && familyId !== p.proposed_by_family_id && accountId !== p.proposed_by,
        canReject: owner,
      })),
      canPropose: owner,
    };
  }

  private change<T>(run: (tx: PoolClient) => Promise<T>): Promise<T> {
    return this.db.transaction(async (tx) => {
      await tx.query(TREE_LOCK_SQL);
      return run(tx);
    });
  }
}
