-- The reported pairs stay in the queue; only who reported them and the notes are lost.
ALTER TABLE duplicate_candidates
  DROP COLUMN IF EXISTS report_note,
  DROP COLUMN IF EXISTS reported_at,
  DROP COLUMN IF EXISTS reported_by;
