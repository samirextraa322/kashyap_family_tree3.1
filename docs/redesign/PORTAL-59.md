# PORTAL-59: Admin Portal UI/UX Review

Reviewer perspective: critical UI/UX expert and a 50-year-old family admin using the portal on a 390 px phone and on a laptop.
Scope reviewed: `apps/admin/src/**` and existing specs under `e2e/` (no server, dependency, rights, sign-in, or decision changes).
Visual constraints: English only, deep red `#A8182D` sparingly, generous white space, thin gold lines, slim icons, no outlines around cards, nothing blinks.

## Verification Limits

- Automated review with Playwright (`apps/admin/playwright.family.config.ts e2e/admin-shell.spec.ts`) could not start because the runner reported `http://127.0.0.1:3102/login is already used` in this environment. No workaround was attempted.
- All findings below are grounded directly in source inspection and existing `e2e/` contracts. Live visual/390 px viewport verification must be run in GitHub CI.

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

9. **Unstyled `/family-settings` page and missing confirmation on `Remove picture`** — *Needs owner's decision*
   `apps/admin/src/app/family-settings/page.tsx` uses plain unstyled HTML controls (no `PageContainer`, `Card`, `Field`, `Button`, or 44 px touch targets) and places `Remove picture` immediately beside `Set picture` / `Replace picture` with no confirmation dialog.
   - Also: `AdminHeader.tsx` has no breadcrumb entry for `/family-settings`, `/how-it-is-going`, or `/cultural/[id]`, so they fall through to `"Admin Portal"`.

10. **Raw enum heading, unconfirmed cancel, and ungated initial fetch on `/media-operations`** — *Needs owner's decision*
    `apps/admin/src/app/media-operations/page.tsx` shows a raw uppercase heading (`{report.run.status} · {report.run.phase}`), lets `Cancel inventory` fire with no confirmation dialog, shows technical jargon (`SHA256`, `expected_type`, raw bucket/asset IDs) on mobile cards, and runs its initial `useEffect` fetch without checking `mayOpen('/media-operations', user.roles)`.

11. **Overloaded sidebar navigation and duplicate "Branches" wording** — *Needs owner's decision*
    `apps/admin/src/components/AdminShell.tsx` puts 19 links under `Family records`, including both `Branches` (`/branches`) and `Family branches` (`/family-branches`). `AdminHeader.tsx` labels both routes `"Branches"`, making them hard to distinguish on both phone and laptop.

12. **Mobile navigation drawer lacks a keyboard focus trap** — *Open (small follow-up)*
    In `apps/admin/src/components/AdminShell.tsx`, opening the mobile drawer focuses the close button and closes on `Escape`, but pressing `Tab` moves focus behind the modal overlay onto the page. (The shared `Dialog.tsx` already implements a clean focus trap that could be reused.)

13. **Unclear / overly long action labels on `/claims`** — *Needs owner's decision*
    `apps/admin/src/app/claims/page.tsx` uses `Vouch (first review)` (jargon) and `Approve: link and make verified member` (wraps poorly on a 390 px phone).

14. **Boxy card outlines and minor table/export polish across pages** — *Open (follow-up)*
    Several pages still wrap inner panels and list cards in `border border-slate-200` (e.g. `imports`, `people`, `follows`, `notifications`, `settings`, `tree`, `broadcasts`, `chat`, `map`) instead of borderless warm cards with soft shadow and thin gold dividers only. In `apps/admin/src/app/people/page.tsx`, the export helper does not call `URL.revokeObjectURL(url)`, the desktop `<Table>` omits a `<caption>`, and desktop `Profile` / `Tree` links are smaller than the pill button height (`min-h-[34px]`).

15. **Access-check consistency and full-list reloads after writes** — *Needs owner's decision*
    `gotra`, `marriages`, `not-joined`, and `missing-details` call `mayOpen('/...', user?.roles ?? [])` without passing `familyAccess`. On `community` and `chat`, every action calls a full list reload afterwards instead of updating only the affected item. (No permission logic was changed here.)

## Needs Owner's Decision

The following items were left untouched because they either change user-facing text/flows asserted by existing `e2e/` tests, involve navigation/IA choices, or touch access/decision wording:

- **#9 `/family-settings` confirmation & layout**: `e2e/several-r15.spec.ts` clicks `Remove picture` expecting immediate removal with no dialog. Confirm whether adding a confirmation step (and updating that spec) is desired; restyling with shared UI components and adding missing header breadcrumbs (`/family-settings`, `/how-it-is-going`, `/cultural/[id]`) can ship with it.
- **#10 `/media-operations` wording & cancel safety**: `e2e/media-operations.spec.ts` asserts the exact heading `'CANCELLED · ASSETS'` and direct `Cancel inventory` click without a dialog. Decide whether to switch to friendly labels + confirmation dialog and update the spec, and whether to gate the initial fetch with `mayOpen`.
- **#11 Sidebar grouping & "Branches" vs "Family branches" naming**: Decide how to group the 19 `Family records` links and what distinct names/breadcrumbs to use for `/branches` vs `/family-branches`.
- **#13 `/claims` button labels**: `e2e/claim-tier2-correction.spec.ts` asserts the exact label `'Vouch (first review)'`. Approve plain-English replacements (for example, `Approve first review` and `Approve and link`).
- **#15 Role-check helper consistency & list reload strategy**: Confirm whether `gotra`, `marriages`, `not-joined`, and `missing-details` are intentionally global-role-only or should pass `familyAccess` into `mayOpen(...)`.

## Fixes Built and Tests Added

Regression test suite: `apps/admin/test/portal59.test.cjs` (8 tests — verified 0/8 passing before edits, 8/8 passing after edits).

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

## Checks for GitHub CI

- `pnpm --filter @kashyap/admin typecheck`
- `pnpm --filter @kashyap/admin lint`
- `pnpm --filter @kashyap/admin build`
- `node apps/admin/test/portal59.test.cjs`
- `node apps/admin/test/portal-family.test.cjs`
- Playwright specs covering edited pages: `e2e/admin-shell.spec.ts`, `e2e/audit.spec.ts`, `e2e/family-invitations.spec.ts`, `e2e/notifications.spec.ts`, plus 390 px mobile visual checks on `/map`, `/audit`, `/notifications`, `/tree`, `/invitations`, `/change-requests`, and `/claims`.
