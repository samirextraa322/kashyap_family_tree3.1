-- Revert SAFE-GAPS (132). Refuses to drop data if cleared story pictures or duplicate batch keys exist.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM media_assets WHERE uploader_user_id IS NULL)
     OR EXISTS (SELECT 1 FROM cultural_pictures WHERE uploaded_by IS NULL) THEN
    RAISE EXCEPTION 'Cannot restore NOT NULL on uploader columns while cleared story pictures exist';
  END IF;
  IF EXISTS (
    SELECT 1 FROM genealogy_import_batches
     GROUP BY dataset_key, source_hash
    HAVING count(*) > 1
  ) THEN
    RAISE EXCEPTION 'Cannot restore UNIQUE(dataset_key, source_hash) while re-imported batch rows exist';
  END IF;
END $$;

ALTER TABLE cultural_pictures
  ALTER COLUMN uploaded_by SET NOT NULL;

ALTER TABLE media_assets
  ALTER COLUMN uploader_user_id SET NOT NULL;

DROP INDEX IF EXISTS idx_genealogy_import_batches_dataset_hash;

ALTER TABLE genealogy_import_batches
  ADD CONSTRAINT genealogy_import_batches_dataset_key_source_hash_key UNIQUE (dataset_key, source_hash);

ALTER TABLE family_code_uses
  DROP COLUMN IF EXISTS ended_at;
