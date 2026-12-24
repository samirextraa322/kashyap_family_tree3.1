-- 121: FAMILY-IMPORT-2 — single-batch 2,000-row imports and SAME/DIFFERENT match decisions.
-- Raises staging bounds on genealogy_import_batches and adds genealogy_import_match_decisions
-- beside the append-only evidence table so the previous app version continues to work.

DO $$
DECLARE
  c RECORD;
BEGIN
  FOR c IN
    SELECT conname, pg_get_constraintdef(oid) AS def
      FROM pg_constraint
     WHERE conrelid = 'genealogy_import_batches'::regclass
       AND contype = 'c'
  LOOP
    IF c.def ILIKE '%person_count%' OR c.def ILIKE '%parent_count%' OR c.def ILIKE '%octet_length%' THEN
      EXECUTE format('ALTER TABLE genealogy_import_batches DROP CONSTRAINT %I', c.conname);
    END IF;
  END LOOP;
END $$;

ALTER TABLE genealogy_import_batches
  ADD CONSTRAINT chk_import_person_count CHECK (person_count BETWEEN 1 AND 2000),
  ADD CONSTRAINT chk_import_parent_count CHECK (parent_count BETWEEN 0 AND 4000),
  ADD CONSTRAINT chk_import_payload_size CHECK (payload IS NULL OR octet_length(payload::text) <= 8388608);

CREATE TABLE IF NOT EXISTS genealogy_import_match_decisions (
  batch_id          UUID NOT NULL REFERENCES genealogy_import_batches(id),
  source_id         TEXT NOT NULL,
  decision          TEXT NOT NULL CHECK (decision IN ('SAME', 'DIFFERENT')),
  target_person_id  UUID NULL REFERENCES persons(id),
  decided_by        UUID NOT NULL REFERENCES user_accounts(id),
  decided_at        TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT chk_import_match_decision_target CHECK (
    (decision = 'SAME' AND target_person_id IS NOT NULL)
    OR (decision = 'DIFFERENT' AND target_person_id IS NULL)
  ),
  PRIMARY KEY (batch_id, source_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_import_match_decisions_unique_target
  ON genealogy_import_match_decisions (batch_id, target_person_id)
  WHERE decision = 'SAME';

CREATE INDEX IF NOT EXISTS idx_import_match_decisions_target
  ON genealogy_import_match_decisions (target_person_id)
  WHERE target_person_id IS NOT NULL;
