-- PLAY-READY: reporting for calendar events and event photos.
-- Community posts, comments, chat messages (including photos and voice notes),
-- and profile link disputes already have their own tables.
-- Adding a new table leaves previous app versions unaffected.

CREATE TABLE content_reports (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_type       TEXT NOT NULL CHECK (target_type IN ('EVENT', 'EVENT_PHOTO')),
  target_id         UUID NOT NULL,
  event_id          UUID NOT NULL REFERENCES calendar_events(id) ON DELETE CASCADE,
  reporter_user_id  UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  reason            TEXT NOT NULL CHECK (char_length(reason) BETWEEN 5 AND 1000),
  status            TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'DISMISSED', 'ACTIONED')),
  reviewed_by       UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  reviewed_at       TIMESTAMPTZ,
  review_notes      TEXT,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT chk_content_reports_review_pair
    CHECK ((status = 'OPEN') = (reviewed_at IS NULL))
);

CREATE UNIQUE INDEX idx_content_reports_open_once
  ON content_reports (target_type, target_id, reporter_user_id)
  WHERE status = 'OPEN' AND reporter_user_id IS NOT NULL;

CREATE INDEX idx_content_reports_status_created
  ON content_reports (status, created_at DESC);

CREATE INDEX idx_content_reports_event
  ON content_reports (event_id);
