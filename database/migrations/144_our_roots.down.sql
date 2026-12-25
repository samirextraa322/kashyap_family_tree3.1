-- Refuses to drop words a family wrote.
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM cultural_documents WHERE family_topic IS NOT NULL)
  OR EXISTS(SELECT 1 FROM cultural_revisions WHERE state='FAMILY_PUBLISHED') THEN
  RAISE EXCEPTION 'Family texts exist; export them before rollback';
 END IF;
END $$;
ALTER TABLE cultural_weekly_questions DROP COLUMN topic;
DROP INDEX cultural_one_family_published_revision;
ALTER TABLE cultural_revisions
 DROP CONSTRAINT cultural_revisions_family_checked_check,
 DROP CONSTRAINT cultural_revisions_family_check,
 DROP CONSTRAINT cultural_revisions_state_check,
 ADD CONSTRAINT cultural_revisions_state_check
  CHECK(state IN ('DRAFT','REVIEW','APPROVED','PUBLISHED','ARCHIVED','SUPERSEDED'));
DROP INDEX cultural_family_gotra;
DROP INDEX cultural_family_branch;
ALTER TABLE cultural_documents
 DROP CONSTRAINT cultural_documents_family_check,
 DROP COLUMN family_gotra,
 DROP COLUMN family_branch_id,
 DROP COLUMN family_topic;
