# SAFE-62 — Calm per-account write limits, Redis prefixes, and log redaction

Branch: `agent/SAFE-61` (no commit, no push, no migration, no new packages).

## 1. Shared per-account limiter (`services/api/src/redis/account-rate-limiter.service.ts`)

Exported from global `RedisModule`. Uses atomic Redis fixed-window Lua (`INCR` + `PTTL` + `PEXPIRE`) with a 150 ms deadline and a 5-second retry cooldown after Redis errors/timeouts, SHA-256-hashed account IDs, and an environment prefix (`<prefix>:rl:<bucket>:<sha256>`). Simultaneous chat sockets use an expiring sorted set (`<prefix>:ws:<sha256>`, 90 s lease, refreshed on the existing 30 s heartbeat, removed on close) so crashed processes never leave permanent slots.

When Redis is disconnected, rejects, times out, or returns malformed data:
- **Calm per-account limits** fall back to bounded in-memory counters (10,000-entry cap; socket fallback uses a local set) so honest relatives are never stopped.
- Logs one static warning (`ACCOUNT_RATE_LIMIT_REDIS_FALLBACK`) **at most once per minute**, with no error text, stack trace, key, or account ID.
- **Secret-guessing limits** (`GuessThrottlerStorage`, `FamilyCodesService`, `FamilyCodeJoinService`, `PasswordAuthService`, `EmailAuthService`, `OtpIngressGuard`) stay strict (fail-closed) as before.

## 2. Generous wedding-week defaults (`services/api/src/platform/config/app-config.ts`)

Every limit and window is configurable via environment variables and validated at boot:

| Bucket | Limit | Window | Env vars | Why a lively wedding week stays well under |
| --- | --- | --- | --- | --- |
| `uploads` | 600 | 3600 s | `RL_UPLOADS_LIMIT`, `RL_UPLOADS_WINDOW_SECONDS` | Room for large albums and voice notes, including retried upload intents. |
| `posts` | 120 | 3600 s | `RL_POSTS_LIMIT`, `RL_POSTS_WINDOW_SECONDS` | Room for 100 separate photo posts in one sitting (the current post model accepts one image). |
| `comments` | 120 | 3600 s | `RL_COMMENTS_LIMIT`, `RL_COMMENTS_WINDOW_SECONDS` | 2 congratulatory comments every minute for an entire hour. |
| `chatMessages` | 60 | 60 s | `RL_CHAT_MESSAGES_LIMIT`, `RL_CHAT_MESSAGES_WINDOW_SECONDS` | 1 message every second for a full minute; retries may count, but an authorized stored own message still succeeds when quota is exhausted. |
| `chatSignals` | 3600 | 60 s | `RL_CHAT_SIGNALS_LIMIT`, `RL_CHAT_SIGNALS_WINDOW_SECONDS` | 60 receipts/typing signals/sec, **shared between HTTP (`delivered`/`read`) and WebSocket (`delivered`/`read`/`typing`)**. |
| `chatGroups` | 20 | 3600 s | `RL_CHAT_GROUPS_LIMIT`, `RL_CHAT_GROUPS_WINDOW_SECONDS` | Covers splitting family, catering, music, travel, and photos several times over. |
| `invitesAndJoins` | 400 | 3600 s | `RL_INVITES_LIMIT`, `RL_INVITES_WINDOW_SECONDS` | Room for a tree editor to invite 200 relatives in one sitting. |
| `chatSockets` | 50 | 90 s lease | `RL_CHAT_SOCKETS_LIMIT` | Headroom for stale 90-second leases during frequent mobile network loss; configured cap remains shared across servers. |

Note on chat sockets: `ChatGateway` has **no message-send frame** (messages are sent over HTTP only). `delivered` and `read` call `ChatService.delivered`/`read`, and `typing` calls `AccountRateLimiterService.consume('chatSignals', ...)`, so HTTP and WebSocket share the exact same Redis counter. If a socket frame hits 429, the gateway sends `{ type: 'error', statusCode: 429, errorCode, retryAfterSeconds, message, messageNepali }` instead of disconnecting the member.

