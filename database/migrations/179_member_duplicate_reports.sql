-- LEFT-70: a member may say that two records could be the same person. The pair waits in the duplicates
-- queue an administrator already reads; these columns only keep who said so and their short note.
ALTER TABLE duplicate_candidates
  ADD COLUMN IF NOT EXISTS reported_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS reported_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS report_note VARCHAR(300);
