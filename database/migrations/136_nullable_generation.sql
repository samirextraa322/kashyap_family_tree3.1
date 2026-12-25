-- Allow persons.generation to be NULL when a person's generation cannot be determined
-- (for example, an imported person with no recorded parents and no spouse with a known generation).
ALTER TABLE persons ALTER COLUMN generation DROP NOT NULL;
