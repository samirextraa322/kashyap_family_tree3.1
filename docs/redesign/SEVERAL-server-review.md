# SEVERAL independent server review fixes

Branch: `agent/SEVERAL`. No commit, push, install or deployment. `FAMILY_SEVERAL_ENABLED` remains off by default.

## Fixes

1. **Confirmations scoped to the request's family (P1)** — `confirmation-older-sql.ts` and `FamilyAddService.allowedInTree` now restrict the `earlier` rejected/objected history check to requests whose target person shares the current target person's `family_id`.
2. **Isolated family picture storage (P1)** — Family pictures use the dedicated bucket/prefix `private-family-pictures` (local directory `family-pictures/`), which the released server rejects. `MediaStorageService`, `ImageDerivativesService`, `MediaInventoryService`, and `ProfileService` (upload, failed-upload cleanup, read, retirement, deletion queue) support it with the same access, cleanup and retention rules as `private-profiles`.
3. **Follows always store source family (P2)** — `NotificationFollowsService.create` always derives and stores `family_id` from the person or branch (including while switched off) and updates `family_id = EXCLUDED.family_id` on conflict retries. Migration 171 installs the `notification_follows_source` trigger (`BEFORE INSERT OR UPDATE`) so version-57 inserts and retries also derive and repair `family_id` (raising `23514` on a mismatched explicit family).
4. **Short-locked, split migrations 171–173 (P2)** — Migrations through 170 are untouched. Backfills and concurrent index builds/constraint validations live in `database/backfills/` and run separately in autocommit mode, repeatable until update counts hit zero.
5. **Decision 30 retained content (P2)** — With several families enabled, `community-audience.ts` and `calendar-eligibility.ts` resolve retained posts (plus their comments and media) and family events through the immutable `source_actor->>'personId'` in the content's `family_id` after the author leaves, preserving private-branch walls while granting the departed account no access.

## Neighbour fixes

- `family-add.service.ts`: `assertUnderLimit`, `addMyBirthDate` pending-request routing, and `confirm` recent-confirmed count now filter `genealogy_change_requests` by the selected family via `selectedContentFamilySql(requestFamilySql('r'))` (empty when switched off).
- `waiting-additions.service.ts`: `replayExisting`, `lockChain`, and `mine` now filter by the selected family.
- `calendar/birthday.service.ts`: `resolveRecipients` now requires `f.family_id` to match the request place when several families is enabled.
- `database/backfills/171_family_notices.sql`: added `IS NOT NULL` guards on source `family_id` in the three `audit_outbox` batches so repeated runs always terminate with zero updated rows.

## Migration locks (v57 compatible before, during and after)

All three migrations wrap metadata DDL in `SET LOCAL lock_timeout = '2s'` and `SET LOCAL statement_timeout = '5s'` (single `DO $schema$` block in 171 and 173 so total metadata work is bounded to 5s). No historical row scans or blocking index builds run inside migration transactions.

| Migration / Script | Tables locked | Lock mode | Max hold / wait |
| --- | --- | --- | --- |
| `171_family_notices.sql` | `notification_follows`, `families` | `ACCESS EXCLUSIVE` (`ADD COLUMN`, `NOT VALID` FK) & `SHARE ROW EXCLUSIVE` (trigger / FK ref) | Metadata only (ms); wait ≤ 2s, total ≤ 5s |
| `database/backfills/171_family_notices.sql` | `notification_follows`, `audit_outbox`, `notification_inbox` | Row-level `FOR UPDATE SKIP LOCKED` in batches of 500 | Per-batch ms; wait ≤ 2s, stmt ≤ 5s |
| `database/backfills/171_family_notices_indexes.sql` | `notification_follows` | `SHARE UPDATE EXCLUSIVE` (`CREATE INDEX CONCURRENTLY`, `VALIDATE CONSTRAINT`) | Non-blocking for reads/writes; wait ≤ 2s, stmt ≤ 30s |
| `172_database_jit.sql` | None (database default via `ALTER DATABASE ... SET jit = off`) | No user table locks | Wait ≤ 2s, stmt ≤ 5s |
| `173_family_picture_place_version.sql` | `families`, `media_assets`, `user_accounts`, `persons`, `claim_evidence_attachments`, `change_request_evidence_attachments`, `profile_claims`, `family_code_join_requests`, `relative_invitations` | `ACCESS EXCLUSIVE` (`ADD COLUMN`, `NOT VALID` FK) & `SHARE ROW EXCLUSIVE` (triggers / FK refs) | Metadata only (ms); wait ≤ 2s, total ≤ 5s |
| `database/backfills/173_family_picture_indexes.sql` | `media_assets`, `families` | `SHARE UPDATE EXCLUSIVE` (`CREATE INDEX CONCURRENTLY`, `VALIDATE CONSTRAINT`) | Non-blocking for reads/writes; wait ≤ 2s, stmt ≤ 30s |
