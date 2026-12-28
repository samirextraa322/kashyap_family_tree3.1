-- Additive metadata; user_accounts.person_id remains the legacy person pointer.
ALTER TABLE user_accounts ADD COLUMN legacy_family_id UUID REFERENCES families(id);
ALTER TABLE family_memberships ADD COLUMN version INTEGER NOT NULL DEFAULT 1 CHECK (version > 0);
ALTER TABLE family_memberships ADD COLUMN policy_version INTEGER NOT NULL DEFAULT 1 CHECK (policy_version > 0);
CREATE INDEX family_places_account_status ON family_memberships(account_id, status, family_id);
CREATE INDEX family_places_family_status_person ON family_memberships(family_id, status, person_id);
-- One claim per account within a family; the release guard below still forbids a second family.
DROP INDEX idx_persons_claimed_user_id_unique;
CREATE UNIQUE INDEX persons_claimed_account_family_key ON persons(claimed_user_id, family_id)
  WHERE claimed_user_id IS NOT NULL;
-- R2: additive, reviewable audit. Never retire a place because it differs from the legacy pin.
CREATE VIEW family_place_audit AS
SELECT u.id AS account_id, u.person_id, 'LEGACY_CONFLICT'::text AS issue
FROM user_accounts u JOIN persons p ON p.id = u.person_id
WHERE u.deleted_at IS NULL AND (
  (p.claimed_user_id IS NOT NULL AND p.claimed_user_id <> u.id)
  OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = u.id
    AND m.family_id = p.family_id AND (m.status <> 'ACTIVE' OR m.person_id IS DISTINCT FROM p.id))
  OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.person_id = p.id AND m.account_id <> u.id)
  OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = u.id AND m.status = 'ACTIVE' AND m.family_id <> p.family_id))
UNION ALL
SELECT m.account_id, m.person_id, 'PLACE_CLAIM_CONFLICT'::text
FROM family_memberships m JOIN persons p ON p.id = m.person_id
WHERE m.status = 'ACTIVE' AND (NOT p.is_claimed OR p.claimed_user_id IS DISTINCT FROM m.account_id);

-- Conflicting data must be reviewed; no identifiers or personal data in the error.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM family_place_audit WHERE issue = 'LEGACY_CONFLICT') THEN
    RAISE EXCEPTION 'Family place audit needs review before backfill';
  END IF;
END $$;
INSERT INTO family_memberships (account_id, family_id, person_id, role)
SELECT u.id, p.family_id, p.id,
  CASE WHEN p.family_id <> '00000000-0000-4000-8000-000000000001' THEN 'MEMBER'
       WHEN EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role='SUPER_ADMIN') THEN 'OWNER'
       WHEN EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role='CENTRAL_ADMIN') THEN 'ADMIN'
       ELSE 'MEMBER' END FROM user_accounts u JOIN persons p ON p.id = u.person_id
WHERE u.deleted_at IS NULL AND NOT EXISTS (
  SELECT 1 FROM family_memberships m WHERE m.account_id = u.id AND m.family_id = p.family_id);
UPDATE user_accounts u SET legacy_family_id = p.family_id FROM persons p
WHERE p.id = u.person_id AND u.deleted_at IS NULL;
-- Do not overwrite another claim. Only an unambiguous legacy pin may repair a missing claim.
UPDATE persons p SET claimed_user_id = u.id, is_claimed = TRUE
FROM user_accounts u WHERE u.person_id = p.id AND u.deleted_at IS NULL
  AND (p.claimed_user_id IS NULL OR p.claimed_user_id = u.id);

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM family_place_audit) THEN
    RAISE EXCEPTION 'Family place audit needs review before backfill';
  END IF;
END $$;

-- Staging foundation only. The application cannot create a second active place yet.
-- Disposable fixtures may explicitly SET LOCAL kft.several_family_fixture = 'on'.
CREATE FUNCTION guard_single_family_place() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND (NEW.person_id, NEW.role, NEW.status) IS DISTINCT FROM (OLD.person_id, OLD.role, OLD.status) THEN
    NEW.version := OLD.version + 1;
  END IF;
  IF NEW.status = 'ACTIVE' AND NEW.person_id IS NOT NULL
     AND current_setting('kft.several_family_fixture', true) IS DISTINCT FROM 'on'
     AND (TG_OP = 'INSERT' OR (NEW.account_id, NEW.family_id, NEW.person_id, NEW.status)
       IS DISTINCT FROM (OLD.account_id, OLD.family_id, OLD.person_id, OLD.status)) THEN
    PERFORM 1 FROM user_accounts WHERE id = NEW.account_id FOR UPDATE;
    IF EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = NEW.account_id AND m.id <> NEW.id
      AND m.status = 'ACTIVE' AND m.person_id IS NOT NULL AND m.family_id <> NEW.family_id) THEN
      RAISE EXCEPTION 'Several family places are not released' USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER family_places_release_guard BEFORE INSERT OR UPDATE ON family_memberships
FOR EACH ROW EXECUTE FUNCTION guard_single_family_place();

CREATE FUNCTION guard_single_family_claim() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.claimed_user_id IS NOT NULL
     AND current_setting('kft.several_family_fixture', true) IS DISTINCT FROM 'on'
     AND (TG_OP = 'INSERT' OR (NEW.claimed_user_id, NEW.family_id)
       IS DISTINCT FROM (OLD.claimed_user_id, OLD.family_id)) THEN
    PERFORM 1 FROM user_accounts WHERE id = NEW.claimed_user_id FOR UPDATE;
    -- Keep the previous global single-claim rule across families. Membership rows can be
    -- unplaced or awaiting the same transaction's join/unlink/merge cleanup.
    IF EXISTS (SELECT 1 FROM persons p WHERE p.claimed_user_id = NEW.claimed_user_id AND p.id <> NEW.id AND p.family_id <> NEW.family_id) THEN
      RAISE EXCEPTION 'Several family places are not released' USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER family_claims_release_guard BEFORE INSERT OR UPDATE OF claimed_user_id, family_id ON persons
FOR EACH ROW EXECUTE FUNCTION guard_single_family_claim();

-- Old binaries continue writing person_id. Pin the first place once; switching/ending never repins it.
CREATE FUNCTION pin_legacy_family_once() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.legacy_family_id IS NOT NULL THEN
    NEW.legacy_family_id := OLD.legacy_family_id;
  ELSIF NEW.legacy_family_id IS NULL AND NEW.person_id IS NOT NULL THEN
    SELECT family_id INTO NEW.legacy_family_id FROM persons WHERE id = NEW.person_id;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER family_places_legacy_pin BEFORE INSERT OR UPDATE ON user_accounts
FOR EACH ROW EXECUTE FUNCTION pin_legacy_family_once();
