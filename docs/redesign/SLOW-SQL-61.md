# SLOW-SQL-61: Notifications Inbox & Calendar SQL Optimization

Working tree: `agent/SEVERAL` (released base v60); no commit, push, or install. Scope: `services/api`, `database`, `docs/redesign`.

## 1. Baseline measurements (`EXPLAIN (ANALYZE, BUFFERS, SETTINGS)`, `jit = off`)

Measured on local PostgreSQL (via `API_DIR=... ~/.cache/kft-heavy.sh ~/.cache/kft-pg/dbtest.sh`) with:
- **Tiny**: 6 people, 4 accounts, 20 notices, 2 events, 10 noise audit rows.
- **Realistic**: 60 people, 30 accounts, 300 notices of all kinds per reader (`WORKFLOW`, `EVENT`, `CHAT`, `BROADCAST`, `BIRTHDAY`, `REMEMBRANCE`), 20 events, direct + group chats, 2,000 noise audit rows.

### Pre-change timings (planning + execution separately)

| Dataset | `severalFamilies` | `page` (plan / exec / total) | `count` (plan / exec / total) | `lateClaimer` (plan / exec / total) | `directIds` | `postAnswers` | `calendarList` | `signin` | Inbox sum (plan / exec / total) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Tiny | `false` | 19.15 / 6.23 / **25.38** | 11.46 / 2.40 / **13.86** | 4.51 / 0.88 / **5.39** | 1.37 | 3.86 | 2.69 | 3.06 | **39.72 / 10.14 / 49.86 ms** (80% plan) |
| Tiny | `true` | 28.14 / 4.73 / **32.87** | 18.29 / 2.62 / **20.91** | 6.66 / 1.06 / **7.72** | 0.78 | 1.81 | 4.98 | 5.29 | **55.47 / 8.62 / 64.09 ms** (87% plan) |
| Realistic | `false` | 19.78 / 116.56 / **136.34** | 11.83 / 77.34 / **89.17** | 4.53 / 11.15 / **15.68** | 1.87 | 4.13 | 9.83 | 3.28 | **40.47 / 206.71 / 247.18 ms** |
| Realistic | `true` | 29.37 / 47.24 / **76.61** | 19.10 / 96.58 / **115.68** | 6.32 / 6.39 / **12.71** | 0.82 | 2.16 | 6.50 | 5.43 | **57.37 / 150.62 / 207.99 ms** |
| Realistic + private branch | `false` | 18.79 / 123.22 / **142.00** | 11.65 / 80.25 / **91.91** | 4.58 / 14.38 / **18.96** | 1.56 | 3.95 | 12.74 | 3.06 | **39.13 / 219.25 / 258.38 ms** |
| Realistic + private branch | `true` | 28.42 / 54.44 / **82.86** | 19.41 / 100.04 / **119.46** | 6.30 / 9.60 / **15.90** | 0.83 | 2.15 | 9.65 | 4.93 | **56.71 / 164.48 / 221.19 ms** |

### Root causes identified from EXPLAIN

1. **Planning time dominates tiny data (80–87%):** `NotificationInboxService.list()` ran two huge unnamed SQL statements containing all visibility predicates, re-planned on every request (39.7 ms tiny / `false`, 55.5 ms tiny / `true`).
2. **`inFamilySql` (`accountFamiliesSql`) re-executed per row** when `severalFamilies=false`: 154 loops in `page` (47.6 ms) + 154 loops in `count` (47.4 ms) + 20 loops in `lateClaimer` (6.3 ms) + 22 loops in `calendarList`.
3. **Nested loop on `chat_messages` in `count`** (`severalFamilies=true`): `LEFT JOIN chat_messages m ON n.category='CHAT' AND m.id=n.chat_message_id` discarded **26,604 rows** via Join Filter (~69 ms).
4. **Duplicate eligibility evaluation:** `page` executed `calendarNoticeEligibility()`, `birthdayNoticeStillValid()`, `broadcastEligibility()`, and `communityNoticeEligibility()` once inside `WHERE` and a second time inside projection subqueries/`LATERAL`.
5. **Unguarded `retainedWall` in `eventBranchVisible`** (`severalFamilies=true`): ran `hiddenPersonsSql()` 184 times per query even when no branch is private and `source_actor IS NULL`.
6. **Missing indexes:** no partial unread index on `notification_inbox`, no `(user_id, event_id, event_version)` index on `calendar_notification_recipients`, no active partial indexes on `event_invitations` by `invited_person_id` / `invited_user_id`.
7. **`readSignin` was already fast (3.1–5.4 ms):** left untouched.

