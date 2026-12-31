# PORTAL-59: Admin Portal UI/UX Review

Reviewer perspective: critical UI/UX expert and a 50-year-old family admin using the portal on a 390 px phone and on a laptop.
Scope reviewed: `apps/admin/src/**` and existing specs under `e2e/` (no server, dependency, rights, sign-in, or decision changes).
Visual constraints: English only, deep red `#A8182D` sparingly, generous white space, thin gold lines, slim icons, no outlines around cards, nothing blinks.

## Verification Limits

- Automated review with Playwright (`apps/admin/playwright.family.config.ts e2e/admin-shell.spec.ts`) could not start because the runner reported `http://127.0.0.1:3102/login is already used` in this environment (`playwright.family.config.ts` has no free-port setting, and root `playwright.config.ts` starts a live API requiring Postgres/Redis). No workaround was attempted.
- All findings below are grounded directly in source inspection and existing `e2e/` contracts. Live visual/390 px and 1280 px screenshot verification must be run in GitHub CI.

## Findings (most important first, 15 total)

1. **Approve and Reject / destructive buttons looked identical** — *Fixed*
   `apps/admin/src/components/ui/Button.tsx` rendered both `primary` and `danger` with the exact same solid `#A8182D` background. On `/change-requests` (`Yes, approve` beside `No, reject`), `/claims` (`Approve` beside `Reject`), and `/map` (`Save household locality` beside `Withdraw map consent`), a tired admin on a phone could easily tap the opposite action.
   - Change: `danger` now uses soft blush (`bg-[#F9ECED]`, `text-[#8A1224]`, subtle `#D9A1AA` hairline) so destructive actions are clearly separated from solid deep-red primary actions while using deep red even more sparingly.

2. **One-tap unconfirmed deletion of household location on `/map`** — *Fixed*
   `apps/admin/src/app/map/page.tsx` sent `DELETE /map/mine` immediately on clicking `Withdraw map consent`, right next to `Save household locality`.
   - Change: added a confirmation step via `useAsk()` (`danger: true`) matching `/claims`, `/removal-requests`, `/community`, and `/chat`.

3. **Broken "Try again" button on `/tree`** — *Fixed*
   `apps/admin/src/app/tree/page.tsx` used `onRetry={() => setRootPersonId((prev) => prev)}`, which is a React no-op and never re-ran the fetch after a load failure.
   - Change: added a `reloadTick` counter included in the fetch effect dependencies and incremented by `onRetry`.

4. **Blinking loading placeholders across the whole portal** — *Fixed*
   `apps/admin/src/components/ui/Skeleton.tsx` applied `animate-pulse` everywhere, violating "nothing blinks" and creating distraction on slow connections.
   - Change: removed `animate-pulse`; placeholders stay calm and still in `#EDE8DF`.

5. **3-step sequential request waterfall on `/map`** — *Fixed*
   `apps/admin/src/app/map/page.tsx` awaited `/map/households`, then `/map/mine`, then `/map/review-queue` sequentially even though all three are independent.
   - Change: loads all three concurrently with `Promise.all`.

6. **Raw route paths and slow navigation on `/notifications`** — *Fixed*
   `apps/admin/src/app/notifications/page.tsx` displayed internal paths (`Open /change-requests`) and awaited a full inbox + preferences reload right before navigating away.
   - Change: shows plain English labels (`Open change requests`, `Open claims`, `Open messages`, `Open calendar`, `Open notices`, `Open community`) and navigates immediately after marking read.

7. **Jargon label and cramped expanded metadata on `/audit`** — *Fixed*
   `apps/admin/src/app/audit/page.tsx` labelled the expand toggle `Raw detail` / `Hide` and rendered expanded JSON metadata inside the narrow right-aligned desktop table cell.
   - Change: renamed toggle to `Show details` / `Hide details` (mobile and desktop) and rendered expanded desktop details in a full-width row (`colSpan={5}`).

8. **Full browser reload on retry in `/invitations`** — *Fixed*
   `apps/admin/src/app/invitations/page.tsx` called `window.location.reload()` in `onRetry`, wiping the user's selected status filter and restarting the whole shell.
   - Change: added a `retryTick` state counter so retry re-fetches in place with the current filter.