### Wired surfaces and idempotency
- **Uploads (`uploads`)**: `ProfileController` (`photo`, `claim-evidence`), `CalendarController` (`events/:id/photos`), `FamilyPictureController` (`POST`), `CulturalContentController` (`pictures`, `documents/prepared/picture`), `CommunityMediaService.upload` (after `clientUploadId` replay check), `CommunityReelService.upload` (after `uploadId` replay check), `ChatAttachmentUploadsService.createIntent` (once per upload intent), `ChatAttachmentsService.send` (after `clientMessageId` replay check).
- **Posts & comments (`posts`, `comments`)**: `CommunityService.createPost` and `CommunityService.addComment` (count before transaction, return authorized existing replays even at quota).
- **Chat messages (`chatMessages`)**: `ChatService.send` (count before opening the write transaction; authorization and existing replay handling before returning 429), `ChatAttachmentUploadsService.attach` (count before transaction; authorization and existing replay handling before returning 429), `ChatAttachmentsService.send` (after replay check), `FamilyCodeJoinController` (`requests/:id/chat`, `admin/requests/:id/chat`), `DistantJoinController` (`unplaced/me/chat`, `unplaced/:id/chat`).
- **Chat signals (`chatSignals`)**: `ChatService.delivered`, `ChatService.read` (both HTTP & WS), `ChatGateway` `typing`.
- **Chat groups (`chatGroups`)**: `ChatService.create` (`GROUP` and `FAMILY_BRANCH`), `ChatService.createEventGroup`. (Re-opening a `DIRECT` chat is not counted.)
- **Invitations & join requests (`invitesAndJoins`)**: `AccessInvitesController`, `PersonInvitationsController`, `RelativeInvitationsController`, `QrJoinMemberController` (`member/open`, `codes`), `ClaimsController` (`POST /claims`), `FamilyCodeJoinController` (`requests`), `DistantJoinController` (`invites`, `unplaced/invites`, `posts/:postId/invite`), `LinkRequestsController`.

## 3. Redis key prefix policy (`REDIS_KEY_PREFIX`)

`REDIS_KEY_PREFIX` (validated 1–64 chars `[A-Za-z0-9._:-]`) defaults to `DB_NAME`, then `DATABASE_URL` database name, then `kashyap-<NODE_ENV>`. Signed-in sessions live in PostgreSQL (`user_sessions`), not Redis, so prefixes never sign anyone out.

| Key family | Status | Reason |
| --- | --- | --- |
| `<prefix>:rl:<bucket>:<sha256>` | **Prefixed (new)** | SAFE-62 calm per-account counters. |
| `<prefix>:ws:<sha256>` | **Prefixed (new)** | SAFE-62 simultaneous chat socket leases. |
| `<prefix>:guess:<sha256>` | **Prefixed (updated)** | Added in SAFE-61 (not yet on real families; 60 s counters, no codes/sessions stored). `AppModule` passes `config.redisKeyPrefix` to `GuessThrottlerStorage`; optional empty default keeps `safe-61-redis.integration.spec.ts` compatible. |
| `chat:<namespace>:conv:*`, `chat:typing:<namespace>:*` | **Already prefixed** | Already isolated by `chatNamespace()` (SETTINGS-REVIEW finding 4); left untouched for rolling-deploy compatibility. |
| `otp:*` (cooldown, challenge, session, ratelimit) | **Left untouched** | Short-lived 60 s–5 min SMS OTP codes and `keys('otp:ratelimit:ip:*')` scan; prefixing mid-rollout would drop running codes while old/new servers overlap. |
| `email:cooldown:*`, `email:budget:*`, `email:account-budget:*`, `email:active:*`, `email:challenge:*` | **Left untouched** | Lua script deletes `'email:challenge:' .. previous`; prefixing mid-rollout breaks running 5-min codes and resets 1-hr resend budgets. |
| `email:pw:attempts:*`, `email:pw:change:*` | **Left untouched** | Prefixing mid-rollout resets active 15-min password lockouts. |
| `family-code:tries:account:*`, `family-code:tries:ip:*` | **Left untouched** | Prefixing mid-rollout resets active wrong-code guessing budgets. |
| `claims:creation-resolution:account:*`, `family-suggestions:ratelimit:ip:*` | **Left untouched** | Avoids resetting active windows mid-rollout; isolate environments via separate Redis DB/instances when running legacy keys together. |

## 4. 429 response shape and released apps 57–60 check

