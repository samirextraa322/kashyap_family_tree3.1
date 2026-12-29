import { familySqlScopeEnabled, requestPlace } from './request-place';

/** Source authorization precedes ownership, scanner state and signed URL handling.
 * Unreferenced avatars fail closed after replacement; fresh account-owned evidence retains its upload purpose.
 * Explicitly copied photos can have a permitted reference in more than one place.
 * This predicate does not grant media access: the caller still applies ownership/review policy.
 */
export function profileAssetScopeSql(): string {
  const purpose = ' AND media_assets.family_picture_family_id IS NULL';
  if (!familySqlScopeEnabled()) return purpose;
  const place = requestPlace();
  const family = place ? `'${place.familyId}'::uuid` : 'NULL::uuid';
  return purpose + ` AND (left(media_assets.file_name,9)='evidence_'
      OR EXISTS (SELECT 1 FROM persons p WHERE p.avatar_asset_id=media_assets.id)
      OR EXISTS (SELECT 1 FROM claim_evidence_attachments e WHERE e.media_asset_id=media_assets.id)
      OR EXISTS (SELECT 1 FROM change_request_evidence_attachments e WHERE e.media_asset_id=media_assets.id))
    AND (NOT EXISTS (SELECT 1 FROM persons p WHERE p.avatar_asset_id=media_assets.id)
      OR EXISTS (SELECT 1 FROM persons p WHERE p.avatar_asset_id=media_assets.id AND p.family_id=${family}))
    AND (NOT EXISTS (SELECT 1 FROM claim_evidence_attachments e WHERE e.media_asset_id=media_assets.id)
      OR EXISTS (SELECT 1 FROM claim_evidence_attachments e JOIN profile_claims c ON c.id=e.claim_id
        JOIN persons p ON p.id=c.target_person_id WHERE e.media_asset_id=media_assets.id AND p.family_id=${family}))
    AND (NOT EXISTS (SELECT 1 FROM change_request_evidence_attachments e WHERE e.media_asset_id=media_assets.id)
      OR EXISTS (SELECT 1 FROM change_request_evidence_attachments e JOIN genealogy_change_requests c ON c.id=e.change_request_id
        JOIN persons p ON p.id=c.target_person_id WHERE e.media_asset_id=media_assets.id AND p.family_id=${family}))`;
}