9. **Unstyled `/family-settings` page and missing confirmation on `Remove picture`** — *Fixed (part 2)*
   `apps/admin/src/app/family-settings/page.tsx` now uses shared UI components (`PageContainer`, `PageHeader`, `Card`, `Field`, `FilePicker`, `Input`, `Button`, `Alert`), includes a `PageHeader` in the unauthorized state, and asks for confirmation via `useAsk()` (`danger: true`, `Yes, remove`) before deleting the picture.
   - `AdminHeader.tsx` now has breadcrumbs for `/family-settings`, `/how-it-is-going`, `/cultural/new`, `/cultural/[id]`, and `/claims/family-code/[id]`.
   - `e2e/several-r15.spec.ts` updated to confirm `Yes, remove`.

10. **Raw enum heading, unconfirmed cancel, and ungated initial fetch on `/media-operations`** — *Fixed (part 2)*
    `apps/admin/src/app/media-operations/page.tsx` now shows friendly headings (`formatEnumLabel(report.run.status) · formatEnumLabel(report.run.phase)`), friendly field labels (`File reference`, `Storage area`, `Status`, `Expected file`, `Check code`), asks for confirmation via `useAsk()` (`Yes, cancel`, `danger: true`) before cancelling an inventory, adds a `PageHeader` to the signed-out state, and waits until `!isLoading && accessToken && user && mayOpen('/media-operations', user.roles)` before fetching inventories.
    - `e2e/media-operations.spec.ts` updated for friendly headings and cancel confirmation.

11. **Overloaded sidebar navigation and duplicate "Branches" wording** — *Needs owner's decision (deferred)*
    `apps/admin/src/components/AdminShell.tsx` puts 19 links under `Family records`, including both `Branches` (`/branches`) and `Family branches` (`/family-branches`). `AdminHeader.tsx` labels both routes `"Branches"`, making them hard to distinguish on both phone and laptop. Left untouched pending the owner's menu naming decision.

12. **Mobile navigation drawer lacks a keyboard focus trap** — *Open (small follow-up)*
    In `apps/admin/src/components/AdminShell.tsx`, opening the mobile drawer focuses the close button and closes on `Escape`, but pressing `Tab` moves focus behind the modal overlay onto the page. (The shared `Dialog.tsx` already implements a clean focus trap that could be reused.)

13. **Unclear / overly long action labels on `/claims`** — *Fixed (part 2)*
    `apps/admin/src/app/claims/page.tsx` now uses `Approve first review`, `Approve and link`, and `Reject claim`. `apps/admin/src/app/claims/claim-disputes-panel.tsx` now uses `Keep claim linked` and `Remove link`. Meaning and rights are unchanged.
    - Updated `e2e/claim-tier2-correction.spec.ts`, `e2e/m4-governed-workflows.spec.ts`, `e2e/admin-real.spec.ts`, and `e2e/claim-dispute-adjudication.spec.ts`.

14. **Boxy card outlines and minor table/export polish across pages** — *Fixed (part 2)*
    Removed `border border-slate-200` / `border border-slate-300` / `border-2 border-slate-300` box outlines across `imports` (`FamilyPreview.tsx`, `page.tsx`), `people` (`page.tsx`, `[id]/page.tsx`), `follows`, `notifications`, `settings`, `tree`, `broadcasts`, `chat` (`page.tsx`, `group-controls.tsx`, `report-controls.tsx`), and `media-operations` run cards, switching to borderless warm surfaces and thin `#EDE3CF` dividers. Added `<caption>` elements to `people` (`People directory`) and `calendar` (`Calendar events`) desktop tables, raised desktop `Profile` / `Tree` links to `min-h-[34px]`, and revoked object URLs after export downloads in `people/page.tsx`.

15. **Access-check consistency and full-list reloads after writes** — *Part 2 fixed; rights helper left alone*
    The second half is done: `community/page.tsx` (plus `post-dialogs.tsx`) and `chat/page.tsx` now update only the affected post, comment, conversation, or message from the server's answer (skipping reloads on read-only actions too) and reload the list only when an action fails or the server answer indicates a change / lacks usable data. The `mayOpen(...)` rights helper calls in `gotra`, `marriages`, `not-joined`, and `missing-details` were intentionally left untouched.

## Needs Owner's Decision

- **#11 Sidebar grouping & "Branches" vs "Family branches" naming**: Owner to decide how to group the 19 `Family records` links and what distinct names/breadcrumbs to use for `/branches` vs `/family-branches`.
- **#15 (first half) Rights helper consistency**: `gotra`, `marriages`, `not-joined`, and `missing-details` were left untouched per instruction.

