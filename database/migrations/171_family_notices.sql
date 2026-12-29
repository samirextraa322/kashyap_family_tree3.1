SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
-- One timed statement bounds all metadata work, not just each individual DDL.
DO $schema$ BEGIN
  EXECUTE $ddl$
-- Metadata only: no historical scans or index build while the schema lock is held.
ALTER TABLE notification_follows ADD COLUMN family_id UUID;
ALTER TABLE notification_follows ADD CONSTRAINT notification_follows_family_id_fkey
  FOREIGN KEY (family_id) REFERENCES families(id) NOT VALID;
-- Version 57 and disabled writers omit family_id. Derive it for them too, including retries.
CREATE FUNCTION infer_follow_family_source() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE source UUID;
BEGIN
  IF NEW.person_id IS NOT NULL THEN
    SELECT family_id INTO source FROM persons WHERE id=NEW.person_id;
  ELSIF NEW.branch_id IS NOT NULL THEN
    SELECT family_id INTO source FROM branches WHERE id=NEW.branch_id;
  END IF;
  IF NEW.family_id IS NOT NULL AND source IS NOT NULL AND NEW.family_id<>source THEN
    RAISE EXCEPTION 'Follow source mismatch' USING ERRCODE='23514';
  END IF;
  NEW.family_id := COALESCE(source,NEW.family_id);
  RETURN NEW;
END $$;
CREATE TRIGGER notification_follows_source BEFORE INSERT OR UPDATE ON notification_follows
  FOR EACH ROW EXECUTE FUNCTION infer_follow_family_source();
-- Run database/backfills/171_family_notices.sql separately, repeatedly until all UPDATE counts are zero.
$ddl$;
END $schema$;