`AccountRateLimitException` returns HTTP `429` with:
- `statusCode`: `429`
- `errorCode`: `RATE_LIMIT_UPLOADS` / `RATE_LIMIT_POSTS` / `RATE_LIMIT_COMMENTS` / `RATE_LIMIT_CHAT_MESSAGES` / `RATE_LIMIT_CHAT_SIGNALS` / `RATE_LIMIT_CHAT_GROUPS` / `RATE_LIMIT_INVITES` / `RATE_LIMIT_CHAT_SOCKETS`
- `retryAfterSeconds`: integer `>= 1`
- `message`: short plain English
- `messageNepali`: short plain Nepali
- HTTP header `Retry-After: <seconds>` (`>= 1`) set globally by `AnalyticsExceptionFilter` for any 429 carrying `retryAfterSeconds`.

Checked in `apps/mobile/lib/`:
- **Chat** (`chat_outbox.dart`, `genealogy_api_service.dart`): `ChatSendFailure` keeps HTTP status `429`; `retryable` includes `429`. Queued text/voice messages stay in the outbox with the same `clientMessageId`, back off exponentially (up to 60 s), and show plain EN/NE waiting labels (`chatOutboxLabels`).
- **Posts** (`community_screen.dart`): `_Outgoing` keeps text, photo, and `clientPostId`; `friendlyError` maps `429` to plain EN/NE text (`Too many tries. Wait a little and try again.` / `धेरै पटक प्रयास भयो। केही समयपछि फेरि प्रयास गर्नुहोस्।`).
- **Comments** (`community_comments_screen.dart`): keeps `_text.text` and `_pendingCommentId`; `friendlyError` maps `429` to plain EN/NE text.
- **Photos** (`genealogy_api_service.dart` `communityMedia`, `event_photos_section.dart`): `communityMedia` throws `Exception('Community image request failed (429)')` so `failureStatus` extracts `429` and `friendlyError` shows plain EN/NE text; `uploadEventPhoto` goes through `requestJson` (`ApiRequestException(429, ...)`). Unsent uploads stay on screen.
- **Reels note** (`uploadCommunityReel`): throws `StateError(details['message'])`, which drops status `429`, so `friendlyError` ignores `StateError.message` and shows plain fallback text (`That did not work. Please try again.`) while keeping `_caption`, `_video`, and `_uploadId`. No words are lost and no raw error is shown, so `apps/mobile` was left untouched.

## 5. Legacy log redaction

Replaced raw error messages, stack traces, and echoed `Origin` values with static codes:
- `services/api/src/redis/redis.service.ts`: `REDIS_CLIENT_ERROR`, `REDIS_CONNECT_FAILED_PRODUCTION`, `REDIS_CONNECT_FAILED_DEGRADED` (also stopped echoing `err.message` in the thrown error).
- `services/api/src/database/bootstrap.service.ts`: `BOOTSTRAP_MIGRATION_FAILED`, `BOOTSTRAP_REFERENCE_SEED_FAILED`, `BOOTSTRAP_ADMIN_FAILED`.
- `services/api/src/database/migration.service.ts`: `MIGRATION_APPLY_FAILED file=<file>`, `MIGRATION_LOCK_RELEASE_FAILED`.
- `services/api/src/database/name-key-backfill.service.ts`: `NAME_KEY_BACKFILL_TICK_FAILED`, `NAME_KEY_BACKFILL_FAILED`.
- `services/api/src/database/repositories/genealogy-link.repository.ts`: `GENEALOGY_CYCLE_CHECK_FAILED`.
- `services/api/src/database/seed.command.ts`: `SEED_COMMAND_FAILED`.
- `services/api/src/database/backfill-name-keys.command.ts`: `NAME_KEY_BACKFILL_COMMAND_FAILED`.
- `services/api/src/main.ts`: `CORS_ORIGIN_NOT_ALLOWED` (instead of echoing attacker-supplied `Origin`).

(`database.service.ts` was already sanitized to `DATABASE_* sqlstate=...` in an earlier patch.)

## 6. Settings docs updated

- `render.yaml`: added `REDIS_KEY_PREFIX: kashyap-staging` and commented defaults for `RL_*`.
- `services/api/.env.example`: documented `REDIS_KEY_PREFIX` and all `RL_*` variables with defaults.

## 7. Validation

- **Typecheck** (via `~/.cache/kft-heavy.sh`):
  - `services/api`: `tsc --noEmit -p tsconfig.json` — **PASS** (0 errors).
  - `services/api`: `tsc --noEmit -p tsconfig.strict.json` — **PASS** (0 errors).
