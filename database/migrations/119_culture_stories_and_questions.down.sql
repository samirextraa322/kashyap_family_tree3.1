-- Refuses to drop anything people wrote after this migration.
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM cultural_pictures)
  OR EXISTS(SELECT 1 FROM cultural_revisions WHERE told_by IS NOT NULL OR relied_on IS NOT NULL)
  OR EXISTS(SELECT 1 FROM cultural_weekly_questions WHERE updated_by IS NOT NULL) THEN
  RAISE EXCEPTION 'Culture story pictures, notes or edited questions exist; export them before rollback';
 END IF;
END $$;
DROP TABLE cultural_weekly_questions;
ALTER TABLE cultural_revisions
 DROP CONSTRAINT cultural_revisions_picture_check,
 DROP CONSTRAINT cultural_revisions_checked_check,
 DROP COLUMN told_by,
 DROP COLUMN relied_on,
 DROP COLUMN picture_asset_id,
 DROP COLUMN picture_description,
 DROP COLUMN picture_credit;
DROP TABLE cultural_pictures;
-- 041's rule again. NOT VALID keeps stories already published by one checker; when there are none,
-- it is validated so the schema is exactly as 041 left it.
ALTER TABLE cultural_revisions ADD CONSTRAINT cultural_revisions_check2
 CHECK(state NOT IN ('APPROVED','PUBLISHED','SUPERSEDED') OR
  (reviewer_id IS NOT NULL AND approved_by IS NOT NULL AND approved_at IS NOT NULL)) NOT VALID;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM cultural_revisions
   WHERE state IN ('APPROVED','PUBLISHED','SUPERSEDED') AND reviewer_id IS NULL) THEN
  ALTER TABLE cultural_revisions VALIDATE CONSTRAINT cultural_revisions_check2;
 END IF;
END $$;
