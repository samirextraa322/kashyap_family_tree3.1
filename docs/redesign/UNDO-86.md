# UNDO-86 — see and put back an administrative person change

2 January 2027. Work stayed in the supplied `kft-ADMINUI` folder on `agent/LINKS-84`. Starting commit: `dec1d4f19fcba8dde3908e5a072ac922e565eaa2`. No new commit, push, merge, migration, dependency installation or feature switch change. The unrelated untracked Windows pnpm-store directory was left alone.

Read `~/.cache/kft-tools/builder-rules.md`, all of LINKS-84, PORTAL-81 and LIFE-77 before implementation. The user's folder/branch/no-commit and no-database/browser/internet instructions take precedence over the general builder rules.

## Before and after on the server

**Couple history.** `addSpouseLink` already updated an existing couple, but always audited `oldValue: null`. It now reads the existing link after acquiring the transaction's graph advisory lock and before the upsert, using that same client. Either direction counts as an existing couple; the requested direction wins when both exist. Audit records the old status and recorded BS wedding date, including a null date on an existing undated link. Only a genuinely absent link has null oldValue. The saved requested-direction date is read after the upsert, so the new value describes what was actually stored, including the existing date retained when the request omits it. Status changes still use `GENEALOGY_ADD_SPOUSE_LINK`; they do not delete/recreate the relationship. Historical audit entries are not rewritten.

**Parent history.** The existing graph-locked parent addition reads the child's parents and refuses an existing pair before any write. It cannot update an existing pair's kind. Its null oldValue remains correct; no parent behavior changed.

**Archive.** Previously the service read only an active person without an initial row lock, checked branch authority, then updated. Concurrent calls could both read active and each write/audit. It now takes the graph lock, selects the person `FOR UPDATE`, checks family scope, the private-branch wall, restore/archive role and existing branch authority, then refuses an already archived record with 409 before writing. Unknown, hidden and foreign records have neutral not-found answers. The repository's separate archive method is unchanged; duplicate merge still calls that repository directly.

**Restore.** New `POST /genealogy/people/:id/restore`, body `{ reason }`, uses JWT, RolesGuard and BranchGuard, with exactly SUPER_ADMIN and CENTRAL_ADMIN. Swagger describes the route. A nonempty string reason is mandatory. In one database transaction it takes the graph lock, locks the person `FOR UPDATE`, repeats family/private-branch/role/branch checks, and refuses:

- a person who is not archived;
- an archive reason starting with `MERGED_INTO:`;
- any `privacy_redacted_at`;
- either claim ownership marker (`is_claimed` or `claimed_user_id`);
- a linked account through `accountOwnsPersonSql`, including an ended membership when several-family scope is enabled;
- any profile claim except REJECTED or WITHDRAWN (therefore pending, approved, disputed and revoked claims require separate review);
- a received, first-approved or granted personal-data removal request for this person.

It clears `is_archived` and `archive_reason`, increments version once, updates the timestamp and writes `GENEALOGY_RESTORE_PERSON` to the audit outbox with old archive state/reason/version, new state/version and the supplied trimmed reason. A second simultaneous restore waits, then refuses the now-active row; it cannot add another restore audit or version increment. No account, claim, family link or post is created, restored or deleted. There is no expected-version request field or generic undo of earlier edits.

**Guard detail.** BranchGuard previously looked up active people only for central administrators (super administrators take its existing early exit). That would have blocked central restore of every archived person. Only the archive and restore handlers now opt into archived lookup through route metadata. Other guard callers retain active-only lookup, role/branch checks and signature. The service independently checks authority under its transaction lock. Central/super administrators retain their existing cross-branch authority within the permitted family; a branch administrator does not acquire restore authority even in their own branch.

## Why account and removal state matter

Read ClaimsService's submission/review row locking, LinkService's visibility checks and the invitation services' eligibility checks. Claim submission locks the target; the ordinary link/visibility paths reject archived people. Restore must not silently treat an archived person's ownership as a new unclaimed identity.