- **Unit & architecture suites** (via `~/.cache/kft-heavy.sh`, `--maxWorkers=1`, scratch `--cacheDirectory` because `/tmp/jest_rs` is read-only in sandbox):
  - `test/safe-62-rate-limits.spec.ts` — **PASS (12/12)** (two-server shared counters & socket leases, per-account isolation, environment prefix isolation including `GuessThrottlerStorage`, Redis-away fallback with at-most-once-per-minute static warning, HTTP/WS shared `chatSignals` counter, `clientMessageId` and `clientPostId` replay before consuming quota, `Retry-After: 1` header via `AnalyticsExceptionFilter`, plain EN/NE text for every bucket, static-code log redaction checks).
  - Neighbors & all 7 architecture suites (`safe-61-throttling`, `app-config`, `render-blueprint`, `settings-review`, `chat-socket-cap`, `chat-attachments.spec`, `chat-attachment-uploads.spec`, `test/architecture/*`) — **PASS (14/14 suites, 80/80 tests)**; no architecture baseline modified.
  - Touched-module neighbors (`chat.service.spec`, `chat-event-group.spec`, `chat-voice-messages.spec`, `community.service.spec`, `community-auto-publish.spec`, `access-invites.spec`, `claims.service.spec`, `claim-evidence-upload.spec`) — **PASS (8/8 suites, 75/75 tests)**.
- **Before-state proof:** Before SAFE-62, `AccountRateLimiterService`, `REDIS_KEY_PREFIX`, `RL_*`, `GuessThrottlerStorage` key prefixing, `AnalyticsExceptionFilter`'s `Retry-After` header for 429s, and the redacted static log codes did not exist; all 12 assertions in `safe-62-rate-limits.spec.ts` test those new behaviours and fail on the previous code. (Direct `git diff` / `git status` was refused by the sandbox because `.git` points outside this checkout; not bypassed.)
- **Not run here (left to manager / CI):**
  - `services/api/test/safe-62-redis.integration.spec.ts` (real Redis: two-server shared counters and socket leases)
  - Existing neighbors: `safe-61-redis.integration.spec.ts`, `chat-attachments.integration.spec.ts`
  - Flutter tests (not run; `apps/mobile` was verified by source read and left untouched)
  - `git status` / `git diff` (refused by sandbox: `.git` gitfile points to `/home/none/Documents/Jyphra_Projects/bansawali app/kashyap_family_tree/.git/worktrees/kft-WHO`)

```sh
API_DIR="$PWD/services/api" ~/.cache/kft-heavy.sh ~/.cache/kft-pg/dbtest.sh 'safe-62-redis.integration.spec.ts'
```


## Review repairs (1 January 2027)

Reviewed HEAD `1c1c8d7240c96bd58d5cb45dc0caba3cc835ef3a`, the job and builder rules in the assigned folder. No commit, push, merge, database test, installation or deployment. Work remains on `agent/SAFE-61`; existing untracked cache files were left alone.

### Repaired

1. **Extra database round trip per normal send (A).** Removed the standalone replay SELECT from chat send, upload attach, post creation and comment creation. Consume quota outside the write transaction; retain only a caught `AccountRateLimitException`, then use the transaction's existing authorization/replay checks before throwing it. No Redis wait is introduced inside a database transaction. Own stored retries succeed at quota, content conflicts remain conflicts, and changing the client ID does not bypass the account counter. These attempts may count more than once, as authorized in this review. `chat-event-card.spec.ts` is unchanged.
2. **Reload navigation race (B).** Added only `Not attached to an active page` to the existing recoverable error pattern. Both recovery and completion still require pathname `/login`; a closed page/browser error remains fatal. Unit regression exercises the pattern and checks the required URL assertions; browser e2e was not run.
3. **Fallback saturation bypass.** Previously, at 10,000 entries, even an existing over-quota account was treated as a newcomer and admitted. Existing counters are now enforced at capacity. Newcomers still fail open at capacity by design. The fallback socket account map now also has a 10,000-entry cap; beyond it a newcomer receives an untracked, releasable lease, preserving availability without map growth.
4. **Slow/full Redis latency.** Previously each stalled operation waited 1 second. The calm limiter now waits at most 150 ms and skips Redis probes for 5 seconds after an exception/timeout. Healthy operations retain one Redis round trip; this change does not remove that healthy-network cost. Guessing protection is unchanged. A timed-out command cannot be cancelled by Promise.race and may complete later; attempts can therefore be counted remotely as well as locally during an outage.
5. **Ordinary family activity hit the new defaults.** Raised upload/post/invitation/signal/socket defaults and synchronized `.env.example` and `render.yaml` comments with the table above. Regression scenarios cover 100 photo posts, 200 uploads, 200 invitations, 600 receipt signals and 20 reconnect leases. These are headroom examples, not a claim that every household traffic pattern is unlimited; environment overrides and existing route/IP throttles still apply.
6. **Half-approved chat retries and refusal order.** The family-code and unplaced-chat controllers now capture quota refusal outside the transaction and pass it to the existing service operation. Services perform request/counterpart/block authorization first. Only when quota refuses, look up an existing message scoped by conversation, sender and client ID; return that stored own result or throw 429 before message insertion. This adds no replay lookup to the normal success path, no Redis wait inside a transaction and no authority expansion. Existing conversation creation, where needed, is rolled back on quota refusal.

