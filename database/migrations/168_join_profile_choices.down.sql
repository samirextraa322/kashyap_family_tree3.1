-- Refuse to throw away a waiting person's choice during rollback.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM profile_claims WHERE join_profile IS NOT NULL)
    OR EXISTS (SELECT 1 FROM family_code_join_requests WHERE join_profile IS NOT NULL)
    OR EXISTS (SELECT 1 FROM relative_invitations WHERE join_profile IS NOT NULL) THEN
    RAISE EXCEPTION 'Pending join profile choices must be resolved before rollback';
  END IF;
END $$;
DROP TRIGGER discard_join_profile ON profile_claims;
DROP TRIGGER discard_join_profile ON family_code_join_requests;
DROP TRIGGER discard_join_profile ON relative_invitations;
DROP FUNCTION discard_join_profile();
ALTER TABLE profile_claims DROP COLUMN join_profile;
ALTER TABLE family_code_join_requests DROP COLUMN join_profile;
ALTER TABLE relative_invitations DROP COLUMN join_profile;
