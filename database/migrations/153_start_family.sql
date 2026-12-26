-- FAMILIES step 5 (docs/20-Many-Families-Plan.md): anybody can start a family, and it has its own admins.
--
-- The previous server version keeps working: it names none of the new columns, and a constant default is kept in
-- the catalogue, so no row is rewritten.

-- Give up rather than make everybody queue behind a long-running query; the server tries again when it restarts.
SET LOCAL lock_timeout = '10s';

ALTER TABLE families
  ADD COLUMN origin_place VARCHAR(120),
  -- The app's own id for one "start my family", so that two taps make one family.
  ADD COLUMN client_request_id UUID;
CREATE UNIQUE INDEX families_start_request_key ON families (created_by, client_request_id) WHERE client_request_id IS NOT NULL;

-- A BRANCH_ADMIN row written because the account is owner or admin of that branch's family. It is kept in step
-- with family_memberships (families.ts) and is no app-wide authority.
ALTER TABLE user_roles ADD COLUMN family_grant BOOLEAN NOT NULL DEFAULT FALSE;

-- One owner in each family. The first family's owners are the app-wide Super Admins, as before.
CREATE UNIQUE INDEX family_memberships_one_owner_key ON family_memberships (family_id)
  WHERE role = 'OWNER' AND status = 'ACTIVE' AND family_id <> '00000000-0000-4000-8000-000000000001';
