UPDATE persons SET generation = 1 WHERE generation IS NULL;
ALTER TABLE persons ALTER COLUMN generation SET NOT NULL;
