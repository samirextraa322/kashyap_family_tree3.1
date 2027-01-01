-- Refuse rollback while any account holds active places or claims in more than one family.
DO $$ BEGIN
  -- Serialize the audit and function replacement with in-flight grants. Without
  -- these locks an uncommitted second place could commit after the audit passed.
  LOCK TABLE persons, family_memberships IN SHARE ROW EXCLUSIVE MODE;
  IF EXISTS (SELECT 1 FROM family_memberships WHERE status = 'ACTIVE' GROUP BY account_id HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Cannot roll back while several active family places exist';
  END IF;
  IF EXISTS (SELECT 1 FROM persons WHERE claimed_user_id IS NOT NULL GROUP BY claimed_user_id HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Cannot roll back while several family claims exist';
  END IF;
END $$;

-- Restore migration 166 guard functions exactly.
CREATE OR REPLACE FUNCTION guard_single_family_place() RETURNS trigger LANGUAGE plpgsql AS $$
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

CREATE OR REPLACE FUNCTION guard_single_family_claim() RETURNS trigger LANGUAGE plpgsql AS $$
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