## 2. Changes made

1. **Migration `177_slow_sql_indexes.sql` (+ `.down.sql`)** — ordinary transactional build (no `CONCURRENTLY`):
   - `idx_calendar_notice_user_event` on `calendar_notification_recipients(user_id, event_id, event_version)`
   - `idx_event_invitations_person_active` on `event_invitations(invited_person_id, event_id) WHERE revoked_at IS NULL AND invited_person_id IS NOT NULL`
   - `idx_event_invitations_user_active` on `event_invitations(invited_user_id, event_id) WHERE revoked_at IS NULL AND invited_user_id IS NOT NULL`
2. **Ordinary parameterised queries only:** removed `DatabaseService.queryPrepared` and the inbox named-statement path. Session-pooler sessions can be reassigned with a statement name still present (42P05); SQL also changes when several-family readiness changes. No statement names or prepared warm-call benchmark remain.
3. **`services/api/src/modules/notifications/notification-inbox.service.ts`:**
   - Kept `notificationVisibleSql()` exported unchanged (so `several-feed.service.ts` and `markRead`/`markUnread`/`markAllRead` are untouched).
   - Combined `page` and `unreadCount` in `list()` into **one** `WITH actor AS MATERIALIZED (...), visible AS MATERIALIZED (...), page AS (...), unread AS (...)` statement wrapped in `pureRequestRead(...)`, returning `unread_count` alongside the native-typed `page` rows (same snapshot, 1 connection instead of 2, exact agreement between page and unread count, stable cursor).
   - Joined `notification_inbox n ON n.recipient_user_id=$1` directly (pushes index condition instead of scanning all inbox rows).
   - Hoisted `families`, `active_families`, `notice_families`, `has_member_role`, and `has_private_branch` into `actor` CTE (evaluated once per query instead of per row).
   - Changed `chat_messages` join to `m.id = CASE WHEN n.category='CHAT' THEN n.chat_message_id END` (PK lookup; eliminates the 26,604-row nested loop) and reused `actor.active_families` in `chatFamilySql`.
   - Evaluated `calendarNoticeEligibility`, `broadcastEligibility`, `birthdayNoticeStillValid`, and `communityNoticeEligibility` **once** per matching row via `LEFT JOIN LATERAL` (short-circuited for non-matching categories).
   - Deferred `chat` JSON and `family_name` lookups to `page` (≤ 51 rows).
   - Uses `db.query(listSql, listParams)` inside `pureRequestRead`.
4. **`services/api/src/modules/calendar/calendar-eligibility.ts`**, **`calendar-late-claimer.ts`**, **`calendar.service.ts`**, **`broadcast-eligibility.ts`**, **`community-notice-eligibility.ts`**, **`birthday-eligibility.ts`**, **`shraddha-eligibility.ts`:**
   - Guarded `retainedWall` on `source_actor IS NULL OR NOT hasPrivate` so `hiddenPersonsSql` is skipped when no branch is private or `source_actor` is null.
   - Added optional `opts` overrides (`inFamily`, `hasPrivateBranch`, `actorActive`, `hasMemberRole`, `activeFamilyCheck`) keeping default positional signatures and predicates equivalent (the retained-source guard changes default SQL text).
   - Hoisted `families` and `has_private_branch` into `actor` CTE in `syncLateClaimerCalendarInbox` and `calendar.service.ts` `listEvents`.

## 3. Before / after comparison (`test/slow-sql-61.integration.spec.ts`)

Realistic family (60 people, 30 accounts, 300 notices/reader, 2,000 audit rows), warmed buffers:

| Query | `severalFamilies` | Old (plan + exec) | New unnamed (plan + exec) | Ratio (unnamed / old) | Buffer hits |
| --- | --- | ---: | ---: | ---: | --- |
| Inbox `page` + `count` | `false` | **261.68 ms** (153.31 + 108.37) | **31.21 ms** (6.23 + 24.98) | **0.12×** | 7,838 → 1,132 (-86%) |
| Inbox `page` + `count` | `true` | **116.85 ms** (70.05 + 46.80) | **42.82 ms** (12.37 + 30.45) | **0.37×** | 4,769 → 1,293 (-73%) |
| `calendar listEvents` | `false` | **8.67 ms** (2.15 + 6.52) | **3.28 ms** (2.13 + 1.15) | **0.38×** | — |
| `calendar listEvents` | `true` | **5.05 ms** (4.10 + 0.95) | **5.22 ms** (4.25 + 0.97) | 1.03× | — |

