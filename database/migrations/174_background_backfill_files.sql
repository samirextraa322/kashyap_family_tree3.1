-- Separate from schema_migrations: old releases own that namespace and checksums.
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
CREATE TABLE background_backfill_files (
  name text PRIMARY KEY,
  content_hash text NOT NULL CHECK (length(content_hash) = 64),
  completed_at timestamptz NOT NULL DEFAULT now()
);
-- Released/disabled writers omit these sources. Preserve the completed backfill
-- invariant while old and new binaries share this database during a roll.
CREATE FUNCTION infer_backfill_notice_source() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE source_id uuid;
BEGIN
  IF NEW.family_id IS NULL AND NEW.entity_id ~ '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$' THEN
    source_id := NEW.entity_id::uuid;
    IF NEW.entity_type='NOTIFICATION_BROADCAST' THEN
      SELECT family_id INTO NEW.family_id FROM notification_broadcasts WHERE id=source_id;
    ELSIF NEW.entity_type='PROFILE_CLAIM' THEN
      SELECT p.family_id INTO NEW.family_id FROM profile_claims c JOIN persons p ON p.id=c.target_person_id WHERE c.id=source_id;
    ELSIF NEW.entity_type IN ('CHANGE_REQUEST','GENEALOGY_CHANGE_REQUEST') THEN
      SELECT p.family_id INTO NEW.family_id FROM genealogy_change_requests r JOIN persons p ON p.id=r.target_person_id WHERE r.id=source_id;
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER backfill_notice_source BEFORE INSERT OR UPDATE OF family_id,entity_type,entity_id ON audit_outbox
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
