-- OUR-ROOTS: short texts a family writes about itself (kuldevta, original village, pravar, customs, surname).
-- They are ordinary culture documents with the same two-person check, but each belongs to one branch or one gotra.
-- A checked family text has its own state, never 'PUBLISHED'. Everything that serves stories to everybody, also in
-- the previous server version, asks for 'PUBLISHED', so a family text cannot reach another family by accident.
ALTER TABLE cultural_documents
 ADD COLUMN family_topic VARCHAR(20),
 ADD COLUMN family_branch_id UUID REFERENCES branches(id),
 ADD COLUMN family_gotra VARCHAR(100),
 ADD CONSTRAINT cultural_documents_family_check CHECK(
  (family_topic IS NULL AND family_branch_id IS NULL AND family_gotra IS NULL) OR
  (family_topic IS NOT NULL AND family_topic IN ('KULDEVTA','VILLAGE','PRAVAR','CUSTOMS','SURNAME')
   AND (family_branch_id IS NULL) <> (family_gotra IS NULL)));
CREATE INDEX cultural_family_branch ON cultural_documents(family_branch_id, family_topic) WHERE family_branch_id IS NOT NULL;
CREATE INDEX cultural_family_gotra ON cultural_documents(family_gotra, family_topic) WHERE family_gotra IS NOT NULL;

DO $$ DECLARE c record; BEGIN
 FOR c IN SELECT conname FROM pg_constraint WHERE conrelid='cultural_revisions'::regclass AND contype='c'
   AND pg_get_constraintdef(oid) LIKE '%''DRAFT''%' LOOP
  EXECUTE format('ALTER TABLE cultural_revisions DROP CONSTRAINT %I', c.conname);
 END LOOP;
END $$;
ALTER TABLE cultural_revisions
 ADD CONSTRAINT cultural_revisions_state_check
  CHECK(state IN ('DRAFT','REVIEW','APPROVED','PUBLISHED','ARCHIVED','SUPERSEDED','FAMILY_PUBLISHED')),
 -- The family categories start with FAMILY_. They can never be published to everybody, nor a story to a family.
 ADD CONSTRAINT cultural_revisions_family_check
  CHECK((state<>'PUBLISHED' OR category NOT LIKE 'FAMILY\_%') AND (state<>'FAMILY_PUBLISHED' OR category LIKE 'FAMILY\_%')),
 ADD CONSTRAINT cultural_revisions_family_checked_check
  CHECK(state<>'FAMILY_PUBLISHED' OR (approved_by IS NOT NULL AND approved_at IS NOT NULL AND published_at IS NOT NULL));
CREATE UNIQUE INDEX cultural_one_family_published_revision ON cultural_revisions(document_id) WHERE state='FAMILY_PUBLISHED';

-- Which topic of the page an elder's answer to this question belongs under. Empty for an ordinary question.
ALTER TABLE cultural_weekly_questions
 ADD COLUMN topic VARCHAR(20) CHECK(topic IN ('KULDEVTA','VILLAGE','PRAVAR','CUSTOMS','SURNAME'));
