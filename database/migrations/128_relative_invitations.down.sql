-- Who invited and confirmed whom is identity evidence; a rollback must not erase it.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM relative_invitations) THEN
    RAISE EXCEPTION 'Retain relative invitation evidence; use a reviewed forward-fix';
  END IF;
  IF EXISTS (SELECT 1 FROM link_requests WHERE kind <> 'parent_child') THEN
    RAISE EXCEPTION 'Retain spouse and sibling link requests; use a reviewed forward-fix';
  END IF;
END $$;
ALTER TABLE link_requests DROP CONSTRAINT IF EXISTS link_requests_kind_relation_check;
ALTER TABLE link_requests DROP CONSTRAINT IF EXISTS link_requests_proposer_relation_check;
ALTER TABLE link_requests ADD CONSTRAINT link_requests_proposer_relation_check CHECK (proposer_relation IN ('PARENT_OF_ME', 'CHILD_OF_ME'));
ALTER TABLE link_requests DROP CONSTRAINT IF EXISTS link_requests_kind_check;
ALTER TABLE link_requests ADD CONSTRAINT link_requests_kind_check CHECK (kind IN ('parent_child'));
DROP TABLE relative_invitations;
