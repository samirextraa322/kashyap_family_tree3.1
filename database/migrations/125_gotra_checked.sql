-- ADMIN-REAL: before migration 126 everybody added without a gotra was recorded as कश्यप. An admin can now say
-- such a value is right, without changing it. NULL: nobody has said so.
ALTER TABLE persons ADD COLUMN gotra_checked_at TIMESTAMPTZ;
