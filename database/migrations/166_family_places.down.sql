-- Refuse rollback to pointer-only code after any several-place fixture/pilot data.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM family_memberships WHERE status = 'ACTIVE' GROUP BY account_id HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Cannot roll back while several active family places exist';
  END IF;
  IF EXISTS (SELECT 1 FROM persons WHERE claimed_user_id IS NOT NULL GROUP BY claimed_user_id HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Cannot roll back while several family claims exist';
  END IF;
END $$;
DROP TRIGGER family_places_release_guard ON family_memberships;
DROP FUNCTION guard_single_family_place();
DROP VIEW family_place_audit;
-- Safe backfill is retained: it repairs existing contracts and deletes no source data.

DROP TRIGGER family_claims_release_guard ON persons;
DROP FUNCTION guard_single_family_claim();
DROP INDEX persons_claimed_account_family_key;
CREATE UNIQUE INDEX idx_persons_claimed_user_id_unique ON persons(claimed_user_id) WHERE claimed_user_id IS NOT NULL;
DROP INDEX family_places_account_status;
DROP INDEX family_places_family_status_person;
ALTER TABLE family_memberships DROP COLUMN policy_version;
ALTER TABLE family_memberships DROP COLUMN version;
DROP TRIGGER family_places_legacy_pin ON user_accounts;
DROP FUNCTION pin_legacy_family_once();
ALTER TABLE user_accounts DROP COLUMN legacy_family_id;
