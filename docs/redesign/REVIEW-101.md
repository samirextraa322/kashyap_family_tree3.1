# REVIEW-101

Review of version 78 (`bfbd3fcd`) to version 82 (`a4d4f59b`) on `agent/REVIEW-101`. Code is unchanged. Static local review only; no Flutter, database, browser, or internet used.

Severity: 1 = highest, 2 = material, 3 = lower impact.

## Proved findings

### F1 — “Already answered” discloses a reviewer’s relatives-only name outside their audience (severity 2)

- Location: `services/api/src/common/names/review-answer.ts:17–24`; caller `services/api/src/modules/change-requests/change-requests.service.ts:1102–1103`.
- Steps (fictional): In one family, Mira administers records branch A. Central admin Arun has a claimed, active, adult Person in branch B, profile visibility `RELATIVES`; Mira is outside Arun’s family circles and has no authority over B. Arun approves a change about branch A. Mira opens that change’s detail.
- Actual: Detail authorization correctly permits Mira to read the change, then `reviewAnswerSummary` passes `false` for `$3` into `memberNameRowsSql`. That SQL explicitly permits `RELATIVES`, and `memberNameFromRow` without a `sees` callback always returns `NAME`. Same-family membership and the branch wall are the only further checks. Arun’s name is returned in `alreadyAnswered`, despite Mira having no right to his profile.
- Expected: Permission to read a change must not grant permission to read its reviewer’s name. Omit the name when the current viewer cannot see that Person.
- Proof: Read the helper, all three callers, `member-names.ts`, `may-administer.ts` and `PrivacyEngineService.isRecordVisible` through their return paths. The privacy engine permits this non-public Person only through the viewer’s circles, self, or scoped admin authority; this new helper uses none of those checks. A public branch (no private wall) suffices to reproduce.
- Smallest repair: Resolve the viewer’s circles and supply the existing Person-visibility callback when projecting reviewer names; fail closed when no name is visible. Use the full birth facts already selected for the under-18 rule as well.


### F2 — Resubmitting a two-parent request reverses the graph/request lock order (severity 2)

- Location: `services/api/src/modules/change-requests/change-requests.service.ts:519–541`; new lock in `second-parent.ts:21`. Opposite order: `change-requests.service.ts:723–726`.
- Steps (fictional): Hari has a child proposal in `CORRECTION_REQUESTED` naming parents Bela and Dev. (1) Hari resubmits it, obtaining the request row lock at line 519; pause before `assertSecondParent`. (2) Admin Nima submits a review for that same request, obtaining the graph advisory lock, then waiting for Hari’s request row. (3) Hari reaches the new `assertSecondParent`, which waits for Nima’s graph lock.
- Actual: Each transaction waits for the other. PostgreSQL must abort one as a deadlock victim. A normal corrected submission or review fails; this is newly reachable even though the two transactions would otherwise serialize. The review locks before checking request state, so its eventual refusal does not prevent the deadlock.
- Expected: Concurrent answers/corrections serialize without a deadlock.
- Proof: Read the complete resubmit and review transaction paths and `assertSecondParent`; both locks are transaction-scoped and neither path releases its first lock before requesting the second.
- Smallest repair: Acquire the graph lock before locking the request in resubmit, matching `reviewInside` (including when adding a second parent during correction).

### F3 — Concurrent “replace parent” corrections commit both replacements (severity 2)

- Location: `apps/admin/src/components/LinkCorrectionDialog.tsx:64–71` (`save`); server `services/api/src/modules/genealogy/genealogy.service.ts:200–270,295–340`.
- Steps (fictional): Child Lila has one wrong parent, Om. Admins Tara and Milan both open Lila’s unchanged page. Tara chooses “Replace the wrong parent” with Sita; Milan chooses it with Gopal. Interleave the requests: add Sita, add Gopal, remove Om, remove Om again.
- Actual: The first three requests commit independently. Milan’s last request returns not found, but his added Gopal remains committed. Lila now has both Sita and Gopal as parents, although each admin intended to replace the same single edge. The dialog reports the partial failure but cannot undo or resolve it. A browser/app restart between add and remove similarly leaves the old and new links committed, with recovery state held only in React memory.
- Expected: Replacing a specific parent edge should either replace that still-current edge once, or reject a stale correction before creating another parent link.
- Proof: Read the complete dialog `save`/`check` paths, API client methods, and both server methods/repository methods. The graph lock covers each HTTP transaction separately. Add checks duplicate parent identity and cycles, but has no precondition that Om’s link still exists and no replacement operation identifier; remove checks only Om’s edge. Nothing rolls back the already committed addition.
- Smallest repair: One transactional replacement endpoint taking the old edge identity/version, new parent, and parent type; lock/check the old edge before adding, then remove it in the same transaction. Keep retries idempotent. Call this endpoint from the dialog.

## Suspicions needing verification

- Query cost (not a proved latency finding): `open-reports.service.ts:45–87` materializes the eligible posts before grouping all open cases and counting them; `LIMIT 50` limits output, not the work of those CTEs. A 2,000-person family with substantial post/report history needs an execution-plan check on representative fictional data. No database was run, so no claim of a slow plan or measured latency is made.
- Drain durability (not a proved loss finding): `platform/runtime/drain.ts:68–78` bounds waiting for active background passes to two seconds before closing Nest. Whether a provider outcome can be lost depends on the outstanding pass and shutdown-hook timing; no process/provider experiment was run. Do not treat this as demonstrated data loss.

## First three repairs

1. **F1:** Apply Person visibility to reviewer names; this is a privacy disclosure.
2. **F3:** Make parent replacement atomic and stale-safe; the current correction can leave unintended parent edges.
3. **F2:** Restore a consistent graph-before-request lock order; corrected submissions must not deadlock with reviews.

## Coverage and verification

Reviewed the requested commit log and change scope, concentrating on server authorization, the new report query and its existing read/decision paths, reviewer-name projection, second-parent submit/resubmit/application, archive/restore, drain and push changes, and the new admin parent correction. Findings above are static proofs with explicit interleavings, not claims of executed reproduction.

For app/server wording and versions 57–81 compatibility, no additional fault was proved. The new push kind is additive and the push-text change exports the existing text table; that observation is not a full compatibility certification for every old release. No latency claim is made for a 2,000-person family.

No production code changed; only this report was written. No tests, typecheck, Flutter, database, browser, network, installs, or full suites were run. Documentation whitespace check passed. Existing untracked `D:\\Jyphra\\dev-cache\\pnpm-store/` was left untouched. No fixes or regression tests were attempted in this reviewer task.


Hand-off: story REVIEW-101; branch `agent/REVIEW-101`; reviewed HEAD `a4d4f59b`. No review commit was created: `git add`/`git commit` could not create the worktree index lock because the linked Git metadata is read-only and outside the permitted folder. The completed report remains an untracked file in this folder. No push or merge was attempted.
