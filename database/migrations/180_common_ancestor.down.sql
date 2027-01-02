SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
DO $schema$ BEGIN
  EXECUTE $ddl$
-- Joined families, their history and replies across branches are never thrown away by a rollback.
DO $$ BEGIN
  IF EXISTS(SELECT 1 FROM family_joins) OR EXISTS(SELECT 1 FROM family_groups) OR EXISTS(SELECT 1 FROM family_group_nodes)
     OR EXISTS(SELECT 1 FROM family_ancestor_links) OR EXISTS(SELECT 1 FROM family_group_change_proposals)
     OR EXISTS(SELECT 1 FROM calendar_event_branch_invitations)
     OR EXISTS(SELECT 1 FROM media_assets WHERE family_group_picture_group_id IS NOT NULL)
     OR EXISTS(SELECT 1 FROM event_invitations WHERE participant_family_id IS NOT NULL OR branch_invitation_id IS NOT NULL)
     OR EXISTS(SELECT 1 FROM event_rsvp_history WHERE participant_family_id IS NOT NULL OR branch_invitation_id IS NOT NULL)
     OR EXISTS(SELECT 1 FROM notification_inbox WHERE recipient_family_id IS NOT NULL)
     OR EXISTS(SELECT 1 FROM calendar_notification_recipients WHERE recipient_family_id IS NOT NULL) THEN
    RAISE EXCEPTION 'Migration 180 holds joined-family data and is not rolled back';
  END IF;
END $$;
DROP TRIGGER family_group_picture_purpose ON user_accounts;
DROP TRIGGER family_group_picture_purpose ON persons;
DROP TRIGGER family_group_picture_purpose ON claim_evidence_attachments;
DROP TRIGGER family_group_picture_purpose ON change_request_evidence_attachments;
DROP TRIGGER family_group_picture_purpose ON profile_claims;
DROP TRIGGER family_group_picture_purpose ON family_code_join_requests;
DROP TRIGGER family_group_picture_purpose ON relative_invitations;
DROP TRIGGER family_group_picture_purpose ON families;
DROP FUNCTION protect_group_picture_reference();
ALTER TABLE media_assets DROP COLUMN family_group_picture_group_id;
ALTER TABLE calendar_notification_recipients DROP COLUMN recipient_family_id;
ALTER TABLE notification_inbox DROP COLUMN recipient_family_id;
ALTER TABLE event_rsvp_history DROP COLUMN participant_family_id, DROP COLUMN branch_invitation_id;
DROP TRIGGER event_invitation_participant_family ON event_invitations;
DROP FUNCTION keep_participant_family();
ALTER TABLE event_invitations DROP COLUMN participant_family_id, DROP COLUMN branch_invitation_id;
DROP TABLE calendar_event_branch_invitations;
DROP TABLE family_group_change_proposals;
DROP TABLE family_ancestor_links;
ALTER TABLE family_group_nodes DROP CONSTRAINT fgn_join_fkey;
DROP TABLE family_joins;
DROP TABLE family_group_nodes;
DROP TABLE family_groups;
$ddl$;
END $schema$;
