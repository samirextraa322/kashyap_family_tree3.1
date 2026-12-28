-- Additive provenance. Old binaries may keep writing NULL; enabled readers quarantine ambiguous groups.
ALTER TABLE chat_conversations ADD COLUMN family_id UUID REFERENCES families(id);
ALTER TABLE chat_conversations ADD COLUMN family_scope_version SMALLINT;
UPDATE chat_conversations c SET family_id=e.family_id FROM calendar_events e WHERE e.id=c.event_id;
UPDATE chat_conversations c SET family_id=b.family_id FROM branches b WHERE b.id=c.branch_id AND c.family_id IS NULL;
UPDATE chat_conversations c SET family_id=u.family_id
FROM unplaced_memberships u WHERE c.direct_key LIKE 'unplaced:' || u.id::text || ':%';
UPDATE chat_conversations c SET family_id=j.family_id
FROM family_code_join_requests j WHERE c.direct_key LIKE 'fcjoin:' || j.id::text || ':%';
-- Historical private groups get a family only when all participants unambiguously share exactly one.
WITH candidates AS (
  SELECT c.id, f.id AS family_id FROM chat_conversations c CROSS JOIN families f
   WHERE c.conversation_type='GROUP' AND c.family_id IS NULL
     AND EXISTS (SELECT 1 FROM chat_participants p WHERE p.conversation_id=c.id)
     AND NOT EXISTS (SELECT 1 FROM chat_participants p WHERE p.conversation_id=c.id AND NOT EXISTS (
       SELECT 1 FROM family_memberships m WHERE m.account_id=p.user_id AND m.family_id=f.id AND m.status='ACTIVE'))),
 unambiguous AS (SELECT id,(array_agg(family_id))[1] AS family_id FROM candidates GROUP BY id HAVING count(*)=1)
UPDATE chat_conversations c SET family_id=u.family_id FROM unambiguous u WHERE c.id=u.id;
CREATE INDEX chat_conversations_family_idx ON chat_conversations(family_id,updated_at DESC,id);
ALTER TABLE chat_conversations ADD CONSTRAINT chat_family_scope_valid CHECK
  (family_scope_version IS NULL OR (family_scope_version=1 AND
   ((conversation_type='DIRECT' AND direct_key NOT LIKE 'unplaced:%' AND direct_key NOT LIKE 'fcjoin:%' AND family_id IS NULL)
    OR family_id IS NOT NULL)));
CREATE FUNCTION preserve_chat_family_source() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.family_scope_version IS NOT NULL AND
     (NEW.family_id IS DISTINCT FROM OLD.family_id OR NEW.family_scope_version IS DISTINCT FROM OLD.family_scope_version) THEN
    RAISE EXCEPTION 'Chat source is immutable' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER chat_family_source_immutable BEFORE UPDATE ON chat_conversations
  FOR EACH ROW EXECUTE FUNCTION preserve_chat_family_source();

ALTER TABLE audit_outbox ADD COLUMN family_id UUID REFERENCES families(id);
UPDATE audit_outbox o SET family_id=e.family_id FROM calendar_events e
 WHERE o.entity_type='CALENDAR_EVENT' AND o.entity_id=e.id::text;
UPDATE audit_outbox o SET family_id=p.family_id FROM birthday_occurrences b JOIN persons p ON p.id=b.person_id
 WHERE o.entity_type='BIRTHDAY_OCCURRENCE' AND o.entity_id=b.id::text;
UPDATE audit_outbox o SET family_id=p.family_id FROM shraddha_notice_recipients r JOIN persons p ON p.id=r.person_id
 WHERE o.id=r.outbox_id;
UPDATE audit_outbox o SET family_id=c.family_id FROM chat_messages m JOIN chat_conversations c ON c.id=m.conversation_id
 WHERE o.action='CHAT_MESSAGE_CREATED' AND o.entity_id=m.id::text;
CREATE INDEX audit_outbox_family_idx ON audit_outbox(family_id,id);

