# SEVERAL independent server review fixes

Branch: `agent/SEVERAL`. No commit, push, install or deployment. `FAMILY_SEVERAL_ENABLED` remains off by default.

## Follow-up review

1 January re-review: the Home and tree refused-history restrictions also changed disabled-mode predicates. Both now apply only when a family context is selected. Two new T15 regressions failed against the uncorrected working tree (2 failed / 11 passed), then passed after correction (13 passed). The previous unfinished D30 snapshot change remains in place and was inspected with its regression.

The prescribed database runner was attempted again for migration 171 and refused (read-only log path; database connection EPERM). It was not retried through another route. No Flutter, phone, installation, commit or push was attempted.

Found and corrected a D30 gap: released/off writers leave `source_actor` null. The leave transaction now snapshots those local posts and events before clearing the membership, without replacing existing sources or touching another family. The new unit regression failed on the builder's code (missing snapshot) and passed after the fix; the HTTP integration case also covers legacy rows.

Database verification was refused by the prescribed runner (read-only log path and EPERM connection). No alternative route was attempted. Migration concurrency, backfills, HTTP privacy and lifecycle integration checks therefore remain for CI. The released-mobile inventory covers 50–56 (51 failed); build 57 is absent, so full 50–57 compatibility is not established. Lock times below are configured statement/wait limits, not measured production durations.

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

## Migration lock design (v57 runtime compatibility remains unverified)

All three migrations wrap metadata DDL in `SET LOCAL lock_timeout = '2s'` and `SET LOCAL statement_timeout = '5s'` (single `DO $schema$` block in 171 and 173 so total metadata work is bounded to 5s). No historical row scans or blocking index builds run inside migration transactions.

| Migration / Script | Tables locked | Lock mode | Max hold / wait |
| --- | --- | --- | --- |
| `171_family_notices.sql` | `notification_follows`, `families` | `ACCESS EXCLUSIVE` (`ADD COLUMN`, `NOT VALID` FK) & `SHARE ROW EXCLUSIVE` (trigger / FK ref) | Wait ≤ 2s; metadata statement ≤ 5s; locks retained until transaction end |
| `database/backfills/171_family_notices.sql` | `notification_follows`, `audit_outbox`, `notification_inbox` | Row-level `FOR UPDATE SKIP LOCKED` in batches of 500 | Wait ≤ 2s; each statement ≤ 5s; actual duration unmeasured |
| `database/backfills/171_family_notices_indexes.sql` | `notification_follows` | `SHARE UPDATE EXCLUSIVE` (`CREATE INDEX CONCURRENTLY`, `VALIDATE CONSTRAINT`) | Non-blocking for reads/writes; wait ≤ 2s, stmt ≤ 30s |
| `172_database_jit.sql` | None (database default via `ALTER DATABASE ... SET jit = off`) | No user table locks | Wait ≤ 2s, stmt ≤ 5s |
| `173_family_picture_place_version.sql` | `families`, `media_assets`, `user_accounts`, `persons`, `claim_evidence_attachments`, `change_request_evidence_attachments`, `profile_claims`, `family_code_join_requests`, `relative_invitations` | `ACCESS EXCLUSIVE` (`ADD COLUMN`, `NOT VALID` FK) & `SHARE ROW EXCLUSIVE` (triggers / FK refs) | Wait ≤ 2s; metadata statement ≤ 5s; locks retained until transaction end |
| `database/backfills/173_family_picture_indexes.sql` | `media_assets`, `families` | `SHARE UPDATE EXCLUSIVE` (`CREATE INDEX CONCURRENTLY`, `VALIDATE CONSTRAINT`) | Non-blocking for reads/writes; wait ≤ 2s, stmt ≤ 30s |

Concurrent index scripts are repeatable after successful completion. An interrupted concurrent build can leave an invalid index; `IF NOT EXISTS` does not repair that index. Follow each script's documented concurrent-drop recovery before retrying. This interruption/recovery path and actual lock durations still require database verification. The 5s statement timeout does not bound a delayed COMMIT or idle transaction after the metadata statement finishes.

## 1 January verification

Normal and strict API typechecks passed through the required heavy-command wrapper. Architecture ran one file at a time: 7 files / 25 tests passed. Affected unit checks ran one file at a time: 13 files / 143 tests passed (168 total with architecture): `server-review`, `media-storage`, `several-family-content`, `several-shared-off-parity`, `several-feed`, `weak-signal-idempotency`, `birthday-policy`, `community.service`, `calendar-delivery`, `calendar-roster`, `calendar-proxy`, `chat-event-group`, `process-role`. `git diff --check` passed. The two new disabled-history regressions failed before the correction and passed afterward.

The prescribed migration-171 database run could not initialize PostgreSQL; both tests failed during connection setup, rather than exercising application behavior. No other database tests were attempted after that refusal, and no alternate database tooling was used. Migration 172/173, actual lock contention, backfill interruption/recovery, D30 HTTP lifecycle, private media retention, caller integration suites and released-app workflows therefore remain unverified in this sandbox. No Flutter applies to these server changes. Verdict: fixes are reviewable, but full job completion / release approval is blocked on database checks and the missing build-57 mapping.
