-- PLACE-46 (docs/20-Many-Families-Plan.md, "When the relation is not direct"):
--   A. Distant relative already in the tree: requires a second yes from a closer relative or admin.
--   B. Not in the tree yet: saved step-by-step path drafts proposing missing people through change requests.
--   C. "Place not known yet": adult joins without a person record or family sight; only chat with inviter
--      and posts/events invited by name.
--
-- All new tables only; existing tables are untouched so the previous app version keeps working.
-- While FAMILY_DISTANT_JOIN_ENABLED is off, nothing reads or writes these tables.

SET LOCAL lock_timeout = '10s';

-- Part C: adult joined without a tree place (NO persons row, NO family_memberships row, NO family roles).
CREATE TABLE unplaced_memberships (
  id                UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_id         UUID NOT NULL REFERENCES families(id),
  account_id        UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  inviter_user_id   UUID NOT NULL REFERENCES user_accounts(id) ON DELETE RESTRICT,
  inviter_person_id UUID,
  status            TEXT NOT NULL DEFAULT 'WAITING'
                      CHECK (status IN ('WAITING', 'MIT_FRIEND', 'PLACED', 'ENDED', 'LEFT')),
  note              VARCHAR(300),
  placed_person_id  UUID,
  placed_by         UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  ended_by          UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  ended_reason      VARCHAR(300),
  created_at        TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ended_at          TIMESTAMPTZ,
  CONSTRAINT unplaced_memberships_not_self CHECK (account_id <> inviter_user_id),
  CONSTRAINT unplaced_memberships_inviter_person_fk FOREIGN KEY (inviter_person_id, family_id)
    REFERENCES persons(id, family_id) ON DELETE SET NULL (inviter_person_id),
  CONSTRAINT unplaced_memberships_placed_person_fk FOREIGN KEY (placed_person_id, family_id)
    REFERENCES persons(id, family_id) ON DELETE SET NULL (placed_person_id),
  CONSTRAINT unplaced_memberships_ended_check CHECK (
    (status IN ('WAITING', 'MIT_FRIEND') AND ended_at IS NULL)
    OR (status IN ('PLACED', 'ENDED', 'LEFT') AND ended_at IS NOT NULL))
);
CREATE UNIQUE INDEX unplaced_memberships_active_account_uidx
  ON unplaced_memberships (account_id) WHERE status IN ('WAITING', 'MIT_FRIEND');
-- Asked by every family check (families.ts), also about memberships that have ended.
CREATE INDEX unplaced_memberships_account_idx ON unplaced_memberships (account_id, family_id);
CREATE INDEX unplaced_memberships_family_status_idx
  ON unplaced_memberships (family_id, status, created_at DESC);
CREATE INDEX unplaced_memberships_inviter_status_idx
  ON unplaced_memberships (inviter_user_id, status);

-- One-use invite tokens for joining as "place not known yet".
CREATE TABLE unplaced_invites (
  id                UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_id         UUID NOT NULL REFERENCES families(id),
  inviter_user_id   UUID NOT NULL REFERENCES user_accounts(id) ON DELETE RESTRICT,
  inviter_person_id UUID,
  token_hash        CHAR(64) NOT NULL UNIQUE,
  kind              TEXT NOT NULL DEFAULT 'NEEDS_PLACE'
                      CHECK (kind IN ('NEEDS_PLACE', 'MIT_FRIEND')),
  status            TEXT NOT NULL DEFAULT 'OPEN'
                      CHECK (status IN ('OPEN', 'USED', 'CANCELLED')),
  used_by           UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  used_at           TIMESTAMPTZ,
  expires_at        TIMESTAMPTZ NOT NULL,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT unplaced_invites_time CHECK (expires_at > created_at),
  CONSTRAINT unplaced_invites_inviter_person_fk FOREIGN KEY (inviter_person_id, family_id)
    REFERENCES persons(id, family_id) ON DELETE SET NULL (inviter_person_id),
  CONSTRAINT unplaced_invites_used CHECK ((status = 'USED') = (used_by IS NOT NULL))
);
CREATE INDEX unplaced_invites_inviter_idx ON unplaced_invites (inviter_user_id, status, expires_at);
CREATE INDEX unplaced_invites_family_idx ON unplaced_invites (family_id);