## Fixes Built and Tests Added

Regression test suite: `apps/admin/test/portal59.test.cjs` (13 tests — 13/13 passing; plus `portal-family.test.cjs` 18/18 passing).

| # | File | Change |
|---|------|--------|
| 1 | `apps/admin/src/components/ui/Button.tsx` | Distinct calm blush styling for `danger` variant vs solid `#A8182D` `primary`. |
| 2 | `apps/admin/src/app/map/page.tsx` | `useAsk()` confirmation before `DELETE /map/mine`. |
| 3 | `apps/admin/src/app/tree/page.tsx` | `reloadTick` counter so `Try again` refetches instead of no-oping. |
| 4 | `apps/admin/src/components/ui/Skeleton.tsx` | Removed `animate-pulse` blinking animation. |
| 5 | `apps/admin/src/app/map/page.tsx` | Parallelized `/households`, `/mine`, and `/review-queue` with `Promise.all`. |
| 6 | `apps/admin/src/app/notifications/page.tsx` | Plain English destination labels and direct navigation after marking read. |
| 7 | `apps/admin/src/app/audit/page.tsx` | Renamed `Raw detail` → `Show details` / `Hide details`; full-width expanded table row (`colSpan={5}`). |
| 8 | `apps/admin/src/app/invitations/page.tsx` | In-place `retryTick` retry instead of `window.location.reload()`. |
| 9 | `apps/admin/src/app/family-settings/page.tsx`, `apps/admin/src/components/AdminHeader.tsx`, `e2e/several-r15.spec.ts` | Shared UI components, `useAsk()` confirm before `Remove picture`, missing breadcrumbs (`/family-settings`, `/how-it-is-going`, `/cultural/new`, `/cultural/[id]`, `/claims/family-code/[id]`). |
| 10 | `apps/admin/src/app/media-operations/page.tsx`, `e2e/media-operations.spec.ts` | Friendly labels, `useAsk()` confirm before `Cancel inventory`, `PageHeader` for signed-out state, initial fetch gated on `mayOpen` after auth loads. |
| 13 | `apps/admin/src/app/claims/page.tsx`, `apps/admin/src/app/claims/claim-disputes-panel.tsx`, `e2e/claim-tier2-correction.spec.ts`, `e2e/m4-governed-workflows.spec.ts`, `e2e/admin-real.spec.ts`, `e2e/claim-dispute-adjudication.spec.ts` | Plain labels: `Approve first review`, `Approve and link`, `Reject claim`, `Keep claim linked`, `Remove link`. |
| 14 | `apps/admin/src/app/{imports,people,follows,notifications,settings,tree,broadcasts,chat,calendar,media-operations}` | Removed slate card outlines, added `<caption>` to `people` and `calendar` tables, revoked export URLs in `people`, `min-h-[34px]` desktop `Profile`/`Tree` links. |
| 15 (2nd half) | `apps/admin/src/app/community/page.tsx`, `apps/admin/src/app/community/post-dialogs.tsx`, `apps/admin/src/app/chat/page.tsx` | Update single items from server answers; reload list only on error or missing/changed state. |

## Checks for GitHub CI

- `pnpm --filter @kashyap/admin typecheck` (local `tsc --noEmit`: 0 errors in edited files; 14 pre-existing errors from stale `@kashyap/contracts` dist)
- `pnpm --filter @kashyap/admin lint`
- `pnpm --filter @kashyap/admin build`
- `node apps/admin/test/portal59.test.cjs` (13/13 pass locally)
- `node apps/admin/test/portal-family.test.cjs` (18/18 pass locally)
- Playwright specs & 390 px / 1280 px screenshots: `e2e/admin-shell.spec.ts`, `e2e/several-r15.spec.ts`, `e2e/media-operations.spec.ts`, `e2e/claim-tier2-correction.spec.ts`, `e2e/m4-governed-workflows.spec.ts`, `e2e/admin-real.spec.ts`, `e2e/claim-dispute-adjudication.spec.ts`, `e2e/community.spec.ts`, `e2e/chat.spec.ts`, `e2e/audit.spec.ts`, `e2e/family-invitations.spec.ts`, `e2e/notifications.spec.ts`.
