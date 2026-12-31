-- Separate from schema_migrations: old releases own that namespace and checksums.
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
CREATE TABLE background_backfill_files (
  name text PRIMARY KEY,
  content_hash text NOT NULL CHECK (length(content_hash) = 64),
  next_statement integer NOT NULL DEFAULT 0 CHECK (next_statement >= 0),
  completed_at timestamptz DEFAULT now()
);
-- Released/disabled writers omit these sources. Preserve the completed backfill
-- invariant while old and new binaries share this database during a roll.
CREATE FUNCTION infer_backfill_notice_source() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE source_id uuid;
BEGIN
  IF NEW.family_id IS NULL AND NEW.entity_id ~ '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$' THEN
    source_id := NEW.entity_id::uuid;
    IF NEW.action='CHAT_MESSAGE_CREATED' THEN
      SELECT c.family_id INTO NEW.family_id FROM chat_messages m JOIN chat_conversations c ON c.id=m.conversation_id WHERE m.id=source_id;
    ELSIF NEW.entity_type='CALENDAR_EVENT' THEN
      SELECT family_id INTO NEW.family_id FROM calendar_events WHERE id=source_id;
    ELSIF NEW.entity_type='BIRTHDAY_OCCURRENCE' THEN
      SELECT p.family_id INTO NEW.family_id FROM birthday_occurrences b JOIN persons p ON p.id=b.person_id WHERE b.id=source_id;
    ELSIF NEW.entity_type='SHRADDHA' THEN
      SELECT p.family_id INTO NEW.family_id FROM shraddha_days d JOIN persons p ON p.id=d.person_id WHERE d.id=source_id;
      IF NEW.family_id IS NULL THEN
        SELECT family_id INTO NEW.family_id FROM persons WHERE id=source_id;
      END IF;
    ELSIF NEW.entity_type='NOTIFICATION_BROADCAST' THEN
      SELECT family_id INTO NEW.family_id FROM notification_broadcasts WHERE id=source_id;
    ELSIF NEW.entity_type='PROFILE_CLAIM' THEN
      SELECT p.family_id INTO NEW.family_id FROM profile_claims c JOIN persons p ON p.id=c.target_person_id WHERE c.id=source_id;
    ELSIF NEW.entity_type IN ('CHANGE_REQUEST','GENEALOGY_CHANGE_REQUEST') THEN
      SELECT p.family_id INTO NEW.family_id FROM genealogy_change_requests r JOIN persons p ON p.id=r.target_person_id WHERE r.id=source_id;
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER backfill_notice_source BEFORE INSERT OR UPDATE OF family_id,entity_type,entity_id,action ON audit_outbox
  FOR EACH ROW EXECUTE FUNCTION infer_backfill_notice_source();
CREATE FUNCTION infer_backfill_inbox_source() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.family_id IS NULL THEN
    SELECT family_id INTO NEW.family_id FROM audit_outbox WHERE id=NEW.outbox_id;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER backfill_inbox_source BEFORE INSERT OR UPDATE OF family_id,outbox_id ON notification_inbox
  FOR EACH ROW EXECUTE FUNCTION infer_backfill_inbox_source();
