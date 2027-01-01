# LINKS-84 — correcting a family link in the portal

2 January 2027. Supplied folder, branch `agent/LINKS-84`. No commit, push, merge, database, browser or internet use. The unrelated untracked `D:\Jyphra\dev-cache\pnpm-store/` directory was left alone.

Read builder-rules, LIFE-77, PEOPLE-65, PORTAL-80 and PORTAL-81 first. Read both people pages, their client calls and plain-error, RelativeDialog, PersonPicker and dialog controls; genealogy controller and requested service methods; link/person repositories, generation alignment, family-circle SQL, guardian checks and migration 085. Searched server modules/repositories for restore/unarchive before reporting its absence. This is a source walkthrough, not an observed interview or phone trial.

## Hari's three journeys

**“My father is wrong.”** Search People, open the child's profile, Manage family links (or Family), then Correct link beside the wrong parent. Previously he could remove the old parent and independently add another; removal named only the child, without a replacement plan or partial-save recovery. Now choose Replace the wrong parent, search for an existing correct parent, choose biological/adoptive, and read Wrong parent / Correct parent together with the child's name. Self and already-linked parents cannot be replacements. Confirm adds the new parent before removing the wrong link. A refused addition never removes the old one. A refused removal says the new parent was added and this correction has not removed the old one; Continue retries only removal. No automatic rollback removes the correct parent. Closing refreshes the person so both links can be reviewed.

**“Those two are divorced.”** Open either person's Family section and Correct link beside the spouse. Previously Remove was the only action there; status choices existed in Add spouse, and the server already supported updating an existing couple. Now Record separation or divorce keeps the link, with Separated / Divorced choices and both names. Existing POST updates status, without DELETE/recreate. The question explains children, accounts, posts and visibility. An actually incorrect spouse link can still be removed after named review.

**“This person was entered by mistake.”** Open their profile. Existing `canArchivePeople` already restricted Archive to central/super administrators; this was not a newly discovered permission defect. Other roles now get a named explanation of who can archive. An eligible administrator opens Archive, reads the name and consequences, writes a reason, then confirms. Previously the generic question omitted retained records, visibility and the lack of restore. No restore or account-deletion action was invented.

Results stay near the correction controls. After a lost reply retry becomes Check record. A failed read keeps writes blocked. A successful read reports old/new parent links and offers only the remaining step; if neither is present it says so and offers adding the chosen parent. A missing spouse link after checking is not silently recreated. Completed corrections offer Done. Refusals use `isRefusal`; six existing update/archive/link client methods now retain HTTP status through the existing `ApiError` instead of discarding it. No existing exported signature changed.

Archive also requires a read after a lost reply. A readable unarchived record unlocks retry; an archived record stays blocked. An unreadable record is ambiguous (archived, hidden or unavailable), not proof of refusal or completion; ask a central administrator to check. Details edits retain the form after an ambiguous save: unchanged version permits retry after checking; changed version requires closing/reloading and reviewing saved details rather than assuming whose write arrived.

Recorded birth/death days show BS beside recorded AD, or AD unavailable. Wedding days show BS with AD unavailable: detail DTO and server mapping omit marriageDateAd although the repository has it. No calendar conversion switch enabled. Unknown days remain unknown. Native selects, existing picker/Dialog focus handling, wrapping text, responsive comparison columns and existing colours are used; no spinner or animation added.

## Server truth: checks, locks, writes and audit

All four relationship routes use JWT, role and branch guards. Route roles: super/central/branch administrator and branch verifier. Service authority checks use the existing privacy authority helper; both ends must be permitted, including archived endpoints on removal. UI selection grants no authority. No permission or safety check changed.

- **Add parent:** rejects self, missing/archived endpoints, duplicates and ancestry cycles. Transaction acquires graph advisory lock before checks/writes. Repository repeats graph lock/cycle safety, inserts the parent row and aligns generations. No two-parent count restriction in this path. Schema default confidence is VERIFIED; addition can immediately affect visibility. Alignment may move a connected side's numbers or audit a contradiction. A later failed removal does not reverse the committed addition or generation changes.
- **Remove parent:** graph lock, endpoint reads including archived records, dual authority, DELETE of exactly that pair. Missing edge is refused, not idempotent success. People, other links, posts and accounts are not deleted. Guardian checks re-evaluate a verified biological/adoptive parent edge and can lazily end an assignment when its basis disappears. Other confirmed links may still supply visibility.
- **Add/update spouse:** graph lock, active endpoints, dual authority. Repository upserts both directions, updates status, retains existing BS marriage date when omitted, aligns generations. New rows are verified; existing unverified rows are verified only when not disputed. Disputed confidence/provenance rules remain. Existing update audit is still GENEALOGY_ADD_SPOUSE_LINK with null oldValue, not full before/after history.
- **Remove spouse:** graph lock, authority on both endpoints including archived, DELETE both directions. Missing link refused. Children retain their parent links. People, accounts and posts are not deleted.
- **Separation/divorce:** family-circles SQL includes VERIFIED CURRENT/WIDOWED (or null status), excludes SEPARATED/DIVORCED. Keeping the historical link does not keep marriage-based circle visibility. Other confirmed routes may still connect the couple. The separate immediate-family repository helper uses broader non-CANCELLED status; no claim that all permission systems treat former spouses identically.
- **Archive:** route permits only SUPER_ADMIN/CENTRAL_ADMIN. Service requires nonempty reason, reads active person and checks branch inside transaction. UPDATE sets is_archived/reason, increments version and updates time. No expected-version check or initial explicit row lock; UPDATE itself locks. Links, children, posts and account remain. Archived people stop participating in circle walks. No restore endpoint found in searched modules/repositories. This is separate from governed personal-data removal.
- **Update details:** requires version and substantive reason (at least ten characters), validates names/life dates, checks branch inside transaction. Repository SELECT FOR UPDATE verifies version before changing fields/names. Optional names replace the name set; page still sends only changed names. Minor/family-line checks and audit stay. Result read may itself fail after transaction commits, so exceptions are not all refusals.

