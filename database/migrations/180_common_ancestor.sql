SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
-- One timed statement bounds all metadata work, not just each individual DDL.
DO $schema$ BEGIN
  EXECUTE $ddl$
-- Families join under a shared ancestor (docs/22). A big family is a group layer: no row changes its family_id.

CREATE TABLE family_groups (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  name_nepali VARCHAR(120),
  name_english VARCHAR(120),
  picture_asset_id UUID REFERENCES media_assets(id),
  status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','DISSOLVED')),
  version INT NOT NULL DEFAULT 1,
  created_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT family_groups_name_check CHECK (btrim(COALESCE(name_nepali,'')) <> '' OR btrim(COALESCE(name_english,'')) <> '')
);

-- Containment: group -> origin family or child group.
CREATE TABLE family_group_nodes (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  group_id UUID NOT NULL REFERENCES family_groups(id),
  family_id UUID REFERENCES families(id),
  child_group_id UUID REFERENCES family_groups(id),
  status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','SEPARATING','SEPARATED')),
  joined_by_join_id UUID,
  separates_at TIMESTAMPTZ,
  separated_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fgn_one_target CHECK ((family_id IS NOT NULL) <> (child_group_id IS NOT NULL)),
  CONSTRAINT fgn_no_self_group CHECK (child_group_id IS NULL OR child_group_id <> group_id)
);
CREATE UNIQUE INDEX fgn_active_family_uidx ON family_group_nodes (family_id) WHERE family_id IS NOT NULL AND status IN ('ACTIVE','SEPARATING');
CREATE UNIQUE INDEX fgn_active_child_group_uidx ON family_group_nodes (child_group_id) WHERE child_group_id IS NOT NULL AND status IN ('ACTIVE','SEPARATING');
CREATE INDEX fgn_group_status_idx ON family_group_nodes (group_id, status);

CREATE TABLE family_joins (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  side_a_family_id UUID NOT NULL REFERENCES families(id),
  side_a_group_id UUID REFERENCES family_groups(id),
  side_a_root_key TEXT NOT NULL,
  a_ancestor_person_id UUID NOT NULL,
  side_b_family_id UUID REFERENCES families(id),
  side_b_group_id UUID REFERENCES family_groups(id),
  side_b_root_key TEXT,
  b_ancestor_person_id UUID,
  target_group_id UUID REFERENCES family_groups(id),
  missing_generations INT NOT NULL DEFAULT 0 CHECK (missing_generations >= 0),
  status VARCHAR(18) NOT NULL DEFAULT 'ASKED' CHECK (status IN (
    'ASKED','COMPARED','WAITING_B','OBJECTING','ACTIVE','SEPARATING','SEPARATED','DECLINED','OBJECTED','WITHDRAWN','EXPIRED')),
  token_hash CHAR(64) NOT NULL UNIQUE,
  code_hash CHAR(64) UNIQUE,
  compare_consented_a_at TIMESTAMPTZ,
  compare_consented_b_at TIMESTAMPTZ,
  has_warnings BOOLEAN NOT NULL DEFAULT FALSE,
  diff_snapshot JSONB,
  asked_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  asked_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at TIMESTAMPTZ NOT NULL,
  answered_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  approved_a_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  approved_a_at TIMESTAMPTZ,
  approved_b_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  approved_b_at TIMESTAMPTZ,
  constituent_family_ids UUID[],
  constituent_snapshot_hash CHAR(64),
  objection_deadline TIMESTAMPTZ,
  objected_by_family_id UUID REFERENCES families(id),
  objected_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  objected_at TIMESTAMPTZ,
  objection_reason VARCHAR(40),
  activated_at TIMESTAMPTZ,
  separation_requested_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  separation_side VARCHAR(1) CHECK (separation_side IN ('A','B')),
  separates_at TIMESTAMPTZ,
  separated_at TIMESTAMPTZ,
  version INT NOT NULL DEFAULT 1,
  CONSTRAINT fj_two_families CHECK (side_b_family_id IS NULL OR side_a_family_id <> side_b_family_id),
  CONSTRAINT fj_two_roots CHECK (side_b_root_key IS NULL OR side_a_root_key <> side_b_root_key),
  CONSTRAINT fj_distinct_approvers CHECK (approved_a_by IS NULL OR approved_b_by IS NULL OR approved_a_by <> approved_b_by),
  CONSTRAINT fj_a_person FOREIGN KEY (a_ancestor_person_id, side_a_family_id) REFERENCES persons(id, family_id),
  CONSTRAINT fj_b_person FOREIGN KEY (b_ancestor_person_id, side_b_family_id) REFERENCES persons(id, family_id),
  CONSTRAINT fj_objection_deadline_chk CHECK (status <> 'OBJECTING' OR objection_deadline IS NOT NULL)
);
CREATE UNIQUE INDEX fj_open_root_pair_uidx ON family_joins (
  LEAST(side_a_root_key, side_b_root_key), GREATEST(side_a_root_key, side_b_root_key)
) WHERE status IN ('COMPARED','WAITING_B','OBJECTING','ACTIVE','SEPARATING') AND side_b_root_key IS NOT NULL;
CREATE INDEX fj_side_a_idx ON family_joins (side_a_family_id);
CREATE INDEX fj_side_b_idx ON family_joins (side_b_family_id);
CREATE INDEX fj_objecting_due_idx ON family_joins (objection_deadline) WHERE status = 'OBJECTING';
CREATE INDEX fj_separating_due_idx ON family_joins (separates_at) WHERE status = 'SEPARATING';
ALTER TABLE family_group_nodes ADD CONSTRAINT fgn_join_fkey FOREIGN KEY (joined_by_join_id) REFERENCES family_joins(id);