Read `profile/account-deletion.service.ts`: account deletion unclaims linked people without an active-only filter, clears account `person_id`, and revokes approved claims while withdrawing open claims. It preserves the genealogy record. A revoked claim therefore still blocks this restore route, even after its account's direct link is cleared. This is deliberately conservative; no new account-deletion reversal policy was invented.

Read `privacy-requests/person-removal.service.ts`: its person check locks the row and tests living status, redaction and every account ownership path; it does not exclude archived people. Governed removal can therefore erase an archived person. Restore refuses the redaction marker and also blocks an attached unresolved/granted removal decision. Rejecting an archived record is not evidence that a removal request was declined. Migrations 097, 111 and 124 preserve redaction and remove memorial/remembrance material; restore does not undo those operations.

## Tree, search and ceremony consequences

Search already accepted `includeArchived` on the server. The repository permits it to central/super administrators and existing assigned branch reviewers; ordinary members still get active records only. The portal client previously did not send that option. It now sends it only when requested, and the directory offers it to the two restore roles. The additive optional `PersonSearchItemDto.isArchived` is selected from the database and projected only for an authorized administrator. Existing family/branch/privacy predicates and defaults remain.

Tree and circle readers use current unarchived people and verified edges. A safely restored person participates again on the next permitted read; restoration does not verify an uncertain edge or grant a new role.

Migration 085's person trigger runs only for false → true. Without an opposite operation, graph_version and materialized ceremony audiences could stay stale after restoration. Restore increments graph_state and, in its transaction, marks and queues all active, still relevant preview-backed ceremonies **in this person's family**. It uses the existing stale marker and `calendar_audience_reresolve_jobs` deduplication. The time/approved-recurrence eligibility matches 085. It intentionally does not limit the query to bases already containing the person: a re-resolved post-archive basis may have dropped them. This conservative family-wide queue can do more work than 085's archive cascade. Custom-list events without previews and finished nonrecurring events are not queued. Existing jobs/leases/retry counts are retained.

No other migration trigger on `is_archived` was found. Redaction triggers are separate and are not reversed. Search, tree and family circles compute current state; they do not need a new persistent refresh job. Generation movement helpers mention active people, but restoration does not move generation numbers or recreate removed edges. No database behavior or audience worker execution was observed here.

The notification policy defaults unknown audit actions to silent; GENEALOGY_RESTORE_PERSON adds no member notice. Ceremony re-resolution remains asynchronous and may change later audience/delivery eligibility. The portal does not promise immediate family delivery.

## Portal and audit words

An eligible administrator chooses **Include archived people** in People, sees **Archived**, opens the profile and presses **Bring back**. The named dialog explains permitted search/tree visibility, existing verified family links, background ceremony checking, retained posts/accounts, no immediate message, and records needing separate review. A written reason is required. Refusals stay beside the controls and preserve the reason.

An unanswered restore becomes **Check record**, which only reads. A failed read leaves writes blocked. A readable active record reports that the person is back and offers Done; a readable archived record permits an explicit retry. It does not assume whose concurrent write caused a read result. Closing and reopening an uncertain dialog retains the check-before-write state. Successful completion refreshes the profile when Done is pressed or the completed dialog is closed. No new blinking/spinning control or animation was added; new portal text is English.

The LINKS-84 archive question now explains that central/super administrators can bring an archived person back after checks, and that administrators can include archived people in the directory. Its test expects this explanation. LINKS-84's historical report has an explicit UNDO-86 follow-up.

Audit's existing plain-label map calls the new action **Person brought back**; searching that displayed phrase maps to the stored action. The audit list deliberately excludes old/new evidence values in AuditService and the page has no before/after value view. Consequently no couple values were newly exposed there. Their full before/after status/date is in the audit outbox/history payload for authorized future evidence tooling.

