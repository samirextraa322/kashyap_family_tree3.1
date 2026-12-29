# SEVERAL R15 — portal family context

Branch `agent/SEVERAL`; no commit, push, install, deployment or migration changes. The second-half revision adds local rights, family settings and the explicit capability field. The flag still defaults off; no environment switch was enabled. `/capabilities` adds `severalFamilies: true` only when configured on, retaining the exact off payload. The specified read-only `apps/mobile/lib/services/family_places.dart` does not exist in this checkout, so its parser could not be verified and no mobile source was changed.

## First-half historical notes (superseded where described below)

The portal validates `?family=<id>` against `/families/mine` before mounting pages. Only server-listed owner/admin/branch-admin places appear. Several require a choice; one shows its name. An unavailable explicit destination never falls back or reveals another name. Super Admin system routes say “System administration · No family”. Menu/copied links and programmatic destinations retain scope. Switching starts a new document, discarding old page state; edited forms receive the browser's unsaved-change warning. Selection never uses shared storage. With the capability absent/off, existing portal behaviour remains.

Transport pins `x-family-id` across renewal, rejects conflicting/missing scope, and refuses late responses/retries after account, scope or place-version changes. Account requests remain unscoped. Renewal rechecks the directory; version changes remount pages. Nested auth removes account roles from selected-family pages. Complete records-role controls need an explicit local assignment contract, never account-role inference.

Files: new boundary/helper, auth context, transport/outbox, layout, shell/header, calendar/culture draft keys, navigation callers in notifications/person/culture/branch pages, unit tests, browser cases and a mocked Playwright config. No API, manifest, lockfile, architecture baseline or `.github` changes.

Passed: ten focused unit tests, 15 existing permission-rule tests, seven architecture suites (25 tests), admin typecheck and production build. The header regression failed against HEAD's original transport (missing `x-family-id`), then passed on this implementation. The persisted-outbox regression also failed against the original outbox, then passed. `next lint` stops at ESLint setup: admin has no configuration; nothing was installed. Browser execution cannot bind the local Next server (`listen EPERM`). All heavy checks used `~/.cache/kft-heavy.sh`, sequentially.

GitHub must run nine new browser cases covering choice/two families, another tab, late response, unsaved form, unavailable rights, switch off, phone/single family, renewal and system pages, plus portal/shell/calendar/culture neighbours:
`node_modules/.bin/playwright test --config apps/admin/playwright.family.config.ts`.
Focused units: `node apps/admin/test/portal-family.test.cjs`. Existing permission tests run with `R15_RULES_ONLY=true` and the two `family-*-rules.spec.ts` files. The existing real-server `e2e/chat-outbox.spec.ts` and chat suites also need GitHub execution with the normal root Playwright configuration. Browser acceptance and complete R15 remain pending; this handoff authorizes no activation.

## R15 second-half revision: browser failures in b9c65280

1. admin-shell desktop (228): the boundary's initial loading page hid the legacy shell while an unmocked capabilities lookup was pending.
2. admin-shell mobile drawer (264): the same initial boundary gate hid the drawer before any positive capability answer.
3. admin-shell menu persistence (295): the same gate prevented the legacy current menu item from mounting.
4. admin-shell side-panel warning (317): the same gate prevented the legacy panel and its own dirty-form handler from mounting.
5. admin-shell cursor (369): the same gate prevented the legacy editable panel from mounting.
6. chat-outbox (21): on reload during refresh 503 the boundary hid the chat page, including its encrypted persisted queue; rows without familyId retain their original readable format.
7. family-branches capabilities error (278): the boundary replaced the page's original fail-closed error text with its own generic lookup error.
8. session-renewal refresh 503 (58): the initial boundary gate hid the existing page and reconnect notice while lookups could not complete.
9. session-renewal reconnecting tab (121): the same gate hid the reconnecting page and blocked observation of cross-tab recovery.
10. R15 edited form (64): native beforeunload requires browser user activation, which fill/selectOption did not establish; passive dirty-listener registration also left a first-edit race. The R15 case now clicks the editable field and waits for scope activation, while tracking installs before paint and captures page edits; cancellation restores the selector. Browser acceptance remains unverified.

The boundary renders legacy children synchronously until an explicit positive severalFamilies answer. After activation it waits for the first verified directory; subsequent lookup errors keep the last verified scope of this tab. The root Playwright configuration discovers all e2e/several-r15.spec.ts cases through its existing e2e testDir; GitHub's browser job runs that root configuration. No workflow change is needed. The standalone family config is a local convenience only.


## Second-half contract and privacy matrix