-- Same person in two families. Never merges the rows.
CREATE TABLE family_ancestor_links (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  join_id UUID NOT NULL REFERENCES family_joins(id),
  family_a UUID NOT NULL REFERENCES families(id),
  person_a_id UUID NOT NULL,
  family_b UUID NOT NULL REFERENCES families(id),
  person_b_id UUID NOT NULL,
  link_kind VARCHAR(16) NOT NULL DEFAULT 'COMMON_ANCESTOR' CHECK (link_kind IN ('COMMON_ANCESTOR','MATCHED_RELATIVE')),
  status VARCHAR(12) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','ENDED')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ended_at TIMESTAMPTZ,
  CONSTRAINT fal_two_families CHECK (family_a <> family_b),
  CONSTRAINT fal_a FOREIGN KEY (person_a_id, family_a) REFERENCES persons(id, family_id),
  CONSTRAINT fal_b FOREIGN KEY (person_b_id, family_b) REFERENCES persons(id, family_id)
);
CREATE INDEX fal_active_a_idx ON family_ancestor_links (person_a_id) WHERE status = 'ACTIVE';
CREATE INDEX fal_active_b_idx ON family_ancestor_links (person_b_id) WHERE status = 'ACTIVE';

CREATE TABLE family_group_change_proposals (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  group_id UUID NOT NULL REFERENCES family_groups(id),
  proposal_kind VARCHAR(12) NOT NULL CHECK (proposal_kind IN ('NAME','PICTURE')),
  proposed_name_nepali VARCHAR(120),
  proposed_name_english VARCHAR(120),
  proposed_picture_asset_id UUID REFERENCES media_assets(id),
  base_group_version INT NOT NULL,
  proposed_by_family_id UUID NOT NULL REFERENCES families(id),
  proposed_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  approved_by_family_id UUID REFERENCES families(id),
  approved_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  status VARCHAR(14) NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','APPLIED','REJECTED','SUPERSEDED','WITHDRAWN')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  decided_at TIMESTAMPTZ,
  CONSTRAINT fgcp_two_branches CHECK (approved_by_family_id IS NULL OR approved_by_family_id <> proposed_by_family_id),
  CONSTRAINT fgcp_two_owners CHECK (approved_by IS NULL OR approved_by <> proposed_by)
);
CREATE INDEX fgcp_group_pending_idx ON family_group_change_proposals (group_id) WHERE status = 'PENDING';

CREATE TABLE calendar_event_branch_invitations (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  event_id UUID NOT NULL REFERENCES calendar_events(id),
  invited_family_id UUID NOT NULL REFERENCES families(id),
  granted_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  granted_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  revoked_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  revoked_at TIMESTAMPTZ,
  version INT NOT NULL DEFAULT 1,
  UNIQUE (event_id, invited_family_id)
);
CREATE INDEX cebi_active_family_idx ON calendar_event_branch_invitations (invited_family_id) WHERE revoked_at IS NULL;

