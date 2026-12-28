# R5 partial handoff

Branch agent/SEVERAL, base 9beec124 (includes NEXT-55). No commit or push.

Implemented: migration 167 defers the first-family photo copy to activation, locks the current account, excludes evidence and removed/replaced assets, and records completion once. Scoped uploads/removals update the selected person and the legacy family's compatibility cache only. Shared assets survive another family's removal. Account deletion clears person avatars. The off path adds no database calls for these photo operations.

Family SQL now refuses unscoped execution while enabled, including jobs and sockets. The family-wall load-time cache was removed. SQL call-site inventory: SEVERAL-R5-SQL.md; architecture test follows helper wrappers to detect module-load capture. This conservative name-based check is not a full semantic or alias-aware proof.

Joining resolves the target-family membership, preserves the legacy pointer, checks competing ownership and leaves second-place creation blocked by the database except in fixtures. Code requester routes validate their own source family; waiting B does not replace active A. Undo scopes roles, invites, posts and chats with known source provenance to the target family. Account-wide QR closure is avoided when another membership survives.

## Verification

After NEXT-55 merge: TypeScript passed. All seven architecture files passed, each separately. request-place (3), relative-invitations unit (5), family-code-join-review (18) passed.

PostgreSQL, one file at a time through the existing local wrapper: several-family-joins 4/4; several-family-photos 3/3; several-family-reads 9/9; undone-join 7/7; person-invitations 12/12; relative-invitations 21/21.

Before proof: temporarily restored all changed server sources to HEAD in a finally-protected script, retained the new tests, and ran several-family-joins. T05, T06 and T12 failed, then all four passed with the working edits restored. Limitation: the old T12 test failed during its join setup, so this does not independently prove the undo-specific assertion fails on the old code. Photo and SQL architecture regressions have not been executed against restored old sources.

## Not finished

R5 is not complete. Join-time copy/new name/photo choice (decision 28) is not wired through the entry points. Full several-family start, unlink and leave journeys and their concurrency/receipt matrix remain incomplete. Relative-invitation withdrawal still needs an explicit pending-family target adapter. Chats lacking source-family metadata are preserved, not guessed; later socket/job migrations are not implemented and enabled unscoped SQL refuses execution. Account-deletion/evidence edge coverage, missing-details off parity, and exact off-path database-call-count proof need additional tests. Do not enable the feature based on this handoff.

## Files and SQL

Changed server areas: common/family/request-place; database/repositories/separate-account; auth module/context/wall; claims service/index/person-join/relative-invitations; family-code-join service; profile service/account-deletion. Added request-place regression, family-sql architecture check, several-family joins/photos integration files; adjusted several-family reads photo test. Inventory and this report are in docs/redesign.

Forward PostgreSQL file: database/migrations/167_scoped_profile_photos.sql. Rollback file: database/migrations/167_scoped_profile_photos.down.sql. Migration 166 is unchanged. No package, lockfile or app.module edits. Work spans the shared auth/common and identity/profile lanes under the owner's direct instruction.

Next: finish the missing R5 paths and strengthen independent before/after proofs before review or activation. No test command remains running; shared existing database services were not stopped.
