-- JOIN-CODE: a code a linked adult member sends to a relative (for example on WhatsApp). The relative,
-- not yet in the tree, redeems it to look for and ask about the issuer's family. The code itself is
-- never stored: only a keyed HMAC. A new table only, so the previous app version keeps working.
CREATE TABLE family_codes (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code_hash         CHAR(64) NOT NULL UNIQUE,
  issuer_account_id UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  issuer_person_id  UUID NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at        TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP + INTERVAL '14 days',
  max_uses          INTEGER NOT NULL DEFAULT 20 CHECK (max_uses > 0),
  use_count         INTEGER NOT NULL DEFAULT 0,
  revoked_at        TIMESTAMPTZ,
  CONSTRAINT family_codes_use_count CHECK (use_count BETWEEN 0 AND max_uses)
);
CREATE INDEX family_codes_issuer_idx ON family_codes(issuer_person_id, created_at DESC);

CREATE TABLE family_code_uses (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code_id          UUID NOT NULL REFERENCES family_codes(id) ON DELETE CASCADE,
  account_id       UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  issuer_person_id UUID NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  used_at          TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT family_code_uses_once UNIQUE (code_id, account_id)
);
CREATE INDEX family_code_uses_account_idx ON family_code_uses(account_id, used_at DESC);
