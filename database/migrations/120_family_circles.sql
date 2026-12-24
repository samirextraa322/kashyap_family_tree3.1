-- TREE-CIRCLES: who a member sees follows their place in the family.
-- A person may let distant blood relatives see their name and generation. Off unless they choose it.
ALTER TABLE persons ADD COLUMN show_in_family_line BOOLEAN NOT NULL DEFAULT FALSE;

-- Two numbers for the whole app. 0 for the family line means no limit.
-- visibility.relatives_max_distance stays for the previous server version; nothing reads it any more.
ALTER TABLE application_settings DROP CONSTRAINT IF EXISTS application_settings_key_check;
ALTER TABLE application_settings DROP CONSTRAINT IF EXISTS application_settings_value_check;

ALTER TABLE application_settings ADD CONSTRAINT application_settings_key_check
  CHECK (setting_key IN (
    'calendar.max_invitees',
    'calendar.max_audience_persons',
    'calendar.max_audience_edges',
    'calendar.preview_ttl_minutes',
    'visibility.relatives_max_distance',
    'visibility.relatives_generations',
    'visibility.family_line_generations',
    'calendar.bsConversionApproved',
    'linking.mutualConsentBranches',
    'matching.autoProposeThreshold',
    'linking.sampleReviewDeadlineDays',
    'linking.gaSamplingEnabled'
  ));

ALTER TABLE application_settings ADD CONSTRAINT application_settings_value_check
  CHECK (
    CASE
      WHEN setting_key IN ('calendar.bsConversionApproved', 'linking.gaSamplingEnabled') THEN jsonb_typeof(value) = 'boolean'
      WHEN setting_key = 'linking.mutualConsentBranches' THEN jsonb_typeof(value) = 'array'
      WHEN setting_key = 'matching.autoProposeThreshold' THEN jsonb_typeof(value) = 'number'
        AND (value #>> '{}')::numeric >= 0.55
        AND (value #>> '{}')::numeric <= 0.99
      WHEN setting_key = 'visibility.family_line_generations' THEN jsonb_typeof(value) = 'number'
        AND (value #>> '{}') ~ '^[0-9]+$'
        AND ((value #>> '{}')::numeric = 0 OR (value #>> '{}')::numeric BETWEEN 2 AND 15)
      ELSE jsonb_typeof(value) = 'number'
        AND (value #>> '{}') ~ '^[0-9]+$'
        AND (value #>> '{}')::numeric >= 1
        AND (value #>> '{}')::numeric <= CASE setting_key
          WHEN 'calendar.max_invitees' THEN 100
          WHEN 'calendar.max_audience_persons' THEN 1000
          WHEN 'calendar.max_audience_edges' THEN 10000
          WHEN 'calendar.preview_ttl_minutes' THEN 10
          WHEN 'visibility.relatives_max_distance' THEN 12
          WHEN 'visibility.relatives_generations' THEN 5
          WHEN 'linking.sampleReviewDeadlineDays' THEN 30
        END
    END
  );

INSERT INTO application_settings (setting_key, value, reason) VALUES
  ('visibility.relatives_generations', '2'::jsonb, 'Starting value: a shared grandparent, so cousins'),
  ('visibility.family_line_generations', '0'::jsonb, 'Starting value: no limit for the family line');

INSERT INTO application_setting_revisions (setting_key, version, new_value, reason, changed_at)
SELECT setting_key, version, value, reason, updated_at
FROM application_settings
WHERE setting_key IN ('visibility.relatives_generations', 'visibility.family_line_generations');

-- A member who is already in a tree may use a relative's family code too. A use counts only while the account
-- stands where it stood then: NULL is outside the tree, as in every row written before and by the previous version.
ALTER TABLE family_code_uses ADD COLUMN account_person_id UUID REFERENCES persons(id) ON DELETE CASCADE;

-- Marriages. A marriage now opens each family to the other, so it counts only when it is verified. Until this
-- version a marriage an admin added directly was left UNVERIFIED by mistake. Verify exactly those: the adding is
-- on the audit record, the row names an admin, or it is the sample couple of the seed. Any other row waits in
-- the admin portal, and a marriage somebody disputes is never touched. One verified direction is enough.
WITH admins AS (
  SELECT DISTINCT user_id FROM user_roles WHERE role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN', 'BRANCH_ADMIN', 'BRANCH_VERIFIER')),
records AS (
  SELECT action, entity_id, actor_id, actor_role, created_at FROM audit_outbox
   WHERE action IN ('GENEALOGY_ADD_SPOUSE_LINK', 'GENEALOGY_CREATE_PERSON')
  UNION ALL SELECT action, entity_id, actor_id::text, actor_role, created_at FROM audit_logs
   WHERE action IN ('GENEALOGY_ADD_SPOUSE_LINK', 'GENEALOGY_CREATE_PERSON')),
by_admin AS (
  SELECT * FROM records WHERE actor_role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN', 'BRANCH_ADMIN', 'BRANCH_VERIFIER')
    OR actor_id IN (SELECT user_id::text FROM admins)),
traced AS (
  SELECT s.person_id, s.spouse_id FROM spouse_links s
   WHERE s.confidence = 'UNVERIFIED' AND (
     (s.created_by IN (SELECT user_id FROM admins) AND s.trust IS DISTINCT FROM 'import')
     -- Added by itself, now or again later.
     OR EXISTS (SELECT 1 FROM by_admin r WHERE r.action = 'GENEALOGY_ADD_SPOUSE_LINK' AND r.created_at >= s.created_at
       AND r.entity_id IN (s.person_id || '_' || s.spouse_id, s.spouse_id || '_' || s.person_id))
     -- Added together with a new person: one transaction has one time.
     OR EXISTS (SELECT 1 FROM by_admin r WHERE r.action = 'GENEALOGY_CREATE_PERSON' AND r.created_at = s.created_at
       AND r.entity_id IN (s.person_id::text, s.spouse_id::text))
     OR (s.person_id IN ('a0000001-0000-0000-0000-000000000101', 'a0000001-0000-0000-0000-000000000102')
       AND s.spouse_id IN ('a0000001-0000-0000-0000-000000000101', 'a0000001-0000-0000-0000-000000000102'))))
UPDATE spouse_links s
   SET confidence = 'VERIFIED', provenance = COALESCE(s.provenance, '{}'::jsonb) || '{"verifiedByMigration": 120}'::jsonb
 WHERE s.confidence = 'UNVERIFIED'
   AND EXISTS (SELECT 1 FROM traced t WHERE (t.person_id, t.spouse_id) IN ((s.person_id, s.spouse_id), (s.spouse_id, s.person_id)))
   AND NOT EXISTS (SELECT 1 FROM spouse_links o WHERE o.person_id = s.spouse_id AND o.spouse_id = s.person_id
     AND o.confidence NOT IN ('UNVERIFIED', 'VERIFIED'))
   AND NOT EXISTS (SELECT 1 FROM genealogy_change_requests r
     WHERE r.request_type = 'REMOVE_SPOUSE_LINK' AND r.status NOT IN ('APPROVED', 'REJECTED', 'SUPERSEDED', 'WITHDRAWN')
       AND (r.target_person_id, COALESCE(r.proposed_changes->>'spousePersonId', r.proposed_changes->>'spouseId'))
        IN ((s.person_id, s.spouse_id::text), (s.spouse_id, s.person_id::text)))
   AND NOT EXISTS (SELECT 1 FROM profile_claims c WHERE c.status = 'DISPUTED' AND c.target_person_id IN (s.person_id, s.spouse_id));