ALTER TABLE event_invitations ADD COLUMN participant_family_id UUID, ADD COLUMN branch_invitation_id UUID;
ALTER TABLE event_invitations ADD CONSTRAINT event_invitations_participant_family_fkey FOREIGN KEY (participant_family_id) REFERENCES families(id) NOT VALID;
ALTER TABLE event_invitations ADD CONSTRAINT event_invitations_branch_invitation_fkey FOREIGN KEY (branch_invitation_id) REFERENCES calendar_event_branch_invitations(id) NOT VALID;
ALTER TABLE event_invitations ADD CONSTRAINT event_invitations_participant_person_fkey FOREIGN KEY (invited_person_id, participant_family_id) REFERENCES persons(id, family_id) NOT VALID;
CREATE FUNCTION keep_participant_family() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.participant_family_id IS NOT NULL AND NEW.participant_family_id IS DISTINCT FROM OLD.participant_family_id THEN
    RAISE EXCEPTION 'The family a reply was given for cannot change' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER event_invitation_participant_family BEFORE UPDATE OF participant_family_id ON event_invitations
  FOR EACH ROW EXECUTE FUNCTION keep_participant_family();

ALTER TABLE event_rsvp_history ADD COLUMN participant_family_id UUID, ADD COLUMN branch_invitation_id UUID;
ALTER TABLE event_rsvp_history ADD CONSTRAINT event_rsvp_history_participant_family_fkey FOREIGN KEY (participant_family_id) REFERENCES families(id) NOT VALID;
ALTER TABLE event_rsvp_history ADD CONSTRAINT event_rsvp_history_branch_invitation_fkey FOREIGN KEY (branch_invitation_id) REFERENCES calendar_event_branch_invitations(id) NOT VALID;
ALTER TABLE notification_inbox ADD COLUMN recipient_family_id UUID;
ALTER TABLE notification_inbox ADD CONSTRAINT notification_inbox_recipient_family_fkey FOREIGN KEY (recipient_family_id) REFERENCES families(id) NOT VALID;
ALTER TABLE calendar_notification_recipients ADD COLUMN recipient_family_id UUID;
ALTER TABLE calendar_notification_recipients ADD CONSTRAINT calendar_notification_recipients_recipient_family_fkey FOREIGN KEY (recipient_family_id) REFERENCES families(id) NOT VALID;

-- A big family's picture is its own media: never a profile photo, evidence or a single family's picture.
ALTER TABLE media_assets ADD COLUMN family_group_picture_group_id UUID;
ALTER TABLE media_assets ADD CONSTRAINT media_assets_family_group_picture_fkey FOREIGN KEY (family_group_picture_group_id) REFERENCES family_groups(id) NOT VALID;
CREATE INDEX media_assets_group_picture_idx ON media_assets (family_group_picture_group_id) WHERE family_group_picture_group_id IS NOT NULL;
CREATE FUNCTION protect_group_picture_reference() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE row_value jsonb := to_jsonb(NEW);
BEGIN
  IF EXISTS (SELECT 1 FROM media_assets a WHERE a.family_group_picture_group_id IS NOT NULL
    AND a.id::text IN (row_value->>'avatar_asset_id',row_value->>'media_asset_id',row_value->'join_profile'->>'avatar',row_value->>'picture_asset_id')) THEN
    RAISE EXCEPTION 'Dedicated big-family picture cannot be reused' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER family_group_picture_purpose BEFORE INSERT OR UPDATE OF avatar_asset_id ON user_accounts FOR EACH ROW EXECUTE FUNCTION protect_group_picture_reference();
CREATE TRIGGER family_group_picture_purpose BEFORE INSERT OR UPDATE OF avatar_asset_id ON persons FOR EACH ROW EXECUTE FUNCTION protect_group_picture_reference();
CREATE TRIGGER family_group_picture_purpose BEFORE INSERT OR UPDATE OF media_asset_id ON claim_evidence_attachments FOR EACH ROW EXECUTE FUNCTION protect_group_picture_reference();
CREATE TRIGGER family_group_picture_purpose BEFORE INSERT OR UPDATE OF media_asset_id ON change_request_evidence_attachments FOR EACH ROW EXECUTE FUNCTION protect_group_picture_reference();
CREATE TRIGGER family_group_picture_purpose BEFORE INSERT OR UPDATE OF join_profile ON profile_claims FOR EACH ROW EXECUTE FUNCTION protect_group_picture_reference();
CREATE TRIGGER family_group_picture_purpose BEFORE INSERT OR UPDATE OF join_profile ON family_code_join_requests FOR EACH ROW EXECUTE FUNCTION protect_group_picture_reference();
CREATE TRIGGER family_group_picture_purpose BEFORE INSERT OR UPDATE OF join_profile ON relative_invitations FOR EACH ROW EXECUTE FUNCTION protect_group_picture_reference();
CREATE TRIGGER family_group_picture_purpose BEFORE INSERT OR UPDATE OF picture_asset_id ON families FOR EACH ROW EXECUTE FUNCTION protect_group_picture_reference();
$ddl$;
END $schema$;
