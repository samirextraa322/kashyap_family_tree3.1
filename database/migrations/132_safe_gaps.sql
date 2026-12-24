-- SAFE-GAPS (132): schema updates for items 3, 4 and 5.
-- 3: end a newcomer's active family-code search when refused (nullable; previous app ignores it).
ALTER TABLE family_code_uses
  ADD COLUMN IF NOT EXISTS ended_at TIMESTAMPTZ;

-- 4: allow re-importing the exact same file after a batch is ROLLED_BACK, while keeping the undone
--    batch unchanged in history. The new API serializes concurrent staging per (dataset_key, source_hash)
--    with pg_advisory_xact_lock.
--    Note: the old API's stage() used ON CONFLICT (dataset_key, source_hash), so deploy the new API
--    alongside this migration before staging new imports.
DO $$
DECLARE c record;
BEGIN
  FOR c IN
    SELECT con.conname
      FROM pg_constraint con
     WHERE con.conrelid = 'genealogy_import_batches'::regclass
       AND con.contype = 'u'
       AND (
         SELECT array_agg(att.attname::text ORDER BY att.attnum)
           FROM unnest(con.conkey) AS k(attnum)
           JOIN pg_attribute att ON att.attrelid = con.conrelid AND att.attnum = k.attnum
       ) = ARRAY['dataset_key', 'source_hash']::text[]
  LOOP
    EXECUTE format('ALTER TABLE genealogy_import_batches DROP CONSTRAINT %I', c.conname);
  END LOOP;
END $$;

CREATE INDEX IF NOT EXISTS idx_genealogy_import_batches_dataset_hash
  ON genealogy_import_batches (dataset_key, source_hash);

-- 5: allow clearing uploader identity on preserved published culture story pictures when the uploader
--    deletes their account (nullable; previous app inserts non-null and reads stories without uploader).
ALTER TABLE media_assets
  ALTER COLUMN uploader_user_id DROP NOT NULL;

ALTER TABLE cultural_pictures
  ALTER COLUMN uploaded_by DROP NOT NULL;
