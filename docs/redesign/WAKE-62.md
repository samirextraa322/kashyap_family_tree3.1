# WAKE-62 — opening while the server sleeps

Corrections to the uncommitted mobile patch. No Flutter, analyzer, or Dart execution was performed; the manager owns those runs. No commit, push, install, server access, or feature flag change.

## Request rules

- Connection errors (including ClientException and SocketException for host lookup, unreachable network, refused/reset connections) fail immediately, as before. There are zero automatic connection retries, within the allowed maximum of two retries/four seconds. Offline relatives receive their existing saved-copy notice without a long sleeping-server wait.
- Only GET/HEAD 502/503/504 replies replay at three-second intervals. A request still awaiting headers can also wait within its budget. Other replies and connection/body errors stop the wait. Sign-in, code requests, verification, preview/join, invitations and other unkeyed writes are never automatically replayed by this wait.
- `_lastAnswer` / `_patience` remain: 80 seconds total if there has never been an answer or the last answer was over ten minutes ago; 20 seconds after a recent answer. Gateways do not mark the server awake. Response bodies retain a separate 20-second limit within the overall budget. Binary sends retain their existing 90-second allowance.
- Refresh alone uses the existing saved nextRefreshToken recovery contract. Concurrent refresh remains shared, and retries preserve the saved identity. Transport failures retain credentials; 401/403 retains existing session-end behavior.
- Service disposal cancels deadline, retry, short-notice, fuller-notice and body-wait timers synchronously. Late transport completions do not start another body wait after disposal.

## Saved pages and the shared line

Home now reads its disk copy independently of the pending multi-family/profile decision, then draws saved profile, feed/tree and dates before the server answers. The regression uses a new API instance sharing the previously warmed store, so it exercises disk restoration rather than an already populated in-memory cache.

Calendar already reads saved events before requesting fresh ones. Tree reads its saved tree before refresh. Chat opens saved conversations/profile before its requests and loads saved messages independently. Community keeps its admitted feed visible during refresh; it has no new disk cache. Notifications keep existing rows during reload; a first open still requires a response and has no disk cache. Existing privacy/session fences remain in place; saved content grants no permission.

One shared bilingual notice uses the short sentence at six seconds and replaces it at fifteen seconds with “This can take up to a minute. Please keep the app open.” (or the existing Nepali sentence). It does not block Back or taps. Sign-in/family-code local duplicate lines remain removed.

The busy sign-in Back test previously counted GET `/qr-join` and `/relative-invitations`, which the page asks on entry. Its counter now counts only POST `/auth/email/request`; duplicate taps still must produce exactly one code request. The page busy guard remains intact. The analyzer const hint was fixed.

## Verification hand-off

`git diff --check` passes. The original Home offline test was compared byte-for-byte with HEAD and is unchanged. Flutter/analyzer/tests were not run, per instruction. Regression failure evidence is static inspection only, not an executed red run: previous connection failures left retry timers; previous body waits could exceed 20 seconds; previous recent-answer waits could last 80 seconds; previous shared line never became the fuller sentence; Home disk restoration waited behind the network decision. Calendar visibility and single-send tests also protect existing behavior.

Focused files under `apps/mobile/test/`: `server_wait_test.dart`, `home_feed_test.dart`, `calendar_narrow_layout_test.dart`, `password_sign_in_test.dart`, `chat_outbox_test.dart`, `weak_internet_session_test.dart`.

Shared callers: `_send` serves ordinary API methods including requestJson/requestJsonLarge, profile/tree/calendar/community/notifications/chat/photo and push registration. `_rotateSession` serves restore and authenticated 401 recovery. Public signatures remain unchanged. Manager caller suites: `native_session_test.dart`, `native_session_race_test.dart`, `authenticated_request_session_test.dart`, `email_sign_in_test.dart`, `family_code_join_test.dart`, `native_push_inbox_router_test.dart`, `chat_outbox_api_test.dart`, `event_pictures_test.dart`, `community_screen_test.dart`, `tree_navigation_test.dart`, `chat_screen_test.dart`, `notification_inbox_navigation_test.dart`, `notification_chat_test.dart`, `chat_list_refresh_test.dart`.

The existing WAKE-62 chat outbox change continues treating 503 like 502/504, retaining its durable client identity and existing capped pauses. No unrelated files were changed; the pre-existing untracked Windows-style pnpm directory was left alone.
