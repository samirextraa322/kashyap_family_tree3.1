-- CODE-50 (docs/20-Many-Families-Plan.md, decisions 23 & 24):
-- "Join with a family code" + half-approved Stage 1 requests.
-- Migration 161 is reserved for another builder; this migration uses 162.
-- All changes are additive and backward-compatible so the previous app and server keep working.

SET LOCAL lock_timeout = '10s';

-- Optional field on community posts: invisible to half-approved users (including counts & notices).
ALTER TABLE community_posts
  ADD COLUMN IF NOT EXISTS full_members_only BOOLEAN NOT NULL DEFAULT FALSE;

-- Track who revoked a family code (maker or family admin).
ALTER TABLE family_codes
  ADD COLUMN IF NOT EXISTS revoked_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL;

-- Stage 1 half-approved join requests created via a family code.
-- NO persons row, NO parent_links/spouse_links row, NO family_memberships row, NO user_roles row
-- is created until an admin approves.
CREATE TABLE family_code_join_requests (
  id                       UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_id                UUID NOT NULL REFERENCES families(id),
  code_id                  UUID NOT NULL REFERENCES family_codes(id) ON DELETE CASCADE,
  account_id               UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  issuer_account_id        UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  issuer_person_id         UUID,
  kind                     TEXT NOT NULL CHECK (kind IN ('CLAIM_EXISTING', 'ADD_SELF')),
  status                   TEXT NOT NULL DEFAULT 'WAITING'
                             CHECK (status IN (
                               'WAITING',
                               'APPROVED',
                               'DECLINED',
                               'WITHDRAWN',
                               'ENDED_CODE_REVOKED',
                               'ENDED_PLACE_TAKEN',
                               'ENDED_ACCOUNT_CLOSED'
                             )),
  target_person_id         UUID,
  relative_person_id       UUID,
  relation_to_relative     TEXT CHECK (relation_to_relative IN ('CHILD', 'PARENT', 'SIBLING', 'SPOUSE')),
  proposed_name            VARCHAR(120),
  proposed_name_language   VARCHAR(8) CHECK (proposed_name_language IN ('ne', 'en')),
  note                     VARCHAR(300),
  placed_person_id         UUID,
  placed_by_other_place    BOOLEAN NOT NULL DEFAULT FALSE,
  decided_by               UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  decided_at               TIMESTAMPTZ,
  decision_reason          VARCHAR(300),
  -- Seam for kft-WHO placement undo (7-day window). Do not build a second undo here.
  claim_id                 UUID REFERENCES profile_claims(id) ON DELETE SET NULL,
  change_request_id        UUID REFERENCES genealogy_change_requests(id) ON DELETE SET NULL,
  undo_until               TIMESTAMPTZ,
  reminded_day3_at         TIMESTAMPTZ,
  reminded_day7_at         TIMESTAMPTZ,
  last_manual_reminder_at  TIMESTAMPTZ,
  personal_data_redacted_at TIMESTAMPTZ,
  created_at               TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at               TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ended_at                 TIMESTAMPTZ,
  CONSTRAINT fcjoin_not_self_issuer CHECK (issuer_account_id IS NULL OR account_id <> issuer_account_id),
  CONSTRAINT fcjoin_issuer_person_fk FOREIGN KEY (issuer_person_id, family_id)
    REFERENCES persons(id, family_id) ON DELETE SET NULL (issuer_person_id),
  CONSTRAINT fcjoin_target_person_fk FOREIGN KEY (target_person_id, family_id)
    REFERENCES persons(id, family_id) ON DELETE SET NULL (target_person_id),
  CONSTRAINT fcjoin_relative_person_fk FOREIGN KEY (relative_person_id, family_id)
    REFERENCES persons(id, family_id) ON DELETE SET NULL (relative_person_id),
  CONSTRAINT fcjoin_placed_person_fk FOREIGN KEY (placed_person_id, family_id)
    REFERENCES persons(id, family_id) ON DELETE SET NULL (placed_person_id),
  CONSTRAINT fcjoin_kind_claim_check CHECK (
    kind <> 'CLAIM_EXISTING' OR status <> 'WAITING' OR target_person_id IS NOT NULL
  ),
  CONSTRAINT fcjoin_kind_add_self_check CHECK (
    kind <> 'ADD_SELF' OR status <> 'WAITING' OR (
      relative_person_id IS NOT NULL AND relation_to_relative IS NOT NULL AND proposed_name IS NOT NULL
    )
  ),
  CONSTRAINT fcjoin_ended_at_check CHECK (
    (status = 'WAITING' AND ended_at IS NULL)
    OR (status <> 'WAITING' AND ended_at IS NOT NULL)
  )
);

-- One open request per account and family.
CREATE UNIQUE INDEX fcjoin_open_account_family_uidx
  ON family_code_join_requests (account_id, family_id)
  WHERE status = 'WAITING';

-- One waiting claim on a given free person at a time (concurrency safety).
CREATE UNIQUE INDEX fcjoin_open_target_person_uidx
  ON family_code_join_requests (target_person_id)
  WHERE status = 'WAITING' AND kind = 'CLAIM_EXISTING' AND target_person_id IS NOT NULL;

CREATE INDEX fcjoin_family_status_idx
  ON family_code_join_requests (family_id, status, created_at DESC);
CREATE INDEX fcjoin_account_family_created_idx
  ON family_code_join_requests (account_id, family_id, created_at DESC);
CREATE INDEX fcjoin_code_status_idx
  ON family_code_join_requests (code_id, status);
CREATE INDEX fcjoin_waiting_reminders_idx
  ON family_code_join_requests (status, created_at)
  WHERE status = 'WAITING';

-- Allow quiet family-code-join notices to open their dedicated destination in the app.
ALTER TABLE notification_inbox DROP CONSTRAINT IF EXISTS notification_inbox_destination_check;
ALTER TABLE notification_inbox ADD CONSTRAINT notification_inbox_destination_check
  CHECK (destination IN (
    '/claims', '/change-requests', '/chat', '/calendar', '/broadcasts',
    '/community', '/link-requests', '/family', '/distant-join', '/family-code-join'
  ));