Byte-for-byte parity (`JSON.stringify` of all rows, `unreadCount`, and page 2 cursor) passed for all 5 readers (`ordinary`, `admin`, `halfApproved`, `blocked`, `minor`) with both `severalFamilies=false` and `severalFamilies=true`.

Relative speed test asserts `newAll.totalMs < (oldP.totalMs + oldC.totalMs) * 0.5` (passes at 0.12× and 0.37×; fails on the old code).

## 4. Builder verification (historical; database tests not rerun during review)

- Typecheck: `services/api` `tsc --noEmit -p tsconfig.json` — **PASS**.
- Builder previously reported migration up/down/up with four indexes. Reviewed migration now has three; manager must rerun database checks.
- Unit & architecture tests:
  - `test/architecture/*` (all 7 suites including `ratchets.spec.ts`), `speed-60.spec.ts`, `night-review-61.spec.ts`, `inbox-texts.spec.ts`, `notification-family-prefix.spec.ts`, `review-target.spec.ts`, `analytics.spec.ts`, `calendar-notification-time.spec.ts`, `chat-voice-messages.spec.ts` — **PASS** (`speed-60.spec.ts` and `night-review-61.spec.ts` updated for combined `unread_count` query).
  - Review changes only the two inbox cases in `several-shared-off-parity.spec.ts`: fixture answers, cursor, unread total, exact parameters, old=2/new=1 statements. Other comparisons stay exact. Both cases failed before removal with “Inbox must use ordinary parameterised queries”; both pass afterward. This is a service contract test with supplied rows, not database visibility coverage.
- Database tests (run one at a time):
  - `slow-sql-61.integration.spec.ts` — **PASS** (2/2)
  - `notification-inbox.integration.spec.ts` — **PASS** (7/7)
  - `speed-59.integration.spec.ts` — **PASS** (6/6)
  - `calendar-event-view.integration.spec.ts` — **PASS** (4/4)
  - `several-family-notices-export.integration.spec.ts` — **PASS** (15/15)
  - `calendar-late-claimer.integration.spec.ts` — **PASS** (2/2)
  - `several-privacy-controls.integration.spec.ts` — **PASS** (3/3)
  - `several-privacy-neighbours.integration.spec.ts` — **PASS** (12/12)
  - `several-privacy-released-apps.integration.spec.ts` — **PASS** (230/230)
  - `several-privacy-receipt-regression.integration.spec.ts` — **PASS** (2/2)
  - `calendar-visibility-plan.integration.spec.ts` — **PASS** (3/3)

## 5. Changed files

- `database/migrations/177_slow_sql_indexes.sql`
- `database/migrations/177_slow_sql_indexes.down.sql`
- `services/api/src/modules/calendar/birthday-eligibility.ts`
- `services/api/src/modules/calendar/calendar-eligibility.ts`
- `services/api/src/modules/calendar/calendar-late-claimer.ts`
- `services/api/src/modules/calendar/calendar.service.ts`
- `services/api/src/modules/calendar/shraddha-eligibility.ts`
- `services/api/src/modules/community/community-notice-eligibility.ts`
- `services/api/src/modules/notifications/broadcast-eligibility.ts`
- `services/api/src/modules/notifications/notification-inbox.service.ts`
- `services/api/test/night-review-61.spec.ts`
- `services/api/test/slow-sql-61.integration.spec.ts`
- `services/api/test/speed-60.spec.ts`
- `services/api/test/several-shared-off-parity.spec.ts`
- `docs/redesign/SLOW-SQL-61.md`

## 6. Review: old against new visibility