-- Provenance for old-version branch/event/waiting-room writers; no new authorization while disabled.
CREATE FUNCTION infer_chat_family_source() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE source UUID;
BEGIN
  IF NEW.event_id IS NOT NULL THEN
    SELECT family_id INTO source FROM calendar_events WHERE id=NEW.event_id;
  ELSIF NEW.branch_id IS NOT NULL THEN
    SELECT family_id INTO source FROM branches WHERE id=NEW.branch_id;
  ELSIF NEW.direct_key LIKE 'unplaced:%' THEN
    SELECT family_id INTO source FROM unplaced_memberships WHERE NEW.direct_key LIKE 'unplaced:' || id::text || ':%';
  ELSIF NEW.direct_key LIKE 'fcjoin:%' THEN
    SELECT family_id INTO source FROM family_code_join_requests WHERE NEW.direct_key LIKE 'fcjoin:' || id::text || ':%';
  END IF;
  IF NEW.family_id IS NOT NULL AND source IS NOT NULL AND NEW.family_id<>source THEN
    RAISE EXCEPTION 'Chat source mismatch' USING ERRCODE='23514';
  END IF;
  NEW.family_id := COALESCE(source,NEW.family_id);
  RETURN NEW;
END $$;
CREATE TRIGGER chat_family_source_infer BEFORE INSERT ON chat_conversations
 FOR EACH ROW EXECUTE FUNCTION infer_chat_family_source();

ALTER TABLE notification_inbox ADD COLUMN family_id UUID REFERENCES families(id);
UPDATE notification_inbox n SET family_id=o.family_id FROM audit_outbox o WHERE o.id=n.outbox_id;
CREATE INDEX notification_inbox_family_idx ON notification_inbox(recipient_user_id,family_id,created_at DESC);

-- Scope-safe overload; the old single-argument rule is unchanged for disabled binaries.
CREATE FUNCTION calendar_recurrence_current(rule_id uuid, source_family uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT EXISTS(SELECT 1 FROM calendar_recurrence_rules r
 JOIN calendar_events s ON s.id=r.source_event_id
 JOIN user_accounts owner ON owner.id=r.owner_id
 JOIN user_accounts reviewer ON reviewer.id=r.reviewer_id
 JOIN family_memberships owner_place ON owner_place.account_id=owner.id AND owner_place.family_id=source_family AND owner_place.status='ACTIVE'
 JOIN family_memberships reviewer_place ON reviewer_place.account_id=reviewer.id AND reviewer_place.family_id=source_family AND reviewer_place.status='ACTIVE'
 WHERE r.id=rule_id AND r.state='APPROVED' AND s.family_id=source_family AND owner.id<>reviewer.id
 AND s.version=r.source_version AND s.lifecycle_state='ACTIVE' AND s.host_user_id=r.owner_id
 AND s.recurrence_rule_id IS NULL AND s.event_type IN ('GENERAL_EVENT','COMMUNITY_MEETING')
 AND to_char(s.starts_at AT TIME ZONE 'Asia/Kathmandu','YYYY-MM-DD')=r.source_date
 AND s.starts_at IS NOT NULL AND s.provenance->>'source'='ORGANIZER_SUPPLIED_AD'
 AND owner.is_active AND owner.is_phone_verified AND NOT owner.is_suspended AND owner.deleted_at IS NULL
 AND reviewer.is_active AND reviewer.is_phone_verified AND NOT reviewer.is_suspended AND reviewer.deleted_at IS NULL
 AND EXISTS(SELECT 1 FROM user_roles ur WHERE ur.user_id=owner.id AND ur.role NOT IN ('GUEST','REGISTERED_USER'))
 AND (reviewer_place.role IN ('OWNER','ADMIN') OR (source_family='00000000-0000-4000-8000-000000000001'::uuid AND EXISTS(SELECT 1 FROM user_roles ur WHERE ur.user_id=reviewer.id AND ur.role='SUPER_ADMIN')))
 AND (owner_place.person_id IS NULL OR reviewer_place.person_id IS NULL OR (owner_place.person_id<>reviewer_place.person_id
 AND NOT EXISTS(SELECT 1 FROM parent_links pl WHERE
 (pl.parent_id=owner_place.person_id AND pl.child_id=reviewer_place.person_id) OR (pl.parent_id=reviewer_place.person_id AND pl.child_id=owner_place.person_id))
 AND NOT EXISTS(SELECT 1 FROM spouse_links sl WHERE
 (sl.person_id=owner_place.person_id AND sl.spouse_id=reviewer_place.person_id) OR (sl.person_id=reviewer_place.person_id AND sl.spouse_id=owner_place.person_id)))))
$$;

