-- FAMILY-FEED: who a post is for, one line a day about answers to it, and a switch for hearing about them.
-- Additive. Every existing post, and every post from an app that says nothing, stays for everyone in the app.

ALTER TABLE community_posts
  ADD COLUMN IF NOT EXISTS audience VARCHAR(12) NOT NULL DEFAULT 'EVERYONE'
    CONSTRAINT community_posts_audience_check CHECK (audience IN ('EVERYONE', 'RELATIVES'));

ALTER TABLE notification_preferences
  ADD COLUMN IF NOT EXISTS post_answers_enabled BOOLEAN NOT NULL DEFAULT TRUE;

-- Who answered a post (a heart or a comment) on which day in Nepal. Never shown: only counted, for the author.
CREATE TABLE community_post_answers (
  post_id UUID NOT NULL REFERENCES community_posts(id) ON DELETE CASCADE,
  answered_on DATE NOT NULL,
  user_id UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (post_id, answered_on, user_id)
);

-- At most one inbox line and one phone alert for each post and day; the key is what holds that.
CREATE TABLE community_post_answer_notices (
  post_id UUID NOT NULL REFERENCES community_posts(id) ON DELETE CASCADE,
  kind VARCHAR(5) NOT NULL CHECK (kind IN ('LINE', 'ALERT')),
  on_day DATE NOT NULL,
  outbox_id UUID NOT NULL UNIQUE REFERENCES audit_outbox(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (post_id, kind, on_day)
);
