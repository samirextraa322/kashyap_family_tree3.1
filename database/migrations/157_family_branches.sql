-- FAMILIES step 6b (docs/20-Many-Families-Plan.md, "Branches"): family branches that start from an ancestor.
--
-- These are not the rows of `branches`, which keep records and admin roles. A family branch only says who belongs
-- together: everybody below its first ancestor, with their spouses, worked out each time it is asked
-- (database/repositories/branch-wall.ts). So people added later join by themselves. No family has one until its
-- owner makes it, and nothing of `branches` or `persons` changes.
--
-- The previous server version keeps working: these are new tables it never reads. It does not know the wall of a
-- private branch, so going back to it would open private branches: the down files refuse while one exists, and the
-- previous server version must not be started either while one exists.

-- Give up rather than make everybody queue behind a long-running query; the server tries again when it restarts.
SET LOCAL lock_timeout = '10s';

CREATE TABLE family_branches (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_id UUID NOT NULL REFERENCES families(id),
  name_nepali VARCHAR(100),
  name_english VARCHAR(100),
  status VARCHAR(10) NOT NULL DEFAULT 'ACTIVE' CONSTRAINT family_branches_status_check CHECK (status IN ('ACTIVE', 'ARCHIVED', 'JOINED')),
  joined_into UUID REFERENCES family_branches(id),
  is_private BOOLEAN NOT NULL DEFAULT FALSE,
  privacy_changed_at TIMESTAMPTZ,
  version INT NOT NULL DEFAULT 1,
  created_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT family_branches_name_check CHECK (btrim(COALESCE(name_nepali, '')) <> '' OR btrim(COALESCE(name_english, '')) <> ''),
  -- Only a branch in use can be private: putting one away never leaves a wall nobody can take down.
  CONSTRAINT family_branches_private_check CHECK (NOT is_private OR status = 'ACTIVE'),
  CONSTRAINT family_branches_id_family_key UNIQUE (id, family_id)
);
CREATE INDEX family_branches_family ON family_branches (family_id);
CREATE INDEX family_branches_private ON family_branches (family_id) WHERE is_private;

-- Where a branch starts. One row is the first ancestor; others are lines moved or joined in. A person starts at most
-- one. A person is never deleted from under a branch: that would open a private one without anybody saying so.
CREATE TABLE family_branch_roots (
  person_id UUID PRIMARY KEY,
  branch_id UUID NOT NULL,
  family_id UUID NOT NULL,
  is_first BOOLEAN NOT NULL DEFAULT FALSE,
  added_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT family_branch_roots_branch FOREIGN KEY (branch_id, family_id) REFERENCES family_branches(id, family_id) ON DELETE CASCADE,
  CONSTRAINT family_branch_roots_person FOREIGN KEY (person_id, family_id) REFERENCES persons(id, family_id)
);
CREATE INDEX family_branch_roots_branch_idx ON family_branch_roots (branch_id);
CREATE UNIQUE INDEX family_branch_roots_one_first ON family_branch_roots (branch_id) WHERE is_first;

-- An admin counts only while their account is a member of the branch; the row alone opens nothing.
CREATE TABLE family_branch_admins (
  branch_id UUID NOT NULL REFERENCES family_branches(id) ON DELETE CASCADE,
  account_id UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  added_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (branch_id, account_id)
);
CREATE INDEX family_branch_admins_account ON family_branch_admins (account_id);
