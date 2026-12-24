-- INVITE-LINK: a member invites one exact close relative with a one-use link. The link alone joins nobody:
-- the inviter must confirm who opened it. Only the token's hash is kept. A new table, and wider checks on
-- link_requests, so the previous app version keeps working.
CREATE TABLE relative_invitations (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_person_id  UUID NOT NULL REFERENCES persons(id) ON DELETE RESTRICT,
  inviter_user_id   UUID NOT NULL REFERENCES user_accounts(id) ON DELETE RESTRICT,
  inviter_person_id UUID NOT NULL REFERENCES persons(id) ON DELETE RESTRICT,
  relation          TEXT NOT NULL CHECK (relation IN ('PARENT', 'CHILD', 'SPOUSE', 'SIBLING')),
  token_hash        CHAR(64) NOT NULL UNIQUE,
  status            TEXT NOT NULL DEFAULT 'OPEN'
                      CHECK (status IN ('OPEN', 'WAITING', 'JOINED', 'DECLINED', 'CANCELLED', 'REPLACED', 'WITHDRAWN', 'UNDONE')),
  created_at        TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at        TIMESTAMPTZ NOT NULL,
  opened_by         UUID REFERENCES user_accounts(id),
  opened_at         TIMESTAMPTZ,
  decided_by        UUID REFERENCES user_accounts(id),
  decided_at        TIMESTAMPTZ,
  claim_id          UUID REFERENCES profile_claims(id),
  undone_by         UUID REFERENCES user_accounts(id),
  undone_at         TIMESTAMPTZ,
  CONSTRAINT relative_invitations_time CHECK (expires_at > created_at),
  CONSTRAINT relative_invitations_opened CHECK ((opened_by IS NULL) = (opened_at IS NULL)),
  CONSTRAINT relative_invitations_waiting CHECK (status NOT IN ('WAITING', 'JOINED', 'DECLINED', 'UNDONE') OR opened_by IS NOT NULL),
  CONSTRAINT relative_invitations_joined CHECK (status NOT IN ('JOINED', 'UNDONE') OR (claim_id IS NOT NULL AND decided_by IS NOT NULL)),
  CONSTRAINT relative_invitations_not_self CHECK (opened_by IS NULL OR opened_by <> inviter_user_id)
);
-- One live link per inviter and relative, and one waiting answer per newcomer.
CREATE UNIQUE INDEX relative_invitations_live_uidx ON relative_invitations (inviter_user_id, target_person_id)
  WHERE status IN ('OPEN', 'WAITING');
CREATE UNIQUE INDEX relative_invitations_waiting_uidx ON relative_invitations (opened_by) WHERE status = 'WAITING';
CREATE INDEX relative_invitations_inviter_idx ON relative_invitations (inviter_user_id, created_at DESC);
CREATE INDEX relative_invitations_person_idx ON relative_invitations (target_person_id);
CREATE INDEX relative_invitations_opened_idx ON relative_invitations (opened_by, opened_at DESC) WHERE opened_by IS NOT NULL;
CREATE INDEX relative_invitations_created_idx ON relative_invitations (created_at DESC, id DESC);
CREATE INDEX relative_invitations_claim_idx ON relative_invitations (claim_id) WHERE claim_id IS NOT NULL;

-- A newcomer may also ask as the spouse, brother or sister of a member. For those kinds the parent_*
-- columns hold the member who was asked, and child_account_id the newcomer.
ALTER TABLE link_requests DROP CONSTRAINT IF EXISTS link_requests_kind_check;
ALTER TABLE link_requests ADD CONSTRAINT link_requests_kind_check CHECK (kind IN ('parent_child', 'spouse', 'sibling'));
ALTER TABLE link_requests DROP CONSTRAINT IF EXISTS link_requests_proposer_relation_check;
ALTER TABLE link_requests ADD CONSTRAINT link_requests_proposer_relation_check
  CHECK (proposer_relation IN ('PARENT_OF_ME', 'CHILD_OF_ME', 'SPOUSE_OF_ME', 'SIBLING_OF_ME'));
ALTER TABLE link_requests ADD CONSTRAINT link_requests_kind_relation_check CHECK (
  (kind = 'parent_child' AND proposer_relation IN ('PARENT_OF_ME', 'CHILD_OF_ME'))
  OR (kind = 'spouse' AND proposer_relation = 'SPOUSE_OF_ME' AND child_person_id IS NULL)
  OR (kind = 'sibling' AND proposer_relation = 'SIBLING_OF_ME' AND child_person_id IS NULL));