### Findings still requiring follow-up

- **Controller-level quota before service refusal remains on other routes.** Examples: person/relative/access invitations, calendar/family/profile/cultural uploads, group creation, and ordinary chat receipts. A request later refused by service authorization/validation can use quota, and an already-exhausted account can receive 429 instead of that service's 403/404. JWT/switch guards still precede these handlers. This review repairs the message/replay paths above; it does **not** claim the entire write surface now has correct refusal ordering or successful-actions-only accounting.
- **Reel replay oracle predates SAFE-62.** `CommunityReelService.upload` selects by caller-chosen post/upload ID without an author predicate, then returns `Upload ID is already in use` for another author's row. An absent ID follows a different path. Its new upload limit is after that lookup. Also, reel creation consumes only uploads, not the posts bucket. These remain unmodified findings; a complete fix must account for client-ID compatibility and collision handling, rather than merely hide the SELECT while leaving a distinguishable unique-key collision.
- **Prefix lifetime:** DB-derived defaults change when the database name or configuration source changes. Calm counters/socket leases start a new namespace; guessing counters also reset. Mixed prefixes during a rolling restart split quotas between old/new servers until old windows/leases expire. Pin the same explicit `REDIS_KEY_PREFIX` on all instances and retain it across database renames; changing it is not a transparent migration. Existing OTP/email/password/family-code keys remain unchanged, and PostgreSQL sessions are unaffected. No prefix migration was attempted.
- **Released apps:** source inspection reconfirms `ChatSendFailure.retryable` includes 429 and preserves the outbox row/client ID; community outgoing posts and comment drafts are retained on errors, with `friendlyError` mapping 429 to plain EN/NE copy. Upload intent creation retries can count again; the larger upload budget provides headroom. No Flutter edit, historical app binary test, or Flutter run was performed, so this is source-level evidence, not certification of every build 57–60.

### Regression evidence and validation

- Against HEAD source, the first regression run failed 6 cases: extra chat/post reads, attachment refusal ordering, reload race, full fallback counters and unbounded fallback sockets. Slow-Redis test separately failed with an outstanding 1-second timer at 200 ms. Five wedding/reconnect cases separately failed on the old defaults. All 8 limited-chat tests failed against the four original controller/service files (429 before authorization, no scoped retry recovery). Sources were restored after each before-state run.
- `safe-62-rate-limits.spec.ts` now also covers comment replay without a standalone read. This case was also run against HEAD community source and failed (429 instead of the stored comment); the repaired source was restored afterwards.
- Passed through `~/.cache/kft-heavy.sh`: **23 suites / 173 tests**, including both SAFE-62 suites, unchanged chat-event-card, chat send/voice/attachment neighbours, community neighbours, family-code join/review/decision/recovery, distant-placement authority, app-config, render-blueprint and all 7 architecture suites. No architecture baseline was refreshed.
- API `tsc --noEmit -p tsconfig.json` and `tsc --noEmit -p tsconfig.strict.json` both passed through the heavy-command wrapper. Browser e2e and database/Redis integration were not run, per review instructions. No tool was refused during this review; earlier refusals in section 7 are historical builder notes, not current validation.
- Manager database/Redis checks: `safe-62-redis.integration.spec.ts`, `safe-61-redis.integration.spec.ts`, `chat-attachments.integration.spec.ts`, `family-code-join.integration.spec.ts`, `family-code-join-surface.integration.spec.ts`, `distant-join.integration.spec.ts` (especially limited-chat authorization, replay, concurrent sends and rollback).

