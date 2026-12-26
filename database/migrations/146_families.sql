-- FAMILIES step 1 (docs/20-Many-Families-Plan.md): each branch and each person belongs to one family, and an
-- account can be a member of several. Everything of today goes into the first family. Nothing reads this to decide
-- what somebody may see yet.
--
-- The previous server version keeps working: it never names a family, so the column defaults put what it writes in
-- the first family. A constant default is kept in the catalogue, so no row is rewritten and no trigger fires.
--
-- The database itself refuses a branch, parent or spouse in another family, with foreign keys on (id, family_id)
-- and no trigger. The keys also hold for updates and for two people writing at once: a new link locks the key of
-- both persons, and changing a person's family needs that same lock.

-- Give up rather than make everybody queue behind a long-running query; the server tries again when it restarts.
SET LOCAL lock_timeout = '10s';

CREATE TABLE families (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  name_nepali VARCHAR(200),
  name_english VARCHAR(200),
  created_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE' CONSTRAINT families_status_check CHECK (status IN ('ACTIVE', 'CLOSED')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT families_name_check CHECK (btrim(COALESCE(name_nepali, '')) <> '' OR btrim(COALESCE(name_english, '')) <> '')
);

-- The same id on every server; FIRST_FAMILY_ID in services/api/src/database/repositories/families.ts.
INSERT INTO families (id, name_nepali, name_english)
VALUES ('00000000-0000-4000-8000-000000000001', 'कश्यप अधिकारी परिवार', 'Kashyap Adhikari family');

ALTER TABLE branches
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001' REFERENCES families(id),
  ADD CONSTRAINT branches_id_family_key UNIQUE (id, family_id);

-- The branch key is not checked for a person without a branch, who still has a family of their own.
ALTER TABLE persons
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001' REFERENCES families(id),
  ADD CONSTRAINT persons_id_family_key UNIQUE (id, family_id),
  ADD CONSTRAINT persons_branch_same_family FOREIGN KEY (branch_id, family_id) REFERENCES branches(id, family_id);

ALTER TABLE parent_links
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001',
  ADD CONSTRAINT parent_links_parent_same_family FOREIGN KEY (parent_id, family_id) REFERENCES persons(id, family_id),
  ADD CONSTRAINT parent_links_child_same_family FOREIGN KEY (child_id, family_id) REFERENCES persons(id, family_id);

ALTER TABLE spouse_links
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001',
  ADD CONSTRAINT spouse_links_person_same_family FOREIGN KEY (person_id, family_id) REFERENCES persons(id, family_id),
  ADD CONSTRAINT spouse_links_spouse_same_family FOREIGN KEY (spouse_id, family_id) REFERENCES persons(id, family_id);

-- person_id is the account's own record in that family. It stays empty for a member without one.
CREATE TABLE family_memberships (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  account_id UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  family_id UUID NOT NULL REFERENCES families(id),
  role VARCHAR(20) NOT NULL DEFAULT 'MEMBER' CONSTRAINT family_memberships_role_check CHECK (role IN ('OWNER', 'ADMIN', 'MEMBER')),
  person_id UUID,
  status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE' CONSTRAINT family_memberships_status_check CHECK (status IN ('ACTIVE', 'ENDED')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ended_at TIMESTAMPTZ,
  CONSTRAINT family_memberships_account_family_key UNIQUE (account_id, family_id),
  CONSTRAINT family_memberships_person_same_family FOREIGN KEY (person_id, family_id)
    REFERENCES persons(id, family_id) ON DELETE SET NULL (person_id),
  -- An ended membership keeps no person and no power.
  CONSTRAINT family_memberships_ended_check CHECK (
    (status = 'ACTIVE' AND ended_at IS NULL) OR (status = 'ENDED' AND ended_at IS NOT NULL AND person_id IS NULL AND role = 'MEMBER'))
);
CREATE UNIQUE INDEX family_memberships_person_key ON family_memberships (person_id) WHERE person_id IS NOT NULL;
CREATE INDEX family_memberships_family ON family_memberships (family_id, status);

-- Written down only: user_roles still decides what everybody may do. Super Admin and Central Admin reach the whole
-- family today. A Branch Admin reaches one branch, so ADMIN of the family would be more than they have.
INSERT INTO family_memberships (account_id, family_id, person_id, role)
SELECT u.id, p.family_id, p.id,
       CASE WHEN EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role = 'SUPER_ADMIN') THEN 'OWNER'
            WHEN EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role = 'CENTRAL_ADMIN') THEN 'ADMIN'
            ELSE 'MEMBER' END
  FROM user_accounts u JOIN persons p ON p.id = u.person_id
 WHERE u.deleted_at IS NULL;
