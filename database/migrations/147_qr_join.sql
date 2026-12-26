-- QR-JOIN: a parent sitting next to a close relative scans a code and is in, without an email or password.
-- A new column and a new table only, so the previous app version keeps working.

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
  status             TEXT NOT NULL DEFAULT 'OPEN'
                       CHECK (status IN ('OPEN', 'USED', 'CANCELLED', 'REPLACED', 'UNDONE')),
  created_at         TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at         TIMESTAMPTZ NOT NULL,
  used_by            UUID REFERENCES user_accounts(id),
  used_at            TIMESTAMPTZ,
  new_account        BOOLEAN NOT NULL DEFAULT FALSE,
  claim_id           UUID REFERENCES profile_claims(id),
  undone_by          UUID REFERENCES user_accounts(id),
  undone_at          TIMESTAMPTZ,
  CONSTRAINT qr_join_codes_time CHECK (expires_at > created_at),
  CONSTRAINT qr_join_codes_used CHECK ((status IN ('USED', 'UNDONE')) = (used_by IS NOT NULL)),
  CONSTRAINT qr_join_codes_used_record CHECK (used_by IS NULL OR (used_at IS NOT NULL AND claim_id IS NOT NULL)),
  CONSTRAINT qr_join_codes_not_self CHECK (used_by IS NULL OR used_by <> inviter_user_id)
);
-- One code on screen per member at a time.
CREATE UNIQUE INDEX qr_join_codes_live_uidx ON qr_join_codes (inviter_user_id) WHERE status = 'OPEN';
CREATE INDEX qr_join_codes_inviter_idx ON qr_join_codes (inviter_user_id, created_at DESC);
CREATE INDEX qr_join_codes_person_idx ON qr_join_codes (target_person_id, created_at DESC);
CREATE INDEX qr_join_codes_claim_idx ON qr_join_codes (claim_id) WHERE claim_id IS NOT NULL;
