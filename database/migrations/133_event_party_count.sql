-- RELATED #3: optional household headcount for events ("Ask how many are coming").
-- Both changes are backwards-compatible: existing events default to FALSE and
-- existing RSVPs keep NULL.

ALTER TABLE calendar_events
  ADD COLUMN IF NOT EXISTS ask_party_size BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE event_invitations
  ADD COLUMN IF NOT EXISTS party_size SMALLINT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'chk_event_invitations_party_size'
  ) THEN
    ALTER TABLE event_invitations
      ADD CONSTRAINT chk_event_invitations_party_size
      CHECK (party_size IS NULL OR (party_size >= 1 AND party_size <= 20));
  END IF;
END $$;
