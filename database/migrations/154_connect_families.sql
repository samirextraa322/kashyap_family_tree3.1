-- FAMILIES step 6 (docs/20-Many-Families-Plan.md): two families connect through a marriage.
--
-- Each family keeps its own records. One row here says which record of the one family is the same person as which
-- record of the other: a_person is b_spouse, and a_spouse is b_person. Nothing is copied or merged.
--
-- The previous server version keeps working: it is a new table that it never reads, and what it deletes takes the
-- rows about it along.

-- Give up rather than make everybody queue behind a long-running query; the server tries again when it restarts.
SET LOCAL lock_timeout = '10s';

CREATE TABLE family_connections (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_a UUID NOT NULL REFERENCES families(id),
  a_person_id UUID NOT NULL,
  a_spouse_id UUID NOT NULL,
  family_b UUID REFERENCES families(id),
  b_person_id UUID,
  b_spouse_id UUID,
  status VARCHAR(12) NOT NULL DEFAULT 'ASKED'
    CONSTRAINT family_connections_status_check CHECK (status IN ('ASKED', 'ANSWERED', 'DECLINED', 'WITHDRAWN', 'UNDONE')),
  -- Only the hash of the one-time code is kept.
  token_hash CHAR(64) NOT NULL CONSTRAINT family_connections_token_key UNIQUE,
  asked_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  asked_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at TIMESTAMPTZ NOT NULL,
  answered_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  answered_at TIMESTAMPTZ,
  -- The asker's "yes, that is them". A code can be forwarded, so an answer alone starts nothing. Until it is given,
  -- expires_at says by when it must be.
  confirmed_at TIMESTAMPTZ,
  -- The door opens then, or earlier when an admin of each side approves; never while either side objects.
  opens_at TIMESTAMPTZ,
  approved_a_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  approved_b_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  objected_a_at TIMESTAMPTZ,
  objected_b_at TIMESTAMPTZ,
  ended_at TIMESTAMPTZ,
  CONSTRAINT family_connections_two_families CHECK (family_a <> family_b),
  CONSTRAINT family_connections_answered_check CHECK (status <> 'ANSWERED' OR
    (family_b IS NOT NULL AND b_person_id IS NOT NULL AND b_spouse_id IS NOT NULL
      AND (confirmed_at IS NULL) = (opens_at IS NULL))),
  CONSTRAINT family_connections_unconfirmed_check CHECK (confirmed_at IS NOT NULL OR
    (opens_at IS NULL AND approved_a_by IS NULL AND approved_b_by IS NULL)),
  CONSTRAINT family_connections_a_person FOREIGN KEY (a_person_id, family_a) REFERENCES persons(id, family_id) ON DELETE CASCADE,
  CONSTRAINT family_connections_a_spouse FOREIGN KEY (a_spouse_id, family_a) REFERENCES persons(id, family_id) ON DELETE CASCADE,
  CONSTRAINT family_connections_b_person FOREIGN KEY (b_person_id, family_b) REFERENCES persons(id, family_id) ON DELETE CASCADE,
  CONSTRAINT family_connections_b_spouse FOREIGN KEY (b_spouse_id, family_b) REFERENCES persons(id, family_id) ON DELETE CASCADE
);
-- One open ask for a couple.
CREATE UNIQUE INDEX family_connections_one_ask_key ON family_connections (a_person_id, a_spouse_id) WHERE status = 'ASKED';
CREATE INDEX family_connections_family_a ON family_connections (family_a);
CREATE INDEX family_connections_family_b ON family_connections (family_b);
CREATE INDEX family_connections_asked_by ON family_connections (asked_by, asked_at);
