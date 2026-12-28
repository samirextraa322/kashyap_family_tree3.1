-- Additive, inert for old writers. Only FAMILY_SEVERAL_ENABLED writers supply source snapshots.
-- Account ownership remains separate from the person and membership used at publication.
ALTER TABLE cultural_pictures ADD COLUMN family_id UUID REFERENCES families(id);
ALTER TABLE cultural_revisions ADD COLUMN source_actor JSONB;
ALTER TABLE community_posts ADD COLUMN source_actor JSONB;
ALTER TABLE community_comments ADD COLUMN source_actor JSONB;
ALTER TABLE community_post_revisions ADD COLUMN source_actor JSONB;
ALTER TABLE calendar_events ADD COLUMN source_actor JSONB;
ALTER TABLE calendar_event_revisions ADD COLUMN source_actor JSONB;

CREATE FUNCTION preserve_family_content_source() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.source_actor IS NOT NULL AND
     (NEW.source_actor IS DISTINCT FROM OLD.source_actor OR
      (to_jsonb(NEW)->>'family_id') IS DISTINCT FROM (to_jsonb(OLD)->>'family_id')) THEN
    RAISE EXCEPTION 'Family content source is immutable' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER community_posts_source_immutable BEFORE UPDATE ON community_posts
  FOR EACH ROW EXECUTE FUNCTION preserve_family_content_source();
CREATE TRIGGER community_comments_source_immutable BEFORE UPDATE ON community_comments
  FOR EACH ROW EXECUTE FUNCTION preserve_family_content_source();
CREATE TRIGGER community_revisions_source_immutable BEFORE UPDATE ON community_post_revisions
  FOR EACH ROW EXECUTE FUNCTION preserve_family_content_source();
CREATE TRIGGER calendar_events_source_immutable BEFORE UPDATE ON calendar_events
  FOR EACH ROW EXECUTE FUNCTION preserve_family_content_source();
CREATE TRIGGER calendar_revisions_source_immutable BEFORE UPDATE ON calendar_event_revisions
  FOR EACH ROW EXECUTE FUNCTION preserve_family_content_source();

CREATE INDEX community_posts_family_feed_idx ON community_posts(family_id, created_at DESC, id DESC) WHERE deleted_at IS NULL;
CREATE INDEX calendar_events_family_starts_idx ON calendar_events(family_id, starts_at, id);

-- Called only by enabled writers, within their content transaction. Revocation and publication serialize.
CREATE FUNCTION family_content_actor(actor UUID, family UUID) RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE place family_memberships%ROWTYPE;
BEGIN
  SELECT m.* INTO place FROM family_memberships m JOIN user_accounts a ON a.id=m.account_id
    WHERE m.account_id=actor AND m.family_id=family AND m.status='ACTIVE'
      AND a.is_active AND NOT a.is_suspended AND a.deleted_at IS NULL
    FOR SHARE OF m, a;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Content unavailable' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object('familyId',family,'membershipId',place.id,'personId',place.person_id);
END;
$$;
