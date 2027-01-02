-- An event with a list of days has no date of its own: going back would lose every day, guest and answer.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM event_days) OR EXISTS (SELECT 1 FROM calendar_events WHERE has_days) THEN
    RAISE EXCEPTION 'Events with a list of days exist; migration 185 is not undone';
  END IF;
END $$;
DROP TABLE event_day_templates;
DROP TABLE event_day_program_reminders;
DROP TABLE event_day_answers;
DROP TABLE event_day_guests;
DROP TABLE event_days;
ALTER TABLE calendar_events DROP CONSTRAINT chk_calendar_events_date_validity;
ALTER TABLE calendar_events ADD CONSTRAINT chk_calendar_events_date_validity CHECK (
  date_bs IS NOT NULL OR starts_at IS NOT NULL OR
  (tithi_year_bs IS NOT NULL AND tithi_month_bs IS NOT NULL AND tithi_paksha IS NOT NULL AND tithi_number IS NOT NULL)
);
ALTER TABLE calendar_events DROP COLUMN manner, DROP COLUMN days_version, DROP COLUMN has_days;
