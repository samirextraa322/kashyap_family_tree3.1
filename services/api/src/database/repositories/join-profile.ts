import { BadRequestException, ConflictException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { familySqlScopeEnabled } from '../../common/family/request-place';
import { allowedFields, uuid } from '../../common/validation/request-fields';

type RequestTable = 'profile_claims' | 'family_code_join_requests' | 'relative_invitations';
interface Name { language: string; first_name: string; last_name: string | null; full_name: string; is_primary: boolean }
interface Snapshot { names?: Name[]; avatar?: string | null }
const unavailable = () => new ConflictException({ errorCode: 'JOIN_PROFILE_UNAVAILABLE', message: 'Choose your name and photo again.' });
const cleanPhoto = `a.family_picture_family_id IS NULL AND a.bucket='private-profiles' AND a.quarantine_status='CLEAN'
  AND a.retention_status IN ('ACTIVE','LEGAL_HOLD') AND a.file_name NOT LIKE 'evidence%'
  AND NOT EXISTS (SELECT 1 FROM claim_evidence_attachments e WHERE e.media_asset_id=a.id)
  AND NOT EXISTS (SELECT 1 FROM change_request_evidence_attachments e WHERE e.media_asset_id=a.id)`;

/** Caller locks the account first. Copy exactly once; persist no source-family identifier. */
export async function captureJoinProfile(tx: PoolClient, accountId: string, choice: unknown): Promise<Snapshot | null> {
  if (!familySqlScopeEnabled() || choice === undefined) return null;
  allowedFields(choice, ['copyFromFamilyId', 'fullName', 'nameLanguage', 'photoAssetId']);
  const input = choice as Record<string, unknown>;
  if (input.copyFromFamilyId !== undefined) {
    if (Object.keys(input).length !== 1) throw new BadRequestException('Choose a copy or new details');
    const source = uuid(input.copyFromFamilyId, 'copyFromFamilyId');
    await tx.query('SELECT initialize_family_photo($1)', [accountId]);
    const person = (await tx.query<{ id: string; avatar_asset_id: string | null }>(
      `SELECT p.id,p.avatar_asset_id FROM family_memberships m JOIN persons p ON p.id=m.person_id AND p.family_id=m.family_id
       WHERE m.account_id=$1 AND m.family_id=$2 AND m.status='ACTIVE' AND p.claimed_user_id=$1 AND p.is_claimed AND NOT p.is_archived
       FOR UPDATE OF m,p`, [accountId, source])).rows[0];
    if (!person) throw unavailable();
    const names = (await tx.query<Name>('SELECT language,first_name,last_name,full_name,is_primary FROM person_names WHERE person_id=$1 ORDER BY language,id', [person.id])).rows;
    const photo = person.avatar_asset_id ? (await tx.query<{ id: string }>(`SELECT a.id FROM media_assets a WHERE a.id=$1 AND ${cleanPhoto} FOR SHARE`, [person.avatar_asset_id])).rows[0]?.id : null;
    return { names, avatar: photo ?? null };
  }
  const snapshot: Snapshot = {};
  if (input.fullName !== undefined) {
    if (typeof input.fullName !== 'string' || !input.fullName.trim() || input.fullName.trim().length > 200 || !['en','ne'].includes(String(input.nameLanguage))) throw new BadRequestException('Enter a name and its language');
    const full = input.fullName.trim(), [first, ...last] = full.split(/\s+/);
    snapshot.names = [{ language: String(input.nameLanguage), first_name: first, last_name: last.join(' '), full_name: full, is_primary: true }];
  } else if (input.nameLanguage !== undefined) throw new BadRequestException('Enter a name');
  if (input.photoAssetId !== undefined) {
    snapshot.avatar = input.photoAssetId === null ? null : uuid(input.photoAssetId, 'photoAssetId');
    if (snapshot.avatar && !(await tx.query(`SELECT a.id FROM media_assets a WHERE a.id=$1 AND a.uploader_user_id=$2 AND ${cleanPhoto} FOR SHARE`, [snapshot.avatar, accountId])).rows.length) throw unavailable();
  }
  if (!Object.keys(snapshot).length) throw new BadRequestException('Choose a name or photo');
  return snapshot;
}

export async function saveJoinProfile(tx: PoolClient, table: RequestTable, id: string, account: string, choice: unknown): Promise<void> {
  const snapshot = await captureJoinProfile(tx, account, choice);
  if (snapshot) await tx.query(`UPDATE ${table} SET join_profile=$2 WHERE id=$1`, [id, snapshot]);
}

export async function applyJoinProfile(tx: PoolClient, person: string, snapshot: Snapshot | null): Promise<void> {
  if (!familySqlScopeEnabled() || !snapshot) return;
  if (snapshot.names) {
    await tx.query('DELETE FROM person_names WHERE person_id=$1', [person]);
    await tx.query('UPDATE persons SET version=version+1,updated_at=NOW() WHERE id=$1', [person]);
    for (const n of snapshot.names) await tx.query('INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,$2,$3,$4,$5,$6)', [person,n.language,n.first_name,n.last_name,n.full_name,n.is_primary]);
  }
  if (snapshot.avatar !== undefined) {
    // Removal/quarantine while waiting never brings an old asset back.
    const photo = snapshot.avatar ? (await tx.query<{ id: string }>(`SELECT a.id FROM media_assets a WHERE a.id=$1 AND ${cleanPhoto} FOR SHARE`, [snapshot.avatar])).rows[0]?.id : null;
    await tx.query('UPDATE persons SET avatar_asset_id=$2,version=version+1,updated_at=NOW() WHERE id=$1', [person,photo ?? null]);
  }
}

export async function applyRequestJoinProfile(tx: PoolClient, table: RequestTable, id: string, person: string): Promise<void> {
  if (!familySqlScopeEnabled()) return;
  const snapshot = (await tx.query<{ join_profile: Snapshot | null }>(`SELECT join_profile FROM ${table} WHERE id=$1 FOR UPDATE`, [id])).rows[0]?.join_profile;
  await applyJoinProfile(tx, person, snapshot ?? null);
}
