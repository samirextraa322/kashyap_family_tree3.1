# SAFE-62 — Calm per-account write limits, Redis prefixes, and log redaction

Branch: `agent/SAFE-61` (no commit, no push, no migration, no new packages).

## 1. Shared per-account limiter (`services/api/src/redis/account-rate-limiter.service.ts`)

Exported from global `RedisModule`. Uses atomic Redis fixed-window Lua (`INCR` + `PTTL` + `PEXPIRE`) with a 1-second deadline, SHA-256-hashed account IDs, and an environment prefix (`<prefix>:rl:<bucket>:<sha256>`). Simultaneous chat sockets use an expiring sorted set (`<prefix>:ws:<sha256>`, 90 s lease, refreshed on the existing 30 s heartbeat, removed on close) so crashed processes never leave permanent slots.

When Redis is disconnected, rejects, times out, or returns malformed data:
- **Calm per-account limits** fall back to bounded in-memory counters (10,000-entry cap; socket fallback uses a local set) so honest relatives are never stopped.
- Logs one static warning (`ACCOUNT_RATE_LIMIT_REDIS_FALLBACK`) **at most once per minute**, with no error text, stack trace, key, or account ID.
- **Secret-guessing limits** (`GuessThrottlerStorage`, `FamilyCodesService`, `FamilyCodeJoinService`, `PasswordAuthService`, `EmailAuthService`, `OtpIngressGuard`) stay strict (fail-closed) as before.

## 2. Generous wedding-week defaults (`services/api/src/platform/config/app-config.ts`)

Every limit and window is configurable via environment variables and validated at boot:

| Bucket | Limit | Window | Env vars | Why a lively wedding week stays well under |
| --- | --- | --- | --- | --- |
| `uploads` | 120 | 3600 s | `RL_UPLOADS_LIMIT`, `RL_UPLOADS_WINDOW_SECONDS` | 2 photos/voice notes every minute for a full hour (30–50 wedding album photos fit easily). |
| `posts` | 30 | 3600 s | `RL_POSTS_LIMIT`, `RL_POSTS_WINDOW_SECONDS` | One update every 2 minutes for an hour; typical members post a few times a day. |
| `comments` | 120 | 3600 s | `RL_COMMENTS_LIMIT`, `RL_COMMENTS_WINDOW_SECONDS` | 2 congratulatory comments every minute for an entire hour. |
| `chatMessages` | 60 | 60 s | `RL_CHAT_MESSAGES_LIMIT`, `RL_CHAT_MESSAGES_WINDOW_SECONDS` | 1 message every second for a full minute; retries with the same `clientMessageId` do not count again. |
| `chatSignals` | 180 | 60 s | `RL_CHAT_SIGNALS_LIMIT`, `RL_CHAT_SIGNALS_WINDOW_SECONDS` | 3 receipts/typing signals/sec, **shared between HTTP (`delivered`/`read`) and WebSocket (`delivered`/`read`/`typing`)**. |
| `chatGroups` | 20 | 3600 s | `RL_CHAT_GROUPS_LIMIT`, `RL_CHAT_GROUPS_WINDOW_SECONDS` | Covers splitting family, catering, music, travel, and photos several times over. |
| `invitesAndJoins` | 40 | 3600 s | `RL_INVITES_LIMIT`, `RL_INVITES_WINDOW_SECONDS` | Inviting a whole branch in one sitting. |
| `chatSockets` | 10 | 90 s lease | `RL_CHAT_SOCKETS_LIMIT` | Matches existing `MAX_SOCKETS_PER_MEMBER`, now shared across API servers instead of multiplied by server count. |

Note on chat sockets: `ChatGateway` has **no message-send frame** (messages are sent over HTTP only). `delivered` and `read` call `ChatService.delivered`/`read`, and `typing` calls `AccountRateLimiterService.consume('chatSignals', ...)`, so HTTP and WebSocket share the exact same Redis counter. If a socket frame hits 429, the gateway sends `{ type: 'error', statusCode: 429, errorCode, retryAfterSeconds, message, messageNepali }` instead of disconnecting the member.

### Wired surfaces and idempotency
- **Uploads (`uploads`)**: `ProfileController` (`photo`, `claim-evidence`), `CalendarController` (`events/:id/photos`), `FamilyPictureController` (`POST`), `CulturalContentController` (`pictures`, `documents/prepared/picture`), `CommunityMediaService.upload` (after `clientUploadId` replay check), `CommunityReelService.upload` (after `uploadId` replay check), `ChatAttachmentUploadsService.createIntent` (once per upload intent), `ChatAttachmentsService.send` (after `clientMessageId` replay check).
- **Posts & comments (`posts`, `comments`)**: `CommunityService.createPost` (after `clientPostId` check) and `CommunityService.addComment` (after `clientCommentId` check).
- **Chat messages (`chatMessages`)**: `ChatService.send` (after `clientMessageId` check, before opening write transaction), `ChatAttachmentUploadsService.attach` (after `clientMessageId` check), `ChatAttachmentsService.send` (after replay check), `FamilyCodeJoinController` (`requests/:id/chat`, `admin/requests/:id/chat`), `DistantJoinController` (`unplaced/me/chat`, `unplaced/:id/chat`).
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
