-- The old column cannot say "unknown", so going back fills the old default in again.
UPDATE persons SET gotra = 'कश्यप' WHERE gotra IS NULL;
ALTER TABLE persons ALTER COLUMN gotra SET DEFAULT 'कश्यप';
ALTER TABLE persons ALTER COLUMN gotra SET NOT NULL;