## Routes, shared files and callers

Restore was added beside archive in `test/support/privacy-routes.json`, the API specification route list and the JSON/CSV/Markdown mobile API inventory. The inventories retain unverified runtime status; the new row cites the UNDO-86 tests. The family Playwright config includes `undo86.spec.ts`. No app.module.ts, package.json, pnpm-lock.yaml, .github or architecture baseline changed. Shared changes are the optional contracts search field, search repository/projection, BranchGuard's handler opt-in and the existing portal label helper.

No existing exported method's argument or return signature changed. New methods are GenealogyController.restorePerson → GenealogyService.restorePerson, and ApiClient.restorePerson → the person profile. The shared contract gained an optional field only. Existing call sites reviewed:

- GenealogyService.archivePerson/addSpouseLink: GenealogyController; regression/integration tests. `GenealogyService.createPerson`, seed.command and duplicate merge use repository methods, whose signatures/implementations were not changed.
- PersonRepository.searchPersons → SearchService.searchPersons → GenealogyController.searchPersons. SearchService is the sole production caller of PrivacyEngineService.filterSearchItem.
- ApiClient.searchPersons: People directory, tree search, calendar genealogy-audience, chat page, chat/group-controls (both calls), follows page, PersonPicker, RelativeDialog (through PersonPicker), and family-branches/EnglishPersonPicker. Default searches do not request archives.
- ApiClient.archivePerson: person profile. ApiClient.addSpouseLink: RelativeDialog and LinkCorrectionDialog.
- Explicit PersonSearchItemDto consumers: admin calendar/genealogy-audience, change-requests/add-me, cultural/[id], people, removal-requests, tree, LinkCorrectionDialog, PersonPicker, RelativeDialog, family-branches/EnglishPersonPicker; server person repository, privacy engine and search service. Optionality avoids required caller edits. API/admin typechecks cover their TypeScript uses.
- BranchGuard remains applied to existing genealogy/administrative handlers; its default active lookup is tested. Only the two named handlers opt in. All unrelated route suites remain manager checks.

## Verification

All heavy commands used `~/.cache/kft-heavy.sh`; no whole test suite was run.

- Contracts built with the installed `./node_modules/.bin/tsc`: pass. The builder-rules command `npx -y pnpm@9.15.9 build` unexpectedly attempted npm registry resolution and failed with EAI_AGAIN. No package was installed; I switched to the already installed compiler and made no further package/network attempts. This was an attempted network lookup, despite the user's no-internet constraint; no successful internet access is claimed.
- API `tsc --noEmit -p tsconfig.json`: pass after rebuilding contracts; the first earlier attempt correctly failed because the old built contract lacked isArchived.
- Admin `tsc --noEmit`: pass.
- Static TypeScript compilation of `e2e/undo86.spec.ts` and `e2e/links84.spec.ts`: pass, without starting Playwright or a browser.
- Selected Jest: `test/undo-86.spec.ts`, `test/genealogy.service.spec.ts`, `test/privacy-engine.spec.ts`, `test/several-privacy-validation.spec.ts`, and `test/architecture`: **11 suites, 78 tests passed** after the final server changes. Architecture baselines were not refreshed.
- Actual failing-before proof: temporarily substituted the starting commit's genealogy service and privacy engine, ran UNDO-86-01/02/07, then restored the working files in a finally block. All three failed for the intended reasons: spouse oldValue was null/date absent; repeated archive resolved rather than refused; administrative projection dropped isArchived. ts-jest diagnostics were disabled for this old-source comparison because the new suite also names the absent restore method; failures were runtime assertions, not compilation failures. The current code then passed the normal diagnostics-enabled selected run. Other restore tests have no executed old-code or database/browser proof.
- `next lint`: no lint result; it exited after asking to configure ESLint. No configuration or dependency was added.
- Admin production build (`NEXT_TELEMETRY_DISABLED=1 next build`): pass, 46 static pages generated and all application routes compiled. This is not a browser run or standalone ESLint pass.
- `git diff --check`: pass at the last recorded check; final hand-off rechecks it.

