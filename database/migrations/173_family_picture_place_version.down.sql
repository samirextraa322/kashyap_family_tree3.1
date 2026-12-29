SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
-- One timed statement bounds all metadata work, not just each individual DDL.
DO $schema$ BEGIN
  EXECUTE $ddl$
-- Do not turn dedicated retained private bytes into ordinary profile media on rollback.
DO $$ BEGIN
  IF EXISTS(SELECT 1 FROM media_assets WHERE family_picture_family_id IS NOT NULL AND retention_status<>'PURGED') THEN
    RAISE EXCEPTION 'Purge dedicated family pictures before rolling back migration 173';
  END IF;
END $$;
DROP TRIGGER family_picture_purpose ON user_accounts;
DROP TRIGGER family_picture_purpose ON persons;
DROP TRIGGER family_picture_purpose ON claim_evidence_attachments;
DROP TRIGGER family_picture_purpose ON change_request_evidence_attachments;
DROP TRIGGER family_picture_purpose ON profile_claims;
DROP TRIGGER family_picture_purpose ON family_code_join_requests;
DROP TRIGGER family_picture_purpose ON relative_invitations;
DROP FUNCTION protect_family_picture_reference();
ALTER TABLE media_assets DROP COLUMN family_picture_family_id;
ALTER TABLE families DROP COLUMN picture_asset_id;
$ddl$;
END $schema$;
