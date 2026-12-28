-- Private request snapshots: no source family/account identifiers are retained.
ALTER TABLE profile_claims ADD COLUMN join_profile JSONB;
ALTER TABLE family_code_join_requests ADD COLUMN join_profile JSONB;
ALTER TABLE relative_invitations ADD COLUMN join_profile JSONB;
-- Pending copies retain their asset independently of later source-photo removal.
CREATE INDEX profile_claims_join_photo_idx ON profile_claims ((join_profile->>'avatar')) WHERE join_profile IS NOT NULL;
CREATE INDEX family_code_join_photo_idx ON family_code_join_requests ((join_profile->>'avatar')) WHERE join_profile IS NOT NULL;
CREATE INDEX relative_invitations_join_photo_idx ON relative_invitations ((join_profile->>'avatar')) WHERE join_profile IS NOT NULL;
CREATE FUNCTION discard_join_profile() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.status NOT IN ('WAITING','PENDING_TIER1','PENDING_TIER2','CORRECTION_REQUESTED','RESUBMITTED','ESCALATED','DISPUTED') THEN
    NEW.join_profile := NULL;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER discard_join_profile BEFORE UPDATE ON profile_claims FOR EACH ROW EXECUTE FUNCTION discard_join_profile();
CREATE TRIGGER discard_join_profile BEFORE UPDATE ON family_code_join_requests FOR EACH ROW EXECUTE FUNCTION discard_join_profile();
CREATE TRIGGER discard_join_profile BEFORE UPDATE ON relative_invitations FOR EACH ROW EXECUTE FUNCTION discard_join_profile();