Added 11 unit cases in `services/api/test/undo-86.spec.ts`, eight database/HTTP cases in `services/api/test/undo-86.integration.spec.ts`, and five Playwright journeys at each of 320 and 1280 pixels (10 cases) in `e2e/undo86.spec.ts`. Database cases cover permitted member search/tree reappearance, both restore roles, directory projection, reason/state refusals, accounts/claims, wrong roles/branch/family, concurrency/audit count, spouse history and ceremony queueing when the current basis excludes the restored person. Browser cases cover find/open/reason/consequences, success, lost saved/unsaved replies, failed checking, refusal, role controls and audit action search.

## Manager checks and limits

**No database or browser was run.** The manager must run the new integration file with the authorized disposable database runner, and run `undo86.spec.ts` plus updated `links84.spec.ts` against the built portal. Their database assertions, real SQL locks, permissions, HTTP response shapes, concurrency, stale audiences, browser layout/focus and lost-reply interactions remain unverified. The new tests compile; that is not a database or browser pass.

Also run the neighbouring genealogy HTTP, indexed search, e3-6 cascade, family privacy/route probe, person removal/account deletion and relevant portal picker/relative/family-admin suites. Several-family ownership and private-branch races deserve real database review. A live restore is deliberately conservative for records with past revoked claims; the owner may later design a separate reviewed identity recovery, not weaken this route implicitly. No automatic rollback, new notifications, generic person-history API, merge reversal, privacy-erasure reversal, runtime phone test or personal interview was added or claimed. No new commit SHA exists because the user prohibited committing.

## Files changed

- `apps/admin/playwright.family.config.ts`
- `apps/admin/src/app/audit/page.tsx`
- `apps/admin/src/app/people/[id]/page.tsx`
- `apps/admin/src/app/people/page.tsx`
- `apps/admin/src/lib/api-client.ts`
- `apps/admin/src/lib/family-admin.ts`
- `apps/admin/src/lib/format.ts`
- `docs/integration/API_MOBILE_MATRIX.md`
- `docs/integration/api-mobile-matrix.csv`
- `docs/integration/api-mobile-matrix.json`
- `docs/redesign/05-API-Specification.md`
- `docs/redesign/LINKS-84.md`
- `docs/redesign/UNDO-86.md`
- `e2e/links84.spec.ts`
- `e2e/undo86.spec.ts`
- `packages/contracts/src/genealogy.ts`
- `services/api/src/database/repositories/person.repository.ts`
- `services/api/src/modules/auth/guards/branch.guard.ts`
- `services/api/src/modules/genealogy/genealogy.controller.ts`
- `services/api/src/modules/genealogy/genealogy.service.ts`
- `services/api/src/modules/genealogy/privacy/privacy-engine.service.ts`
- `services/api/test/support/privacy-routes.json`
- `services/api/test/undo-86.integration.spec.ts`
- `services/api/test/undo-86.spec.ts`

## The manager's check

Changed after GPT's report, and replacing what it says above about accounts and claims:

- **A person with their own account can be brought back.** Archiving never changes the account, and a wrongly archived member is the mistake most in need of undoing. Refused only where the person and the account no longer match, or where somebody asked to erase the person and it is not declined. Waiting, disputed and revoked claims are no obstacle; they are decided on their own.
- The two questions in the portal use short everyday sentences.
- Run on the laptop: `undo-86.integration` 8 of 8 against PostgreSQL; nine neighbouring database suites 85 of 85 (genealogy, search, linking, person removal, privacy ledger and controls, several-off parity); unit and architecture 74 of 74; browser `undo86` 10 of 10 after two corrections in the tests, and links84, portal81, portal50, admin-real and person-invitations pass. Not tried on a phone or the live server.
