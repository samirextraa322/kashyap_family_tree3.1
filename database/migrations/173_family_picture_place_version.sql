SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
-- One timed statement bounds all metadata work, not just each individual DDL.
DO $schema$ BEGIN
  EXECUTE $ddl$
-- Additive family-picture storage; switches remain unchanged.
ALTER TABLE families ADD COLUMN picture_asset_id UUID;
ALTER TABLE families ADD CONSTRAINT families_picture_asset_id_fkey FOREIGN KEY (picture_asset_id) REFERENCES media_assets(id) NOT VALID;
-- Purpose survives removal: profile endpoints must never expose a family picture.
ALTER TABLE media_assets ADD COLUMN family_picture_family_id UUID;
ALTER TABLE media_assets ADD CONSTRAINT media_assets_family_picture_family_id_fkey FOREIGN KEY (family_picture_family_id) REFERENCES families(id) NOT VALID;
-- Index build/constraint validation: database/backfills/173_family_picture_indexes.sql (autocommit).
-- Dedicated family media must not be repurposed as a personal photo or evidence,
-- even by an older API instance which knows nothing about this new purpose.
CREATE FUNCTION protect_family_picture_reference() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE row_value jsonb := to_jsonb(NEW);
BEGIN
  IF EXISTS (SELECT 1 FROM media_assets a WHERE a.family_picture_family_id IS NOT NULL
    AND a.id::text IN (row_value->>'avatar_asset_id',row_value->>'media_asset_id',row_value->'join_profile'->>'avatar')) THEN
    RAISE EXCEPTION 'Dedicated family picture cannot be reused' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER family_picture_purpose BEFORE INSERT OR UPDATE OF avatar_asset_id ON user_accounts FOR EACH ROW EXECUTE FUNCTION protect_family_picture_reference();
CREATE TRIGGER family_picture_purpose BEFORE INSERT OR UPDATE OF avatar_asset_id ON persons FOR EACH ROW EXECUTE FUNCTION protect_family_picture_reference();
CREATE TRIGGER family_picture_purpose BEFORE INSERT OR UPDATE OF media_asset_id ON claim_evidence_attachments FOR EACH ROW EXECUTE FUNCTION protect_family_picture_reference();
CREATE TRIGGER family_picture_purpose BEFORE INSERT OR UPDATE OF media_asset_id ON change_request_evidence_attachments FOR EACH ROW EXECUTE FUNCTION protect_family_picture_reference();
CREATE TRIGGER family_picture_purpose BEFORE INSERT OR UPDATE OF join_profile ON profile_claims FOR EACH ROW EXECUTE FUNCTION protect_family_picture_reference();
CREATE TRIGGER family_picture_purpose BEFORE INSERT OR UPDATE OF join_profile ON family_code_join_requests FOR EACH ROW EXECUTE FUNCTION protect_family_picture_reference();
CREATE TRIGGER family_picture_purpose BEFORE INSERT OR UPDATE OF join_profile ON relative_invitations FOR EACH ROW EXECUTE FUNCTION protect_family_picture_reference();
$ddl$;
END $schema$;
