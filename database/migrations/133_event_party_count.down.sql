ALTER TABLE event_invitations
  DROP CONSTRAINT IF EXISTS chk_event_invitations_party_size;

ALTER TABLE event_invitations
  DROP COLUMN IF EXISTS party_size;

ALTER TABLE calendar_events
  DROP COLUMN IF EXISTS ask_party_size;