-- Part A: distant relative already in the tree — requires a second yes from a closer relative or admin.
CREATE TABLE distant_relative_joins (
  id                   UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_id            UUID NOT NULL REFERENCES families(id),
  target_person_id     UUID NOT NULL,
  inviter_user_id      UUID NOT NULL REFERENCES user_accounts(id) ON DELETE RESTRICT,
  inviter_person_id    UUID NOT NULL,
  relation_path        JSONB NOT NULL DEFAULT '[]'::jsonb,
  way                  TEXT NOT NULL DEFAULT 'LINK' CHECK (way IN ('LINK', 'QR')),
  token_hash           CHAR(64) NOT NULL UNIQUE,
  status               TEXT NOT NULL DEFAULT 'OPEN'
                         CHECK (status IN ('OPEN', 'WAITING_SECOND', 'JOINED', 'SOMEONE_ELSE', 'NOT_SURE', 'DECLINED', 'CANCELLED', 'UNDONE')),
  created_at           TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at           TIMESTAMPTZ NOT NULL,
  opened_by            UUID REFERENCES user_accounts(id),
  opened_at            TIMESTAMPTZ,
  inviter_confirmed_at TIMESTAMPTZ,
  second_decided_by    UUID REFERENCES user_accounts(id),
  second_decided_at    TIMESTAMPTZ,
  claim_id             UUID REFERENCES profile_claims(id),
  source_unplaced_id   UUID REFERENCES unplaced_memberships(id) ON DELETE SET NULL,
  CONSTRAINT distant_relative_joins_target_fk FOREIGN KEY (target_person_id, family_id)
    REFERENCES persons(id, family_id),
  CONSTRAINT distant_relative_joins_inviter_fk FOREIGN KEY (inviter_person_id, family_id)
    REFERENCES persons(id, family_id),
  CONSTRAINT distant_relative_joins_time CHECK (expires_at > created_at),
  CONSTRAINT distant_relative_joins_not_self CHECK (opened_by IS NULL OR opened_by <> inviter_user_id),
  CONSTRAINT distant_relative_joins_second_independent CHECK (
    second_decided_by IS NULL OR (
      second_decided_by <> inviter_user_id
      AND (opened_by IS NULL OR second_decided_by <> opened_by)
    )
  ),
  CONSTRAINT distant_relative_joins_joined_check CHECK (
    status <> 'JOINED' OR (opened_by IS NOT NULL AND second_decided_by IS NOT NULL AND claim_id IS NOT NULL)
  )
);
CREATE INDEX distant_relative_joins_family_status_idx ON distant_relative_joins (family_id, status, created_at DESC);
CREATE INDEX distant_relative_joins_target_idx ON distant_relative_joins (target_person_id);
CREATE INDEX distant_relative_joins_inviter_idx ON distant_relative_joins (inviter_user_id);
CREATE INDEX distant_relative_joins_opened_idx ON distant_relative_joins (opened_by) WHERE opened_by IS NOT NULL;
CREATE INDEX distant_relative_joins_claim_idx ON distant_relative_joins (claim_id) WHERE claim_id IS NOT NULL;

-- Part B: step-by-step relation path drafts (missing people are proposed via genealogy_change_requests only).
CREATE TABLE relation_path_drafts (
  id                 UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_id          UUID NOT NULL REFERENCES families(id),
  author_user_id     UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  author_person_id   UUID,
  target_name        VARCHAR(120),
  steps              JSONB NOT NULL DEFAULT '[]'::jsonb,
  status             TEXT NOT NULL DEFAULT 'DRAFT'
                       CHECK (status IN ('DRAFT', 'SUBMITTED', 'CANCELLED')),
  change_request_ids UUID[] NOT NULL DEFAULT '{}',
  unplaced_id        UUID REFERENCES unplaced_memberships(id) ON DELETE SET NULL,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT relation_path_drafts_author_person_fk FOREIGN KEY (author_person_id, family_id)
    REFERENCES persons(id, family_id) ON DELETE SET NULL (author_person_id)
);
CREATE INDEX relation_path_drafts_author_idx ON relation_path_drafts (author_user_id, status, updated_at DESC);
CREATE INDEX relation_path_drafts_family_idx ON relation_path_drafts (family_id);

-- Named post invitations so unplaced members see posts only when invited by name.
CREATE TABLE post_direct_invites (
  post_id         UUID NOT NULL REFERENCES community_posts(id) ON DELETE CASCADE,
  invited_user_id UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  invited_by      UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (post_id, invited_user_id)
);
CREATE INDEX post_direct_invites_user_idx ON post_direct_invites (invited_user_id, created_at DESC);

-- Allow quiet distant-join notices to open their dedicated destination in the app.
ALTER TABLE notification_inbox DROP CONSTRAINT IF EXISTS notification_inbox_destination_check;
ALTER TABLE notification_inbox ADD CONSTRAINT notification_inbox_destination_check
  CHECK (destination IN ('/claims', '/change-requests', '/chat', '/calendar', '/broadcasts', '/community', '/link-requests', '/family', '/distant-join'));
