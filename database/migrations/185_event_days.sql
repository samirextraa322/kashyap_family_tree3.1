-- DAYS-116 (decision 33): one event may hold a list of days or programs, each with its own guests and answers.
-- An event without a list is untouched. An event with one keeps no date, time or place of its own, so that no
-- page can show a reader a day they are not invited to.
ALTER TABLE calendar_events
  ADD COLUMN has_days BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN days_version INTEGER NOT NULL DEFAULT 0,
  -- QUIET (the 13 days after a death) is prepared here and refused by the server for now.
  ADD COLUMN manner VARCHAR(20) NOT NULL DEFAULT 'CELEBRATION' CHECK (manner IN ('CELEBRATION','QUIET'));
ALTER TABLE calendar_events DROP CONSTRAINT chk_calendar_events_date_validity;
ALTER TABLE calendar_events ADD CONSTRAINT chk_calendar_events_date_validity CHECK (
  has_days OR date_bs IS NOT NULL OR starts_at IS NOT NULL OR
  (tithi_year_bs IS NOT NULL AND tithi_month_bs IS NOT NULL AND tithi_paksha IS NOT NULL AND tithi_number IS NOT NULL)
);

CREATE TABLE event_days (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  event_id UUID NOT NULL REFERENCES calendar_events(id) ON DELETE CASCADE,
  position SMALLINT NOT NULL CHECK (position BETWEEN 1 AND 20),
  name_nepali VARCHAR(100),
  name_english VARCHAR(100),
  -- The real day, for order and "past". Worked out from a BS day only for that; never shown.
  day DATE NOT NULL,
  -- The Gregorian day that may be shown and reminded on: as supplied, or an approved BS conversion.
  date_ad DATE,
  date_bs VARCHAR(10),
  start_time TIME,
  place VARCHAR(255),
  note VARCHAR(1000),
  everybody BOOLEAN NOT NULL DEFAULT TRUE,
  version INTEGER NOT NULL DEFAULT 1,
  moved_at TIMESTAMPTZ,
  -- A day left out of the list is cancelled: never listed again, but its guests can still open the event and read
  -- that something changed, where otherwise it would vanish from somebody invited to that day only.
  cancelled_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (name_nepali IS NOT NULL OR name_english IS NOT NULL),
  CHECK (date_ad IS NOT NULL OR date_bs IS NOT NULL)
);
CREATE INDEX idx_event_days_event ON event_days(event_id, day);
CREATE INDEX idx_event_days_day ON event_days(date_ad) WHERE date_ad IS NOT NULL;

-- The chosen guests of a day that is not for everybody, as rows of the event's own guest list.
CREATE TABLE event_day_guests (
  day_id UUID NOT NULL REFERENCES event_days(id) ON DELETE CASCADE,
  invitation_id UUID NOT NULL REFERENCES event_invitations(id) ON DELETE CASCADE,
  PRIMARY KEY (day_id, invitation_id)
);
CREATE INDEX idx_event_day_guests_invitation ON event_day_guests(invitation_id);

CREATE TABLE event_day_answers (
  day_id UUID NOT NULL REFERENCES event_days(id) ON DELETE CASCADE,
  invitation_id UUID NOT NULL REFERENCES event_invitations(id) ON DELETE CASCADE,
  response VARCHAR(20) NOT NULL CHECK (response IN ('GOING','MAYBE','DECLINED')),
  party_size SMALLINT CHECK (party_size BETWEEN 1 AND 20),
  proxy_by UUID REFERENCES user_accounts(id),
  responded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (day_id, invitation_id)
);
CREATE INDEX idx_event_day_answers_invitation ON event_day_answers(invitation_id);

-- One morning reminder per person, event and day of the calendar, however many programs fall on it.
CREATE TABLE event_day_program_reminders (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  event_id UUID NOT NULL REFERENCES calendar_events(id) ON DELETE CASCADE,
  recipient_user_id UUID NOT NULL REFERENCES user_accounts(id),
  local_date DATE NOT NULL,
  outbox_id UUID REFERENCES audit_outbox(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (event_id, recipient_user_id, local_date)
);

-- "Our family's way": names, order and days after the first. No people and no places.
CREATE TABLE event_day_templates (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_id UUID NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  name VARCHAR(100) NOT NULL,
  days JSONB NOT NULL,
  saved_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX idx_event_day_templates_family ON event_day_templates(family_id, created_at);
