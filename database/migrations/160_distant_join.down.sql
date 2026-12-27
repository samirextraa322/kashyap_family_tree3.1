-- Roll back PLACE-46 distant relative and unplaced member tables.
DROP TABLE IF EXISTS post_direct_invites;
DROP TABLE IF EXISTS relation_path_drafts;
DROP TABLE IF EXISTS distant_relative_joins;
DROP TABLE IF EXISTS unplaced_invites;
DROP TABLE IF EXISTS unplaced_memberships;
