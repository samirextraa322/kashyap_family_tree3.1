-- SHRADDHA: a family remembers a relative every year, on the day a relative types in.
-- The app never works out or suggests a shraddha date. Only new tables and one more inbox category,
-- so the previous server and app versions keep working.

-- "Remember every year": off until a relative switches it on, per person.
CREATE TABLE shraddha_people (
  person_id  UUID PRIMARY KEY REFERENCES persons(id) ON DELETE CASCADE,
  remember   BOOLEAN NOT NULL,
  updated_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- One day per person and BS year, as typed. date_ad is the civil day the relative picked (for timing);
-- date_bs is kept only when the relative picked in the Nepali calendar.
CREATE TABLE shraddha_days (
  id         UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  person_id  UUID NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  year_bs    INTEGER NOT NULL CHECK (year_bs BETWEEN 2000 AND 2090),
  calendar   VARCHAR(2) NOT NULL CHECK (calendar IN ('BS','AD')),
  date_ad    DATE NOT NULL,
  date_bs    VARCHAR(10),
  at_time    VARCHAR(5) CHECK (at_time ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
  place      VARCHAR(200),
  note       VARCHAR(500),
  audience   VARCHAR(10) NOT NULL DEFAULT 'RELATIVES' CHECK (audience IN ('CLOSE','RELATIVES','LINE')),
  entered_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  updated_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  version    INTEGER NOT NULL DEFAULT 1,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_shraddha_person_year UNIQUE (person_id, year_bs),
  CONSTRAINT chk_shraddha_bs CHECK ((calendar = 'BS') = (date_bs IS NOT NULL))
);
CREATE INDEX idx_shraddha_days_date ON shraddha_days (date_ad);

CREATE TABLE shraddha_replies (
  day_id     UUID NOT NULL REFERENCES shraddha_days(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  response   VARCHAR(8) NOT NULL CHECK (response IN ('GOING','MAYBE','DECLINED')),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (day_id, user_id)
);

-- "Each once": one row per reminder of one day (marker = its date) or per correction (marker = version).
CREATE TABLE shraddha_reminders (
  day_id     UUID NOT NULL REFERENCES shraddha_days(id) ON DELETE CASCADE,
  kind       VARCHAR(8) NOT NULL CHECK (kind IN ('WEEK','DAY','CHANGED')),
  marker     VARCHAR(16) NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (day_id, kind, marker)
);

-- Who was asked for next year's day: one relative at a time, at most three.
CREATE TABLE shraddha_asks (
  person_id UUID NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  year_bs   INTEGER NOT NULL,
  step      INTEGER NOT NULL CHECK (step BETWEEN 1 AND 3),
  user_id   UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  asked_at  TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (person_id, year_bs, step),
  CONSTRAINT uq_shraddha_asked_once UNIQUE (person_id, year_bs, user_id)
);

-- The roster of each notice. Delivery and the inbox recheck it at the last moment.
CREATE TABLE shraddha_notice_recipients (
  outbox_id UUID NOT NULL REFERENCES audit_outbox(id),
  user_id   UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  person_id UUID NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  day_id    UUID REFERENCES shraddha_days(id) ON DELETE CASCADE,
  kind      VARCHAR(8) NOT NULL CHECK (kind IN ('WEEK','DAY','CHANGED','ASK')),
  marker    VARCHAR(16) NOT NULL,
  PRIMARY KEY (outbox_id, user_id),
  CONSTRAINT chk_shraddha_notice_day CHECK ((kind = 'ASK') = (day_id IS NULL))
);
CREATE INDEX idx_shraddha_notice_day ON shraddha_notice_recipients (day_id);

-- A redacted person keeps no remembrance.
CREATE FUNCTION persons_redaction_removes_shraddha() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  DELETE FROM shraddha_people WHERE person_id = NEW.id;
  DELETE FROM shraddha_days WHERE person_id = NEW.id;
  DELETE FROM shraddha_asks WHERE person_id = NEW.id;
  DELETE FROM shraddha_notice_recipients WHERE person_id = NEW.id;
  RETURN NULL;
END $$;
CREATE TRIGGER trg_persons_redaction_removes_shraddha AFTER UPDATE OF privacy_redacted_at ON persons
  FOR EACH ROW WHEN (NEW.privacy_redacted_at IS NOT NULL AND OLD.privacy_redacted_at IS NULL)
  EXECUTE FUNCTION persons_redaction_removes_shraddha();

ALTER TABLE notification_inbox DROP CONSTRAINT notification_inbox_category_check;
ALTER TABLE notification_inbox ADD CONSTRAINT notification_inbox_category_check
  CHECK (category IN ('WORKFLOW','CHAT','EVENT','BROADCAST','BIRTHDAY','REMEMBRANCE'));
