-- Rollback of 120. Refuses if a member or an admin has already made a choice that would be lost.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM application_settings
    WHERE setting_key IN ('visibility.relatives_generations', 'visibility.family_line_generations') AND version > 1)
    OR EXISTS (SELECT 1 FROM persons WHERE show_in_family_line) THEN
    RAISE EXCEPTION 'Export and reconcile family visibility choices before rollback';
  END IF;
END $$;

ALTER TABLE application_setting_revisions DISABLE TRIGGER application_setting_history_immutable;
ALTER TABLE application_settings DISABLE TRIGGER application_setting_update;
DELETE FROM application_setting_revisions
  WHERE setting_key IN ('visibility.relatives_generations', 'visibility.family_line_generations');
DELETE FROM application_settings
  WHERE setting_key IN ('visibility.relatives_generations', 'visibility.family_line_generations');
ALTER TABLE application_settings ENABLE TRIGGER application_setting_update;
ALTER TABLE application_setting_revisions ENABLE TRIGGER application_setting_history_immutable;

ALTER TABLE application_settings DROP CONSTRAINT IF EXISTS application_settings_key_check;
ALTER TABLE application_settings DROP CONSTRAINT IF EXISTS application_settings_value_check;

ALTER TABLE application_settings ADD CONSTRAINT application_settings_key_check
  CHECK (setting_key IN (
    'calendar.max_invitees',
    'calendar.max_audience_persons',
    'calendar.max_audience_edges',
    'calendar.preview_ttl_minutes',
    'visibility.relatives_max_distance',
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
      ELSE jsonb_typeof(value) = 'number'
        AND (value #>> '{}') ~ '^[0-9]+$'
        AND (value #>> '{}')::numeric >= 1
        AND (value #>> '{}')::numeric <= CASE setting_key
          WHEN 'calendar.max_invitees' THEN 100
          WHEN 'calendar.max_audience_persons' THEN 1000
          WHEN 'calendar.max_audience_edges' THEN 10000
          WHEN 'calendar.preview_ttl_minutes' THEN 10
          WHEN 'visibility.relatives_max_distance' THEN 12
          WHEN 'linking.sampleReviewDeadlineDays' THEN 30
        END
    END
  );

ALTER TABLE persons DROP COLUMN show_in_family_line;

-- Uses by members in a tree mean nothing to the previous version.
DELETE FROM family_code_uses WHERE account_person_id IS NOT NULL;
ALTER TABLE family_code_uses DROP COLUMN account_person_id;

-- Only the marriages this migration verified go back; what an admin verified afterwards stays.
UPDATE spouse_links SET confidence = 'UNVERIFIED', provenance = NULLIF(provenance - 'verifiedByMigration', '{}'::jsonb)
  WHERE provenance ? 'verifiedByMigration' AND confidence = 'VERIFIED';
