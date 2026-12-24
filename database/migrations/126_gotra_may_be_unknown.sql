-- BUG-HUNT: gotra was NOT NULL with a default, so everybody added without one was recorded as कश्यप, also
-- spouses and in-laws whose gotra nobody had given. From here on unknown stays unknown.
-- Existing values are not touched: a true one cannot be told from a filled-in one.
-- The previous server version always writes a value itself, and its apps already read an empty gotra as "not given".
ALTER TABLE persons ALTER COLUMN gotra DROP DEFAULT;
ALTER TABLE persons ALTER COLUMN gotra DROP NOT NULL;
