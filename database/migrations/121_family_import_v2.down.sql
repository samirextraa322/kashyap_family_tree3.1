-- 121 down: revert FAMILY-IMPORT-2 schema changes safely.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM genealogy_import_batches
     WHERE person_count > 200 OR parent_count > 400 OR (payload IS NOT NULL AND octet_length(payload::text) > 1048576)
  ) THEN
    RAISE EXCEPTION 'Cannot downgrade genealogy_import_batches limits while larger batches exist';
  END IF;
END $$;

DROP TABLE IF EXISTS genealogy_import_match_decisions;

ALTER TABLE genealogy_import_batches
  DROP CONSTRAINT IF EXISTS chk_import_person_count,
  DROP CONSTRAINT IF EXISTS chk_import_parent_count,
  DROP CONSTRAINT IF EXISTS chk_import_payload_size;

ALTER TABLE genealogy_import_batches
  ADD CONSTRAINT genealogy_import_batches_person_count_check CHECK (person_count BETWEEN 1 AND 200),
  ADD CONSTRAINT genealogy_import_batches_parent_count_check CHECK (parent_count BETWEEN 0 AND 400),
  ADD CONSTRAINT genealogy_import_batches_payload_check CHECK (octet_length(payload::text) <= 1048576);
