-- SOLO-50: a single admin decides alone while nobody else in the family can confirm. Each such decision is kept,
-- so that it can be seen and undone for 7 days. The previous app version keeps working.

SET LOCAL lock_timeout = '10s';

CREATE TABLE sole_admin_decisions (
  id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_id       UUID NOT NULL REFERENCES families(id),
  claim_id        UUID NOT NULL UNIQUE REFERENCES profile_claims(id) ON DELETE CASCADE,
  account_id      UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  person_id       UUID NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  decided_by      UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  decided_at      TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  -- Who was waiting for a place, and how, so that undoing puts them back.
  unplaced_id     UUID REFERENCES unplaced_memberships(id) ON DELETE SET NULL,
  unplaced_status TEXT CHECK (unplaced_status IN ('WAITING', 'MIT_FRIEND')),
  -- Records made only by this decision, the farthest first: [{"id": ..., "version": ...}].
  created_persons JSONB NOT NULL DEFAULT '[]'::jsonb,
  undone_at       TIMESTAMPTZ,
  undone_by       UUID REFERENCES user_accounts(id) ON DELETE SET NULL
);
CREATE INDEX sole_admin_decisions_family_idx ON sole_admin_decisions (family_id, decided_at DESC);

-- The admin who proposed a place may also confirm it, only when marked as decided alone.
ALTER TABLE distant_relative_joins ADD COLUMN decided_alone BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE distant_relative_joins DROP CONSTRAINT distant_relative_joins_second_independent;
ALTER TABLE distant_relative_joins ADD CONSTRAINT distant_relative_joins_second_independent CHECK (
  second_decided_by IS NULL OR (
    (second_decided_by <> inviter_user_id OR decided_alone)
    AND (opened_by IS NULL OR second_decided_by <> opened_by)
  )
);
