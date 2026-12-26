-- QR-JOIN: a parent sitting next to a close relative scans a code, the relative says yes to the number both
-- phones show, and the parent is in without an email or password.
-- A new column and new tables only, so the previous app version keeps working.

-- Set only on an account that a QR code made. Such an account has no email or phone, and counts as
-- verified because a relative who was beside them showed the code.
ALTER TABLE user_accounts ADD COLUMN created_by_qr_at TIMESTAMPTZ;

CREATE TABLE qr_join_codes (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_person_id   UUID NOT NULL REFERENCES persons(id) ON DELETE RESTRICT,
  inviter_user_id    UUID NOT NULL REFERENCES user_accounts(id) ON DELETE RESTRICT,
  inviter_person_id  UUID NOT NULL REFERENCES persons(id) ON DELETE RESTRICT,
  -- The inviter's sign-in that showed the code: the code dies with it.
  inviter_session_id UUID NOT NULL,
  token_hash         CHAR(64) NOT NULL UNIQUE,
  -- OPEN: on screen. WAITING: a phone scanned it. MATCHED: the inviter said the numbers match. USED: joined.
  status             TEXT NOT NULL DEFAULT 'OPEN'
                       CHECK (status IN ('OPEN', 'WAITING', 'MATCHED', 'USED', 'CANCELLED', 'REPLACED', 'REFUSED', 'UNDONE')),
  created_at         TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at         TIMESTAMPTZ NOT NULL,
  -- The phone that scanned it. Only that phone knows the secret behind request_hash, and only it can finish.
  request_hash       CHAR(64) UNIQUE,
  match_number       CHAR(4),
  requested_at       TIMESTAMPTZ,
  -- The scanning member's own account; null when a new account will be made.
  requested_by       UUID REFERENCES user_accounts(id),
  of_age             BOOLEAN NOT NULL DEFAULT FALSE,
  matched_at         TIMESTAMPTZ,
  used_by            UUID REFERENCES user_accounts(id),
  used_at            TIMESTAMPTZ,
  new_account        BOOLEAN NOT NULL DEFAULT FALSE,
  claim_id           UUID REFERENCES profile_claims(id),
  -- A second relative, not brought in by the inviter, who said they know this person. Ends the trial period.
  vouched_by         UUID REFERENCES user_accounts(id),
  vouched_at         TIMESTAMPTZ,
  undone_by          UUID REFERENCES user_accounts(id),
  undone_at          TIMESTAMPTZ,
  CONSTRAINT qr_join_codes_time CHECK (expires_at > created_at),
  CONSTRAINT qr_join_codes_asked CHECK (status NOT IN ('WAITING', 'MATCHED') OR (request_hash IS NOT NULL AND match_number IS NOT NULL AND requested_at IS NOT NULL)),
  CONSTRAINT qr_join_codes_matched CHECK (status NOT IN ('MATCHED', 'USED', 'UNDONE') OR matched_at IS NOT NULL),
  CONSTRAINT qr_join_codes_used CHECK ((status IN ('USED', 'UNDONE')) = (used_by IS NOT NULL)),
  CONSTRAINT qr_join_codes_used_record CHECK (used_by IS NULL OR (used_at IS NOT NULL AND claim_id IS NOT NULL)),
  CONSTRAINT qr_join_codes_not_self CHECK (used_by IS NULL OR used_by <> inviter_user_id),
  CONSTRAINT qr_join_codes_vouched CHECK ((vouched_by IS NULL) = (vouched_at IS NULL)
    AND (vouched_by IS NULL OR (used_by IS NOT NULL AND vouched_by <> used_by AND vouched_by <> inviter_user_id)))
);
-- One code on screen, or one phone waiting, per member at a time.
CREATE UNIQUE INDEX qr_join_codes_live_uidx ON qr_join_codes (inviter_user_id) WHERE status IN ('OPEN', 'WAITING', 'MATCHED');
CREATE INDEX qr_join_codes_inviter_idx ON qr_join_codes (inviter_user_id, created_at DESC);
CREATE INDEX qr_join_codes_person_idx ON qr_join_codes (target_person_id, created_at DESC);
CREATE INDEX qr_join_codes_claim_idx ON qr_join_codes (claim_id) WHERE claim_id IS NOT NULL;
CREATE INDEX qr_join_codes_used_by_idx ON qr_join_codes (used_by) WHERE used_by IS NOT NULL;

-- The first email of an account a QR code made. Added long after the sign-in it waits, so that a lost or
-- borrowed phone cannot take the account over before the family has been told.
CREATE TABLE qr_first_emails (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        UUID NOT NULL REFERENCES user_accounts(id),
  -- Cleared when it was stopped or taken back: nobody needs that address any more.
  email          VARCHAR(254),
  status         TEXT NOT NULL CHECK (status IN ('WAITING', 'ADDED', 'STOPPED', 'REVERSED')),
  requested_at   TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  effective_at   TIMESTAMPTZ NOT NULL,
  decided_by     UUID REFERENCES user_accounts(id),
  decided_at     TIMESTAMPTZ,
  CONSTRAINT qr_first_emails_time CHECK (effective_at >= requested_at),
  CONSTRAINT qr_first_emails_address CHECK ((status IN ('WAITING', 'ADDED')) = (email IS NOT NULL)),
  CONSTRAINT qr_first_emails_decided CHECK ((status IN ('STOPPED', 'REVERSED')) = (decided_at IS NOT NULL))
);
CREATE UNIQUE INDEX qr_first_emails_live_uidx ON qr_first_emails (user_id) WHERE status IN ('WAITING', 'ADDED');
CREATE UNIQUE INDEX qr_first_emails_address_uidx ON qr_first_emails (email) WHERE status = 'WAITING';