Enabled `/families/mine` adds `rights: {owner: boolean, admin: boolean, assignments: [{role, branchId}]}` to each place. Owner/admin use the live membership; assignments reuse the existing family-restricted `placeAssignmentsSql` result in the existing summary SELECT. No statement is added. Assignment roles include BRANCH_ADMIN, BRANCH_VERIFIER (records), COMMUNITY_MODERATOR and CULTURAL_HISTORIAN. Account-wide roles cannot fill absent local assignments. The portal preserves each assignment's branches and restricts record invitation controls to those branches. Missing rights grant no controls. Server write guards and transaction locks remain authoritative.

| Chosen place | Portal authority | Settings | Foreign-family effect |
| --- | --- | --- | --- |
| Local owner/admin | Family records and family tools; no system authority | Name and private picture | None |
| Branch admin/records role | Listed local role; record invitation controls require its listed branch | Refused | None |
| Moderator | Community/chat moderation | Refused | None |
| Culture editor | Culture pages and editor controls | Refused | None |
| No local assignment | No administration granted by account roles | Refused | None |
| Capability absent/off/error before activation | Existing shell and page-specific errors render immediately | No new settings menu | Existing behaviour |
| Lookup failure after verification | Last verified state of this tab | Server rechecks every write | No fallback family |

`/family-settings` uses the selected family only. Its private image is fetched with bearer authentication and no shared cache, then shown through a revocable object URL. JPEG/PNG/WebP, nonempty files, 10 MiB client limit; the existing server profile-photo pipeline remains responsible for magic bytes, scanner, crop, dimension and pixel limits. Set, replace and remove call the existing family picture routes. Name writes use the existing PATCH route; enabled first-family name writes now check the locked local membership, without borrowing account-wide administration or changing code-sharing policy. Plain refusals never expose raw server codes.

Legacy outbox ciphertext/schema are unchanged. Unplaced pre-R15 rows stay visible even after activation; the pump never guesses a family for them. Family-tagged rows remain invisible in another family. No IndexedDB upgrade or data rewrite is used.

The existing browser neighbour specs are unchanged. Only the R15 spec is extended for its new rights contract and activation timing; native-dialog interaction now establishes real browser activation. Root config discovery includes the R15 file; the standalone config documents that CI uses the root config. No `.github` edit is required or made.

## Revision verification and hand-off

Story R15; branch `agent/SEVERAL`; commit SHA: none (requested). Shared source changed: `packages/contracts/src/families.ts`, portal auth/permission helpers and session/outbox transport. No `app.module.ts`, manifests, lockfiles, architecture baselines, workflows or migrations changed.

Tests added: `services/api/test/several-r15.spec.ts`, `services/api/test/several-r15.integration.spec.ts`; extended portal-family units and R15 browser cases. Historical comparisons actually executed: original boundary SSR renders Loading instead of legacy content (one regression failure); original API has five failures for capability, first-family name membership and rights. The same current API tests pass; old outbox readability and family isolation pass current encrypted-storage unit coverage. Picture/name browser acceptance and real-database privacy remain unverified.

Passed: 18 portal units; 15 unchanged permission-rule cases; 9 API suites / 33 tests including all 7 architecture suites. Normal/strict API and admin typechecks passed. Contracts build through the prescribed npx/pnpm command failed with registry DNS EAI_AGAIN; no alternate build command or installation was attempted. Lint stopped at the repository's missing ESLint configuration prompt; nothing was installed/configured. Database runner attempted the R15 integration and R14 picture privacy files: read-only cache log plus EPERM connections prevented all 7 checks from executing successfully. No escalation or alternate database route was attempted.

Final admin production build passed, including `/family-settings`. The browser command using `apps/admin/playwright.family.config.ts` failed before any case ran: config.webServer exited 1. It was not retried through another host, port or runner. Native warning, UI picture flows and the ten browser regressions still need GitHub browser acceptance.

Files changed in this revision:

- `apps/admin/playwright.family.config.ts`
- `apps/admin/src/app/people/[id]/page.tsx`
- `apps/admin/src/components/AdminShell.tsx`
- `apps/admin/src/components/PortalFamilyBoundary.tsx`
- `apps/admin/src/components/family-branches/BranchGuard.tsx`
- `apps/admin/src/lib/chat-outbox.ts`
- `apps/admin/src/lib/family-admin.ts`
- `apps/admin/src/lib/nav-roles.ts`
- `apps/admin/src/lib/portal-family.ts`
- `apps/admin/src/lib/session.ts`
- `apps/admin/test/portal-family.test.cjs`
- `docs/redesign/SEVERAL-R15.md`
- `e2e/several-r15.spec.ts`
- `packages/contracts/src/families.ts`
- `services/api/src/modules/capabilities/capabilities.controller.ts`
- `services/api/src/modules/families/families.controller.ts`
- `services/api/src/modules/families/families.service.ts`
- `apps/admin/src/app/family-settings/page.tsx`
- `services/api/test/several-r15.spec.ts`
- `services/api/test/several-r15.integration.spec.ts`
