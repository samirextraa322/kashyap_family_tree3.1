-- Every audit append reads the newest chain entry while holding the chain lock. The existing
-- ascending index cannot serve "NULLS LAST, newest first", so that read sorted the whole log.
CREATE INDEX IF NOT EXISTS idx_audit_logs_chain_head
  ON audit_logs (chain_position DESC NULLS LAST, created_at DESC, id DESC);
