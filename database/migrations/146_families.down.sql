-- Rollback for 146_families.sql. People, branches, links and accounts written since stay as they are; only the
-- family of each and the memberships are lost. Going up again puts them back from user_accounts and user_roles.
-- With a second family there is nothing to go back to: without the column its people would stand in the first
-- family's tree. So this refuses then, and somebody has to decide about that family first.
SET LOCAL lock_timeout = '10s';

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM families WHERE id <> '00000000-0000-4000-8000-000000000001') THEN
    RAISE EXCEPTION 'Cannot roll back 146: more than one family exists';
  END IF;
END $$;

DROP TABLE family_memberships;
ALTER TABLE spouse_links DROP COLUMN family_id;
ALTER TABLE parent_links DROP COLUMN family_id;
ALTER TABLE persons DROP CONSTRAINT persons_branch_same_family, DROP CONSTRAINT persons_id_family_key, DROP COLUMN family_id;
ALTER TABLE branches DROP CONSTRAINT branches_id_family_key, DROP COLUMN family_id;
DROP TABLE families;