- `inFamily`: old `family IN (accountFamiliesSql(u.id))`; new `family=ANY(actor.families)` from the identical helper and same recipient ID. No family filtering, deduplication or status condition was added. NULL family remains rejected. With a selected place this is active membership in that place; without one it retains own-person, branch-role, first-family admin, entry-door and fallback rules.
- `active_families`: exactly the old active-membership EXISTS used for birthday, remembrance and chat, across all places of this account. It deliberately does not use the broader `families` fallback. `notice_families`: union of those active memberships and the same live WAITING code-join query (same issuer ownership, expiry, revocation and active-family checks). This retains half-approved workflow/broadcast notice access without granting content membership. Selected notice family filtering remains separate, including NULL notices.
- `has_private_branch`: old host-wall CASE checks **ACTIVE and private**, not every private row. Hoisted boolean has precisely that predicate globally; selected-family scope is still applied inside the wall. Inactive private branches never contributed. `hiddenPersonsSql` starts with active private families and active branch roots: without those it returns no rows. Blocks only remove household exemptions; they do not independently produce hidden people. Closed branches can hide living people in other branches of the same walled family. First ancestors and own records are exempt; verified household connections remain exempt unless blocked. `guardedAncestorsSql` is a separate edit-protection helper, not an extra source of inbox hiding. Cross-family connected-event and host-wall functions are unchanged.
- Retained source: old `NOT EXISTS(hidden person matching source_actor.personId)` is true for SQL NULL source_actor (comparison cannot match), and for no active private branches (empty hidden set). The new `source_actor IS NULL OR NOT has_private_branch OR NOT EXISTS(...)` is therefore equivalent, including source JSON with no personId. When any active private branch exists the original full wall is evaluated. This guard grants no independent blocked/connected-family exception.
- `actorActive=TRUE`: inbox actor CTE already requires exactly active, not suspended, not deleted. Each lateral recipient ID equals that actor. Late-claimer actor also enforces these plus claimed, unarchived Person and preferences. Calendar list does **not** replace activity with TRUE: its original audience predicate and separate Super Admin alternative remain, including the old Super Admin activity behavior. No new admin bypass, and no membership/person collapse across places.
- Event version, recurrence, invitation/RSVP, audience, broadcast membership/scope, moderation version/branch authority, birthday living/redaction/block, remembrance dates, post-answer IDs, hidden-account exemptions and chat participation/history/role/block predicates are retained. Lateral LIMIT 1 replaces EXISTS plus projection; recipient uniqueness prevents multiplying rows. No static visibility gain or loss was found.
- Page and unread derive from the same materialized visible rows in one statement. Windows group visible chats by conversation, newest first with ID tie-break; unread counts DISTINCT that same line key where any visible message is unread. Cursor and limit apply only to page, so unread messages older than the page (even under a read newest chat notice) still count once. Empty page retains the unread row. Previously page/count had separate READ COMMITTED snapshots; now both share one current statement snapshot. Hoisting is per statement, not a cache. Preflight direct IDs, post answers and hidden accounts are still separate reads, with the same pre-existing concurrency limitation.
- Calendar `listEvents`: one actor row per user, same accountFamilies helper, same wall and Super Admin alternative, identical recurrence/date/branch/audience filters, ordering and limits. Late-claimer: same actor prerequisites, invitation Person, version/outbox selection, existing-recipient exclusion and conflict handling. The reminders sync function and its call sites are unchanged; no reminder scheduling path was removed.

## 7. Migration 177 query mapping and review validation

- Dropped unread-only inbox index: combined `visible` must scan read AND unread recipient rows for page/chat grouping; unread is a CTE filter, so the base scan cannot use `WHERE read_at IS NULL`. Existing migration 015 page index serves the recipient scan.
- Keep `idx_calendar_notice_user_event`: late-claimer NOT EXISTS probes `existing_nr.user_id`, `event_id`, `event_version` together (old recipient primary key begins with outbox).
- Keep `idx_event_invitations_person_active`: late-claimer joins live invitations by the actor's claimed Person across events. Existing migration 075 index starts with event_id and cannot serve that person-first lookup as directly.
- Keep `idx_event_invitations_user_active`: event audience/connected-event invitation EXISTS and answered-RSVP reminder checks probe live invited_user_id with event_id; complements the person arm of the invitation OR. These are query applicability statements, not a claim the planner always selects an index on tiny tables.
- Review does not run database tests. Manager: `slow-sql-61.integration.spec.ts` (unnamed relative <0.5 limit retained), `notification-inbox.integration.spec.ts`, `speed-59.integration.spec.ts`, `calendar-event-view.integration.spec.ts`, `calendar-late-claimer.integration.spec.ts`, `calendar-visibility-plan.integration.spec.ts`, `several-family-notices-export.integration.spec.ts`, and `several-privacy-{controls,neighbours,released-apps,receipt-regression}.integration.spec.ts`; rerun migration 177 up/down/up with three indexes. Existing data/bench reports above are builder measurements, not fresh review measurements, and do not exhaust cross-family/block concurrency permutations.

Review validation: 18 unit/architecture suites, 113 tests PASS; API `tsc --noEmit -p tsconfig.json` PASS; `git diff --check` PASS. No database tests, installation, commit, push or merge. Existing unrelated untracked pnpm-store directory untouched. Branch remains `agent/SEVERAL`. Review corrections touch inbox service, parity unit test, benchmark integration test, migration 177 up/down and this document; the DatabaseService addition is completely reverted. No shared app.module/package/lock/workflow files changed.
