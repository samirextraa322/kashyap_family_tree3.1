-- Copy at activation, under the same account lock used by photo edits/deletion.
-- This migration deliberately copies nothing while the feature remains disabled.
ALTER TABLE user_accounts ADD COLUMN family_photo_initialized BOOLEAN NOT NULL DEFAULT FALSE;
CREATE FUNCTION initialize_family_photo(account UUID) RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE owner user_accounts%ROWTYPE;
BEGIN
  SELECT * INTO owner FROM user_accounts WHERE id = account FOR UPDATE;
  IF NOT FOUND OR owner.family_photo_initialized THEN RETURN FALSE; END IF;
  IF owner.is_active AND NOT owner.is_suspended AND owner.deleted_at IS NULL THEN
    UPDATE persons p SET avatar_asset_id = a.id
      FROM media_assets a, family_memberships m
      WHERE m.account_id = owner.id AND m.status = 'ACTIVE' AND m.person_id = p.id
        AND m.family_id = p.family_id AND p.family_id = owner.legacy_family_id
        AND p.claimed_user_id = owner.id AND p.is_claimed AND NOT p.is_archived
        AND p.avatar_asset_id IS NULL AND a.id = owner.avatar_asset_id
        AND a.uploader_user_id = owner.id AND a.bucket = 'private-profiles'
        AND a.quarantine_status = 'CLEAN' AND a.retention_status IN ('ACTIVE','LEGAL_HOLD')
        AND a.file_name NOT LIKE 'evidence%'
        AND NOT EXISTS (SELECT 1 FROM claim_evidence_attachments e WHERE e.media_asset_id = a.id)
        AND NOT EXISTS (SELECT 1 FROM change_request_evidence_attachments e WHERE e.media_asset_id = a.id);
  END IF;
  UPDATE user_accounts SET family_photo_initialized = TRUE WHERE id = account;
  RETURN TRUE;
END $$;
