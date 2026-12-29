# Home First-View Loading Inventory

Measured from `main()` to the last visible Home card on `kft-JOIN` (`apps/mobile`), before any preloading change.

## Every request, store read, and image in order (before)

| # | Stage / caller | Kind | Target | Waits for |
| --- | --- | --- | --- | --- |
| 1 | `main()` | HTTP | `GET /health` (`wakeServer`, unawaited) | Nothing (starts at launch) |
| 2 | `main()` | Prefs | `display_theme` (`SharedPreferencesAsync`, 2 s timeout) | Nothing (parallel with #3) |
| 3 | `main()` | Prefs | `opening_local_date` (`OpeningSession.read`, 2 s timeout) | Nothing (parallel with #2) |
| 4 | `KashyapApp.initState()` | Prefs | `display_language` | `runApp` |
| 5 | `KashyapApp._restoreSession()` | Secure store | `SessionStore.read()` | `runApp` |
| 6 | `GenealogyApiService.restoreSession()` | Secure store | `lastSeen.get('/profile/me')` | #5 |
| 7 | `GenealogyApiService.restoreSession()` | HTTP | `POST /auth/native/refresh` (background if #6 hit, **blocks** if #6 missed) | #6 |
| 8 | `OpeningCurtain.didChangeDependencies()` | Image | `assets/heritage/app_icon.png` (decoded at natural size) | First frame |
| 9 | `AuthenticatorScreen._open()` | Secure store | `lastSeen.get('/auth/mfa/status')` | #7 (if cold) or #6 (if warm) |
| 10 | `AuthenticatorScreen._open()/_load()` | HTTP | `GET /auth/mfa/status` (background if cached `required: false`, **blocks** otherwise) | #9 |
| 11 | `PersonalProfileGate._load()` | Secure store | `lastSeen.get('/profile/me')` | #10 (if cold) or #9 (if warm) |
| 12 | `PersonalProfileGate._load()` | HTTP | `GET /profile/me` (background if cached & done, **blocks** otherwise) | #11 |
| 13 | `PersonalProfileGate._checkWaitingCodeJoin()` (unlinked only) | HTTP | `GET /capabilities` -> `GET /family-code-join/me` | #12 (`UNLINKED`) |
| 14 | `PersonSearchScreen.initState()` | HTTP | `GET /genealogy/search?page=1&limit=20` | #12 |
| 15 | `PersonSearchScreen._loadUnread()` | HTTP | `GET /chat/conversations` | #12 |
| 16 | `PersonSearchScreen._loadUnreadNotices()` | HTTP | `GET /notifications?limit=1` | #12 |
| 17 | `HomeDashboard._startWithSavedProfile()` | Memory peek | `lastSeen.peek('/profile/me')`, `lastSeen.peek('/genealogy/people/$id')` | `HomeDashboard` mount |
| 18 | `HomeDashboard._loadProfile()` | HTTP | `GET /profile/me` (**duplicate** of #12!) | `HomeDashboard` mount |
| 19 | `HomeDashboard._loadDates()` | Secure store | `lastSeen.get('/calendar/events')`, `lastSeen.get('/life/birthdays/upcoming?days=30')` | `HomeDashboard` mount |
| 20 | `HomeDashboard._loadDates()` | HTTP | `GET /life/birthdays/upcoming?days=30` | `HomeDashboard` mount |
| 21 | `HomeDashboard._loadDates()` | HTTP | `GET /calendar/events` | `HomeDashboard` mount |
| 22 | `HomeDashboard._loadRemembrances()` | HTTP | `GET /capabilities` -> `GET /life/shraddha/upcoming` | `HomeDashboard` mount + #13/`capabilities` |
| 23 | `HomeFeedController.loadLinkRequests()` | Secure store + HTTP | `lastSeen.get` + `GET /genealogy/link-requests?relations=all` | `HomeDashboard` mount |
| 24 | `HomeFeedController._loadToConfirm()` | HTTP | `GET /change-requests/to-confirm` | `HomeDashboard` mount |
| 25 | `HomeFeedController.loadInvitations()` | HTTP | `GET /relative-invitations` | `HomeDashboard` mount |
| 26 | `HomeFeedController.loadNewlyJoined()` | HTTP + Prefs | `GET /chat/newly-joined` + `home_tree_gap_dismissals_v1` | `HomeDashboard` mount |
| 27 | `HomeElderStoryCard._load()` | HTTP | `GET /elder-answers/home` | `HomeDashboard` mount |
| 28 | `HomeDashboard._loadSoloFamily()` | HTTP | `GET /families/mine` | **#18** (`GET /profile/me`) |
| 29 | `HomeDashboard._loadProfile()` (linked) | HTTP | `GET /genealogy/people/{personId}` | **#18** (`GET /profile/me`) |
| 30 | `HomeDashboard._loadProfile()` (unlinked) | HTTP | `GET /relative-invitations/progress` -> `GET /claims/mine?paged=true` -> `GET /notifications/push-registration` | **#18** (`GET /profile/me`) |
| 31 | `HomeFeedController.loadFeed()` | Prefs | `home_tree_gap_dismissals_v1` (re-read) | **#29** (`getPerson`) |
| 32 | `HomeFeedController._loadPostsPage()` | Secure store + HTTP | `lastSeen.get` + `GET /community/posts?limit=2` | **#29** (`getPerson`) |
| 33 | `HomeFeedController._loadCulture()` | Secure store + HTTP | `lastSeen.get` + `GET /cultural/content/published` | **#29** (`getPerson`) |
| 34 | `HomeFeedController._loadTree()` | HTTP | `GET /genealogy/people/{personId}/tree?ancestorGenerations=2&descendantGenerations=2` | **#29** (`getPerson`) |
| 35 | `HomeFeedController._loadElderQuestion()` | HTTP | `GET /cultural/content/questions/this-week` | **#29** (`getPerson`) |
| 36 | `PostAudienceChoice.load()` | HTTP | `GET /community/audience` | **#29** (`getPerson`) |
| 37 | `ServerElderQuestionSource` | HTTP | `GET /elder-answers/elders` (and optional `?skip=...`) | **#35** (`questions/this-week`) |
| 38 | `HomeDashboard._loadReviewCount()` (admins only) | HTTP | Review queue + waiting code joins (`GET /capabilities` -> admin code joins) | **#28** + post-frame |
| 39 | `PageHeader._Mountains` | Image (asset) | `assets/heritage/header_morning.webp` or `header_evening.webp` | `HomeDashboard` first paint |
| 40 | `EventFace` (puja event only) | Image (asset) | `assets/heritage/temple_cut.webp` | #21 (event title rendered) |
| 41 | `OurRootsCard` | Image (asset) | `assets/heritage/village.webp` | `HomeDashboard` scroll/paint |
| 42 | `PersonAvatar` (birthday hero, close family, post author) | Disk/HTTP + Image | `PhotoDiskCache` / `GET /genealogy/people/{id}/photo` | #20 / #29 / #32 |
| 43 | `CommunityPostPhoto` (first news post) | Disk/HTTP + Image | `PhotoDiskCache` / `GET /community/posts/{postId}/media/{assetId}?variant=thumbnail` | #32 (`posts?limit=2`) |
| 44 | `ArticleThumbnail` (culture card of day) | Disk/HTTP + Image | `PhotoDiskCache` / `GET /cultural/content/published/{id}/picture?variant=thumbnail` | #33 (`cultural/content/published`) |

## Why cards popped in one after another (before)

1. **Serial auth/profile waterfall on cold cache**: `refresh` -> `mfa/status` -> `profile/me` (`PersonalProfileGate`) -> duplicate `profile/me` (`HomeDashboard`) -> `people/{id}` -> `posts`/`culture`/`tree`/`questions/this-week` -> `elders` = **6-7 serial HTTP rounds (1,800-2,100 ms at 300 ms/answer)**, plus image round trips.
2. **Duplicate `GET /profile/me`**: `PersonalProfileGate` and `HomeDashboard` each requested it independently.
3. **Feed waited for `getPerson(id)`**: `/community/posts?limit=2`, `/cultural/content/published`, `/tree`, `/questions/this-week`, and `/community/audience` did not start until after BOTH `getMyProfile()` and `getPerson(id)` completed (2 wasted rounds = 600 ms even when `personId` was already known).
4. **Warm cache only peeked profile + person**: `Coming up` dates, `Needs your reply` link requests, `Family news` posts, `Culture`, and `Tree` all waited for async `lastSeen.get(...)` instead of synchronous `lastSeen.peek(...)` on Frame 1.
5. **Images decoded after mount**: `header_morning.webp` / `header_evening.webp`, brand logo size, first faces, and first news picture were not prefetched/decoded during the opening animation's still moment.
6. **Opening animation released before Home was ready**: when `HomeDashboard` was mounted (even empty), `OpeningCurtain` finished at 1.8 s while requests were still travelling, so cards popped in after the curtain lifted.

## Target after preloading

- **Round 1 (parallel, as soon as a usable session token exists)**: `GET /auth/mfa/status` + `GET /profile/me` + `GET /capabilities` (one shared result each; no duplicate `/profile/me`).
- **Round 2 (parallel, only when `mfa` allows AND profile is onboarded & linked — never for signed-out, ended, incomplete, or unlinked/half-approved accounts)**: `people/{id}`, `birthdays/upcoming`, `calendar/events`, `link-requests`, `change-requests/to-confirm`, `relative-invitations`, `chat/newly-joined`, `families/mine`, `community/posts?limit=2`, `cultural/content/published`, `tree`, `elder-answers/home`, `questions/this-week`, `community/audience`, and `life/shraddha/upcoming` (if enabled).
- **Round 3 (optional)**: `GET /elder-answers/elders` only when `questions/this-week` returned a question, plus thumbnail fetches for visible faces / first post photo.
- **Total serial rounds for core first view**:
  - Cold cache (with usable token / after refresh): **2 rounds (600 ms)** instead of 6 rounds (1,800 ms) — **3x faster** (with refresh before Round 1: **3 rounds = 900 ms** instead of 6-7 rounds = 1,800-2,100 ms).
  - Warm cache: **Frame 1 shows cached profile, family, dates, link requests, posts, culture, and tree immediately** via `lastSeen.peek`, then refreshes in place.
- **Opening hold**: `OpeningCurtain` may hold its still moment (`holdTime`: 0.94 lamps / 0.96 line) until Home's first view is ready, **at most 2.5 s after the first frame in total**; with everything ready it does not wait at all.

## Measured numbers (pretend server, 300 ms per answer)

| Metric | Before | After |
| --- | --- | --- |
| Serial HTTP rounds (cold cache, usable token) | **6 rounds** (`profile/me` x2 -> `people/{id}` -> `posts`/`culture`/`tree`/`questions` -> `elders` + earlier `mfa/status`) | **2 rounds** (Round 1: `mfa/status` + `profile/me` + `capabilities`; Round 2: all 15 linked Home requests in parallel) |
| Serial HTTP rounds (cold cache, incl. `refresh`) | **7-8 rounds** (2,100-2,400 ms) | **3 rounds** (~900 ms) |
| Duplicate `GET /profile/me` on cold open | **2 requests** (`PersonalProfileGate` + `HomeDashboard`) | **1 request** (shared via `HomePreloader`) |
| Duplicate `GET /auth/mfa/status` | Separate gate request | **1 request** (shared via `HomePreloader`) |
| Complete core first view (pretend 300 ms server, usable token) | ~1,800 ms (6 x 300 ms) | **615 ms** (measured by `test/home_loading_test.dart`, 16 requests in 2 parallel rounds) |
| Warm cache Frame 1 | Only `profile/me` + `people/{id}` peeked; dates, links, news, culture, tree waited for async reads | `profile/me`, `people/{id}`, `calendar/events`, `birthdays` (if < 1 day old), `link-requests`, `posts?limit=2`, `culture`, `tree` all peeked synchronously |
| Opening hold cap | Did not wait for Home data | Waits at `holdTime` only while linked Home core first view is loading, at most **2.5 s after first frame in total**; **0 ms wait** when already ready |
| JSON payloads > 20 KB | Decoded synchronously on UI isolate | Decoded via `compute()` (`lib/services/json_decode.dart`) |
| UI updates while opening moves | Immediate `setState` as each answer arrived | Deferred via `HomePreloader.canApplyResults` until the still moment or after the opening ends |


## Several-family Home source update (unexecuted, 29 December 2026)

With the existing several-family capability and more than one live directory place, the preload request list asserted by `several_family_home_test.dart` is `/auth/mfa/status`, `/profile/me`, `/capabilities`, `/families/mine`, `/me/home?limit=20` (five requests). The aggregate replaces the legacy dates, requests, posts, tree, culture, elder and audience loaders. The parent Home header reads the same aggregate unread values rather than adding `/notifications?limit=1` and `/chat/conversations`. Existing directory/capability answers are shared; no new discovery route is used. Aggregate decoding uses the existing large-JSON path, and network results wait for the opening's still moment before drawing.

Capability-off and one-family cases assert the complete former 16-request multiset, including every path and query. An advertised capability with a missing aggregate route necessarily adds its one 404 probe before using the existing loaders; a genuinely older server with no capability uses the original list without that probe. These are source-level assertions, not new measured timings: Flutter execution was refused by read-only SDK engine-cache writes. The earlier timing table remains historical and has not been revalidated for this change.

Pending owner verification from `apps/mobile` (sequential commands; no installation):

```bash
TMPDIR="$HOME/.cache/kft-flutter-tmp" ~/.cache/kft-heavy.sh ~/.cache/kft-flutter/flutter/bin/flutter analyze --no-pub --suppress-analytics
TMPDIR="$HOME/.cache/kft-flutter-tmp" ~/.cache/kft-heavy.sh ~/.cache/kft-flutter/flutter/bin/flutter test --no-pub --suppress-analytics --concurrency=1 --reporter=failures-only --dart-define="UI_SNAPSHOT_DIR=$HOME/.cache/kft-jest-cache/app4" test/several_family_home_test.dart test/home_loading_test.dart test/last_seen_test.dart test/ux1_family_app_test.dart test/design1_family_home_test.dart test/back_arrow_guard_test.dart test/keyboard_guard_test.dart test/theme_guard_test.dart test/language_preference_test.dart
```
