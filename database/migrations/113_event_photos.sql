-- ALBUM-1: photos attached to a calendar event. Originals stay in private-events;
-- only CLEAN READY derivatives (thumbnail/display) are served through the API.
CREATE TABLE calendar_event_photos (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id          UUID NOT NULL REFERENCES calendar_events(id),
  asset_id          UUID NOT NULL UNIQUE REFERENCES media_assets(id),
  uploader_user_id  UUID NOT NULL REFERENCES user_accounts(id),
  client_upload_id  UUID NOT NULL,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  removed_at        TIMESTAMPTZ,
  removed_by        UUID REFERENCES user_accounts(id),
  UNIQUE (uploader_user_id, client_upload_id)
);

CREATE INDEX idx_calendar_event_photos_active
  ON calendar_event_photos(event_id, created_at DESC, id DESC)
  WHERE removed_at IS NULL;
