-- FAMILIES step 2 (docs/20-Many-Families-Plan.md): posts, events, notices, texts, articles, weekly questions and
-- access invites belong to one family. Everything of today goes into the first family.
--
-- The previous server version keeps working: it never names a family, so the column defaults put what it writes in
-- the first family. A constant default is kept in the catalogue, so no row is rewritten and no trigger fires.

-- Give up rather than make everybody queue behind a long-running query; the server tries again when it restarts.
SET LOCAL lock_timeout = '10s';

ALTER TABLE community_posts
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001' REFERENCES families(id),
  ADD CONSTRAINT community_posts_branch_same_family FOREIGN KEY (branch_id, family_id) REFERENCES branches(id, family_id);

ALTER TABLE calendar_events
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001' REFERENCES families(id),
  ADD CONSTRAINT calendar_events_branch_same_family FOREIGN KEY (branch_id, family_id) REFERENCES branches(id, family_id);

ALTER TABLE notification_broadcasts
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001' REFERENCES families(id),
  ADD CONSTRAINT notification_broadcasts_branch_same_family FOREIGN KEY (branch_id, family_id) REFERENCES branches(id, family_id);

ALTER TABLE cultural_documents
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001' REFERENCES families(id),
  ADD CONSTRAINT cultural_documents_branch_same_family FOREIGN KEY (family_branch_id, family_id) REFERENCES branches(id, family_id);

-- The app's own prepared articles belong to no family and are read by all.
ALTER TABLE cultural_documents ALTER COLUMN family_id DROP NOT NULL;
UPDATE cultural_documents SET family_id = NULL WHERE family_topic IS NULL AND slug IN (
  'learn-what-is-gotra',
  'learn-what-is-pravar',
  'learn-vansha-and-kul',
  'learn-kuldevta-and-kul-puja',
  'learn-sage-kashyap',
  'learn-how-a-bansawali-is-kept',
  'learn-sixteen-sanskars',
  'learn-dashain',
  'learn-tihar');

ALTER TABLE cultural_articles
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001' REFERENCES families(id);

-- An empty family means the question came with the app and every family may see it. One that somebody of the first
-- family wrote or changed is theirs.
ALTER TABLE cultural_weekly_questions ADD COLUMN family_id UUID REFERENCES families(id);
ALTER TABLE cultural_weekly_questions ALTER COLUMN family_id SET DEFAULT '00000000-0000-4000-8000-000000000001';
UPDATE cultural_weekly_questions SET family_id = '00000000-0000-4000-8000-000000000001' WHERE updated_by IS NOT NULL;

-- One open invite for a number in each family: an invite of one family must not answer for another.
ALTER TABLE access_invites
  ADD COLUMN family_id UUID NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001' REFERENCES families(id);
CREATE UNIQUE INDEX access_invites_open_family_destination_uidx ON access_invites (family_id, destination_hash) WHERE status = 'issued';
DROP INDEX access_invites_open_destination_uidx;
CREATE INDEX access_invites_used_by ON access_invites (used_by) WHERE status = 'used';

CREATE INDEX persons_family ON persons (family_id);
CREATE INDEX branches_family ON branches (family_id);
CREATE INDEX community_posts_family ON community_posts (family_id, created_at DESC);
CREATE INDEX calendar_events_family ON calendar_events (family_id, starts_at);

-- The same backfill as 146, for accounts joined by a server version from before memberships.
UPDATE family_memberships m SET status = 'ENDED', person_id = NULL, role = 'MEMBER', ended_at = NOW(), updated_at = NOW()
 WHERE m.person_id IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM user_accounts u WHERE u.id = m.account_id AND u.person_id = m.person_id AND u.deleted_at IS NULL);

INSERT INTO family_memberships AS m (account_id, family_id, person_id, role)
SELECT u.id, p.family_id, p.id,
       CASE WHEN p.family_id <> '00000000-0000-4000-8000-000000000001' THEN 'MEMBER'
            WHEN EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role = 'SUPER_ADMIN') THEN 'OWNER'
            WHEN EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role = 'CENTRAL_ADMIN') THEN 'ADMIN'
            ELSE 'MEMBER' END
  FROM user_accounts u JOIN persons p ON p.id = u.person_id
 WHERE u.deleted_at IS NULL
ON CONFLICT (account_id, family_id) DO UPDATE SET person_id = EXCLUDED.person_id, status = 'ACTIVE', ended_at = NULL, updated_at = NOW()
 WHERE m.person_id IS DISTINCT FROM EXCLUDED.person_id;
