-- SEVERAL-ON: everything saved or written while several families is off must still name its family,
-- or it disappears the moment the switch is turned on (the scoped readers show no family-less notice or group).
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '60s';

-- The one family an account's own record can stand for: its first family while still in it, else its only one.
CREATE FUNCTION account_source_family(account uuid) RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT COALESCE(
    (SELECT m.family_id FROM user_accounts u JOIN family_memberships m
       ON m.account_id=u.id AND m.family_id=u.legacy_family_id AND m.status='ACTIVE' WHERE u.id=account),
    (SELECT (array_agg(m.family_id))[1] FROM family_memberships m
      WHERE m.account_id=account AND m.status='ACTIVE' HAVING count(*)=1))
$$;

-- The family a notice's own record belongs to. NULL when it has none or it cannot be told.
CREATE FUNCTION notice_source_family(kind text, entity text, actor text) RETURNS uuid LANGUAGE plpgsql STABLE AS $$
DECLARE id_ uuid; found_ uuid;
BEGIN
  IF entity IS NULL OR entity !~ '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$' THEN RETURN NULL; END IF;
  id_ := entity::uuid;
  CASE kind
    WHEN 'FAMILY' THEN SELECT id INTO found_ FROM families WHERE id=id_;
    WHEN 'family_code' THEN SELECT p.family_id INTO found_ FROM family_codes c JOIN persons p ON p.id=c.issuer_person_id WHERE c.id=id_;
    WHEN 'FAMILY_BRANCH' THEN SELECT family_id INTO found_ FROM family_branches WHERE id=id_;
    WHEN 'FAMILY_CODE_JOIN' THEN SELECT family_id INTO found_ FROM family_code_join_requests WHERE id=id_;
    WHEN 'DISTANT_RELATIVE_JOIN' THEN SELECT family_id INTO found_ FROM distant_relative_joins WHERE id=id_;
    WHEN 'UNPLACED_MEMBERSHIP' THEN SELECT family_id INTO found_ FROM unplaced_memberships WHERE id=id_;
    WHEN 'RELATIVE_INVITATION' THEN SELECT p.family_id INTO found_ FROM relative_invitations r JOIN persons p ON p.id=r.target_person_id WHERE r.id=id_;
    WHEN 'PERSON_LINK_INVITATION' THEN SELECT p.family_id INTO found_ FROM person_link_invitations r JOIN persons p ON p.id=r.target_person_id WHERE r.id=id_;
    WHEN 'LINK_REQUEST' THEN SELECT p.family_id INTO found_ FROM link_requests r JOIN persons p ON p.id=r.parent_person_id WHERE r.id=id_;
    WHEN 'PERSON' THEN SELECT family_id INTO found_ FROM persons WHERE id=id_;
    WHEN 'community_post' THEN SELECT family_id INTO found_ FROM community_posts WHERE id=id_;
    WHEN 'CLAIM_DISPUTE' THEN SELECT p.family_id INTO found_ FROM claim_disputes d JOIN profile_claims c ON c.id=d.claim_id
      JOIN persons p ON p.id=c.target_person_id WHERE d.id=id_;
    -- A new person has no record yet: the relative, the branch, or the sender says which family.
    WHEN 'CHANGE_REQUEST' THEN SELECT COALESCE(
        (SELECT family_id FROM persons WHERE id=r.target_person_id),
        (SELECT family_id FROM persons WHERE id::text=COALESCE(r.proposed_changes->>'invitedPersonId', r.proposed_changes->>'relativePersonId')),
        (SELECT family_id FROM branches WHERE id::text=COALESCE(r.proposed_changes->>'branchId', r.proposed_changes->'newPerson'->>'branchId')),
        account_source_family(r.requester_user_id))
      INTO found_ FROM genealogy_change_requests r WHERE r.id=id_;
    -- Notices about an account's own safety.
    WHEN 'user_accounts', 'QR_FIRST_EMAIL' THEN
      IF actor ~ '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$' THEN found_ := account_source_family(actor::uuid); END IF;
    ELSE found_ := NULL;
  END CASE;
  RETURN found_;
END $$;

CREATE FUNCTION infer_notice_family() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  -- A connection is between two families: it belongs to neither, whoever acted.
  IF NEW.entity_type='FAMILY_CONNECTION' THEN
    NEW.family_id := NULL;
  ELSIF NEW.family_id IS NULL THEN
    NEW.family_id := notice_source_family(NEW.entity_type, NEW.entity_id, NEW.actor_id);
  END IF;
  RETURN NEW;
END $$;
-- Runs after backfill_notice_source (trigger names are taken in order) and fills what that one cannot.
CREATE TRIGGER notice_source_family_190 BEFORE INSERT ON audit_outbox
  FOR EACH ROW EXECUTE FUNCTION infer_notice_family();

UPDATE audit_outbox SET family_id=notice_source_family(entity_type, entity_id, actor_id)
 WHERE family_id IS NULL AND entity_type<>'FAMILY_CONNECTION'
   AND notice_source_family(entity_type, entity_id, actor_id) IS NOT NULL;
UPDATE notification_inbox n SET family_id=o.family_id FROM audit_outbox o
 WHERE o.id=n.outbox_id AND n.family_id IS NULL AND o.family_id IS NOT NULL;

-- A private group made while the switch is off is its maker's family, as 170 did for the groups before it.
CREATE FUNCTION infer_group_family() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.conversation_type='GROUP' AND NEW.family_id IS NULL AND NEW.event_id IS NULL AND NEW.branch_id IS NULL THEN
    NEW.family_id := account_source_family(NEW.created_by);
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER group_source_family_190 BEFORE INSERT ON chat_conversations
  FOR EACH ROW EXECUTE FUNCTION infer_group_family();
UPDATE chat_conversations SET family_id=account_source_family(created_by)
 WHERE conversation_type='GROUP' AND family_id IS NULL AND family_scope_version IS NULL
   AND account_source_family(created_by) IS NOT NULL;