Relationship mutations record corresponding GENEALOGY_ADD/REMOVE_PARENT/SPOUSE_LINK audit intents in the transaction when actor/outbox exist. Archive records GENEALOGY_ARCHIVE_PERSON with reason; edit records GENEALOGY_UPDATE_PERSON with versions/changes/reason. These routes do not directly send personal notices. Migration 085 marks affected active ceremony audiences stale and queues re-resolution for edge deletion, relevant spouse status changes and archival. It does not delete ceremony/posts. Re-resolution is asynchronous, not a promise of immediate delivery to anyone. Database behavior was read, not executed.

## Proposals and scope boundaries

No server code or route changed. Existing routes allow safer add-first replacement, but two transactions cannot guarantee atomic replacement against concurrent administrators. A future governed atomic replacement should take old/new IDs, parent kind and expected state; lock/recheck endpoints/edges, audit before/after, and commit both or neither, including generation and visibility consequences. Current operation is explicitly two saves.

Later server improvements: return recorded marriage AD in permitted detail DTO; audit old status on couple updates; make archive version-aware and lock before state checks; design permission-checked restore/impact preview before promising undo. An unreadable record cannot prove archive success; an authorized operation receipt would resolve that ambiguity. No migration, feature flag, cultural rule, shared package/module or dependency change.

This repair targets these correction journeys. Directory creation, RelativeDialog new-person creation/linking, the separate family-line toggle, edit-date entry conversion and other portal writes were not redesigned; older writes there still have ambiguous-reply gaps. The new replacement selects an existing person and never calls creation. No claim that the entire portal has lost-reply recovery.

## Verification and hand-off

Changed: `apps/admin/src/app/people/[id]/page.tsx`, `apps/admin/src/lib/api-client.ts`. Added: `apps/admin/src/components/LinkCorrectionDialog.tsx`, `e2e/links84.spec.ts`, this report. Directory read but unchanged. No existing public signature changed; no caller migration required. Client error-class changes preserve argument/return types.

Authored 10 Playwright tests at both 320 and 1280 px (20 cases), fictional people/mocked API, following PORTAL-81. LINKS-84-01..10 cover named confirmation/keyboard submit/overflow, replacement ordering/partial refusal, lost addition/read-before-retry, divorce without deletion, archive explanation, archive lost reply, failed read, recorded paired dates, archive role explanation and lost details-save recovery. Expected old failures: 01–04/07 have no Correct link or recovery; 05 lacks named archive/retained-record explanation; 06 immediately re-enables Archive; 08 only shows BS; 09 has no role explanation; 10 re-enables Save without checking. These are source expectations, **not executed failing-before proof**.

Admin `tsc --noEmit` through `~/.cache/kft-heavy.sh` passed after correcting an initial compile error that exposed the missing marriageDateAd DTO. `git diff --check` passed. One root tsc attempt found no executable; required command was run in apps/admin. No test pass, old-code failure, screenshot or build result claimed.

Manager: run `e2e/links84.spec.ts` against old and changed production; neighbouring people/relative/invitation/permission tests; lint/build; real-server/database checks of replacement, disputed couple status, generations, archive, circles and ceremony effects. No database, browser, internet, live server, real keyboard/screen reader, actual phone or Hari interview used, as requested. No commit SHA: user explicitly requested no commit.

## The manager's check

- After a refused first step another person or another correction can be chosen; before, everything stayed greyed out.
- Choosing somebody who is already a parent, or the person themselves, now says why it does nothing.
- Closing the details form after an unconfirmed save loads the record again.
- The long paragraphs became short lines; the main button is the red one.
- Archived people are left out of the tree by the server's tree reader (read in the code).
- Run on the laptop: `links84.spec.ts` 22 of 22 (320 and 1280 px); portal81, portal50, person-invitations, family-admin-portal and admin-real pass; tsc and the build pass. The old page was not run against the new tests. Not tried on a phone or against the real server.

## UNDO-86 follow-up

The archive question now says: “A central administrator or super administrator can bring an archived person back after safety checks.” The earlier statements about no restore describe the LINKS-84 baseline. UNDO-86 adds the guarded restore route, archived directory option, Bring back review/reason and lost-reply checks. See [UNDO-86.md](UNDO-86.md) for current server behavior, refusal rules and verification limits.
