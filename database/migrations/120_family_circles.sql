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
