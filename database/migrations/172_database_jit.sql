SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
-- Database defaults apply to new server connections, including pooled backends.
DO $migration$
BEGIN
  EXECUTE format('ALTER DATABASE %I SET jit = off', current_database());
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'Migration 172: database JIT default unchanged; database owner must apply the setting';
END
$migration$;
