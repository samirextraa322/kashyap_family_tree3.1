# Switching "one person in several families" on (`FAMILY_SEVERAL_ENABLED`)

Rehearsed on a local database with made-up families: `services/api/test/several-on-115.integration.spec.ts`
(switch off, data saved, switch on, switch off, on again). Nothing was switched on anywhere else.

## Verdict

**Not yet.** The rehearsal passes with the repairs below, but the existing database suites, run with the switch
forced on, have many failures that have not been looked at. Do not switch on until they are sorted into real faults
and test set-up that assumes one family.

## Faults found and repaired (all only with the switch on)

| # | Fault | Repair |
|---|---|---|
| 1 | Every family notice saved while off disappeared from the list and the unread number; unsent ones were not sent | migration 190 names the family on old and new rows |
| 2 | Private chat groups made while off disappeared | migration 190 |
| 3 | With any private branch, `/auth/me` and the other account pages answered 403 | `family-wall.ts` |
| 4 | An account in no family yet (new, or waiting to be let in) was refused on profile, notices, chat, posts, calendar | `request-place.ts`, `jwt.strategy.ts` |
| 5 | A connection between two families was told to one side only, or to nobody | `notice-family.ts`, migration 190 |
| 6 | With a private branch, notices belonging to no family failed for ever in the sender | `notification-dispatcher.service.ts`, `family-job.ts` |
| 7 | The Super Admin, if they have a place in a family, lost Members, Invitations, Audit, removal requests and the other whole-app pages | `family-context.ts`, `jwt.strategy.ts`, `portal-family.ts` |

## What the switch changes

**Server.** Every signed-in request is answered for one family: the one named in `x-family-id`, else the only
place, else the account's first family (reads only; a write answers `FAMILY_NOT_CHOSEN`). Account pages
(sign-in, sessions, own family list, personal direct chat) need no family. Roles are those held in that family.
`/me/home` and `/me/events` appear. `/capabilities` says `severalFamilies`. A person may join or start a second
family. The database's one-family guards are lifted for the server's own connections (migration 175).

**Worker.** Runs the preparation files in `database/backfills` (notices' family, indexes), 60–180 s after start,
recorded in `background_backfill_files`. Until it has finished, the switch counts as off everywhere. A process
with `ROLE=api` only watches for completion; one must run as `worker` or `all`. Timed jobs run family by family.

**Phone app.** Shows the family chooser and the shared Home once `/capabilities` says so, and then sends
`x-family-id`. Builds from before 29 Dec 2026 never send it: unchanged for a person in one family; a person in two
sees their first family and is told to choose a family when writing, which such a build cannot do. Which build
number first has the chooser was not checked.

**Admin portal.** `?family=<id>` picks the family; with several, one must be chosen. Whole-app pages show
"System administration · No family".

## Saved data at the moment of switching

- Nothing is moved or deleted. Places come from `family_memberships`.
- Notices (sent, unsent, read or not) and private groups get their family from migration 190, then the backfill.
- A connection notice between two families stays without a family and is read by those it was addressed to.
- Waiting requests (family codes, claims, invitations) can still be decided.
- Anything whose family cannot be worked out keeps none and is not shown in a family view.

Small differences a person in one family can notice: an owner or admin gets a branch-admin line for the whole
family in their profile; the "registered user" role line is gone; members may start another family;
`/families/mine` has extra fields.

## Switching off again

Nobody was locked out in the rehearsal: people with two families could sign in with a code and save their own
changes. Nothing was deleted. A person with two families sees only their first one until it is on again.
No rights crossed from one family to the other. Anything needing the second family is unavailable meanwhile.

## Step list

| When | Step | Check |
|---|---|---|
| Before | Deploy the code with this change, switch still off | `SELECT 1 FROM schema_migrations WHERE version = '190'` returns a row; app works as before |
| Before | Take a database backup | Restore file exists and its date is today |
| Before | Confirm one process runs with `ROLE` = `worker` or `all` | Its start log shows background jobs |
| Before | Count the failed and waiting notices | `SELECT status, count(*) FROM audit_outbox GROUP BY 1` (note the numbers) |
| Before | Release the admin portal with this change | Super Admin opens Members with the switch off |
| During | Set `FAMILY_SEVERAL_ENABLED=true` on every server process and restart | Log: `held off until background backfills are complete` |
| During | Wait (a few minutes on a small database) | Log: `SEVERAL_BACKFILL_READY`; `SELECT name, completed_at FROM background_backfill_files` all filled |
| After | One-family member: Home, notices, chat, groups, calendar, posts | Same as before; unread number unchanged |
| After | Super Admin: Members, Audit, removal requests | All open |
| After | Test person joins a second test family and switches | Each family shows only its own |
| After, for a day | Watch notices and errors | No new `FAILED` rows in `audit_outbox`; no run of 403 `FAMILY_NOT_CHOSEN` |
| To go back | Set the variable to `false` and restart | `/capabilities` no longer says `severalFamilies`; people can sign in |

## Test results

- Rehearsal: 10 of 10 pass.
- Plain tests: 219 suites, 2049 tests pass, and `tsc` is clean. Run before the Super Admin repair (fault 7).
- Portal family unit tests and portal `tsc`: pass.
- All database suites with the switch forced on, 30 at a time (10 of 11 groups ran, then stopped):
  suites failed 13, 20, 15, 21, 19, 6, 18, 11, 5, 0; tests failed 59, 120, 69, 101, 124, 38, 95, 74, 19, 0.
  **Not analysed.** The switch was forced in test code, so part of this may be set-up that skips preparation or
  family places; that is a guess until checked.
- Not run with the repairs: `several-family-off-parity`, `several-shared-off-parity`, `speed-59`, the other database
  suites with the switch in its normal state, `test/architecture` after the last change.

## Not checked

- Whether the Super Admin and other global role holders are owner or admin of their own family. Inside a family only
  that family's rights apply, so **check before switching on**:
  `SELECT r.role, m.role FROM user_roles r LEFT JOIN family_memberships m ON m.account_id = r.user_id AND m.status = 'ACTIVE' WHERE r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN')`.
- Members and Settings pages list only the branches of the Super Admin's own family.
- Push delivery to a real phone, Playwright, Flutter, and older app builds were not run.
- A database of real size: migration 190 updates saved rows under a 60 s statement limit.
