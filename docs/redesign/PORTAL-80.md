# PORTAL-80 — reports and devices, looked at with something in them

PORTAL-63 could only look at these pages empty.

- **Event reports:** an admin had to remove or dismiss a photo without seeing it.
  "Look at the photo" now opens it, only when pressed, through the existing photo
  route with its existing rules. If the account may not open it, the page says so.
- **Event reports:** a refused decision said "Could not load reports" although the
  list was there. It now gives the real reason, and a second decision waits for
  the first.
- **Devices:** the next page replaced the first, so "This device" disappeared.
  Older devices now join the list and stay when loading more fails.
- **Devices:** plain words instead of "sessions", "client" and "expires".
- **Duplicates:** read; a member's note is already shown. Nothing changed.

Checks: `e2e/portal80.spec.ts` (4), `review-33.spec.ts` (4), typecheck, build.
No server change. Not looked at: the live portal, Members, Invitations, Audit,
Removal requests and Settings with real contents.

Open question for the owner: a moderator outside an event's audience may remove a
reported photo but not see it. Should the report itself allow a look?