Files changed: `e2e/login-flow.spec.ts`, `render.yaml`, `services/api/.env.example`, `src/platform/config/app-config.ts`, `src/redis/account-rate-limiter.service.ts`, chat send/upload-attach, community service, family-code-join and distant-join controller/service pairs, two SAFE-62 unit suites, and this document. No package, migration, app module, lockfile or CI change.

## Follow-up status and one-test-server prefix rollout (1 January 2027)

**SAFE-62 remains incomplete.** This follow-up makes no controller/service change.
The eager quotas described above still charge requests subsequently refused with
400/401/403/404/409 and can hide service 403/404 behind 429. Invitation/join/claim/
link controllers, calendar/family/profile/cultural uploads, group creation and
ordinary receipts still need repair. The earlier message-path repairs establish
refusal ordering, not successful-actions-only accounting.

A safe repair must admit before committing writes, preserve all service
validation/authorization refusals at exhausted quota, return charged reservations
on transaction refusal (including concurrent permission changes), and do all
counting/returns outside database transactions. Returns must belong to the
original window so a slow refusal cannot decrement a new window. Merely moving
`consume()` after a write, into a transaction, or catching 429 in a controller
would not meet those requirements. No workaround or reservation framework was
introduced in this follow-up.

### Reels: deferred as allowed by the follow-up request

Keep reels compiled out and their switch off. The foreign-upload-ID oracle and
missing `posts` charge remain open. An author predicate alone would still leave
a distinguishable globally unique post-ID collision. A compatible caller-scoped
identity and collision/replay handling, with legacy retry and concurrent collision
tests, exceed a few-line repair. No reel behavior or capability was changed.

### Exact order for the single test server

**No server action is needed for this documentation-only follow-up.** No prefix
migration, Redis flush, database migration, session invalidation or waiting period
is required if the effective prefix is preserved. No deployment was performed.
For the eventual deployment of the existing SAFE-62 implementation:

1. Before changing configuration or database names, privately determine the
   running server's effective prefix: explicit `REDIS_KEY_PREFIX`, otherwise
   `DB_NAME`, otherwise the database name in `DATABASE_URL`, otherwise
   `kashyap-<NODE_ENV>`. Never print configuration, connection strings or secrets.
2. Retain any explicit prefix exactly. If none is set, pin `REDIS_KEY_PREFIX` to
   that same effective value in the deployment configuration. Do not substitute
   the example `kashyap-staging` unless it already equals the effective value.
   If the database name/configuration source will remain unchanged, pinning is
   preventative; preserving the existing namespace needs no data operation.
3. Stop the sole API instance and its background workers, then start replacement
   processes with that same pinned prefix. Avoid overlapping versions during this
   single-server rollout. Retain the prefix across later database renames.
4. Check health, sign-in, an authorized write and an authorized replay. PostgreSQL
   sessions and the unchanged legacy OTP/email/password/family-code keys need no
   conversion. Do not delete or flush them.

If a different prefix is proposed, retain the existing value instead. A prefix
change resets guessing protection as well as calm counters; it is a separate
migration. Stop/start alone does not preserve counters across that change.

### Database/Redis checks for the quota repair (not run in this follow-up)

Named existing checks: `safe-62-redis.integration.spec.ts`,
`safe-61-redis.integration.spec.ts`, `chat-attachments.integration.spec.ts`,
`family-code-join.integration.spec.ts`,
`family-code-join-surface.integration.spec.ts`, `distant-join.integration.spec.ts`.
Also add affected invitation, claim, link, event-photo, profile/family-picture,
cultural-picture and chat-group/receipt database regression cases for unchanged
quota on 400/401/403/404/409, neutral 403/404 for exhausted strangers, concurrent
revocation/rollback and original-window-only reservation returns. The named
existing suites are not proof those cases are already covered. Database/Redis
integration tests were not run, as requested. No behavior changed in this
follow-up, so no new behavior regression test or before-state failure is claimed.

Follow-up validation: through `~/.cache/kft-heavy.sh`, the two SAFE-62 unit suites
and all seven architecture suites passed (9 suites / 56 tests), and API
`tsc --noEmit -p tsconfig.json` passed. No database tests, commits, installations,
deployments or refused-tool bypasses. Only this document changed.
