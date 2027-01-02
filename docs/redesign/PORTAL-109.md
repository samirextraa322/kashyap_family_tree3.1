# PORTAL-109 — follows, honest saves, private drafts, field descriptions

Job B of `REVIEW-107.md`: F6, F2, F1, F3, F10. All five were true in the code. No migration, package or switch.

- **F6.** `lib/browser-drafts.ts` owns the portal's tab keys (story drafts, the calendar's pending-create record).
  They go on sign-out, refused sign-in, sign-out or account change in another tab, a new sign-in, and when a tab
  that slept through one of these opens again. A chosen sign-out asks first if this or another open tab holds a
  story draft.
- **F2.** Who is told about a record is decided by each follow row, with a fixed number of database reads.
  `GET /notifications/follows` with `limit`/`cursor` lists every follow, 50 at a time. Without them it answers as
  before (newest 200), so the phone app still cannot list older ones.
- **F1.** The paged answer carries a name only when the reader may see it, a person link only when the page may be
  opened, and `active:false` for a follow that sends nothing now. Those can still be ended.
- **F3.** Write and read-after-write fail apart: branches, culture story editor, weekly questions, annual
  reminders, group management, message reports, media operations, imports (uploads, check, choices), family
  picture preview, following.
- **F10.** `Field` puts `aria-describedby` and `aria-invalid` on the control named by `htmlFor`.

Tests: `services/api/test/follows-all-reachable.integration.spec.ts`, `e2e/portal109.spec.ts`.

Not covered: a picture chosen but with no text typed is not a stored draft, so sign-out does not ask about it.
Of the F3 places, browser tests cover branches, weekly questions and the story editor; the others have none.

## NEXT-87 (after joining PORTAL-108)

- **Who a follow tells.** `who-may-open.integration.spec.ts` compares every follower's notice and list row with what
  their own request for the page answers. It found that the first version told, and named, people of another family
  and people a private branch hides the person from; that it read an account that is not a verified member as one;
  and that a private branch made the row itself vanish from the list. All repaired. The walls are now asked once for
  the whole set of followers (`accountsWalledFrom`).
- **Family settings.** The name box is filled only from the stored English name; the hint shows the Nepali name.
  Branch and group forms already hold stored values only.
- **Map.** A filter or refresh no longer refills the household form; a new version of the record does.
- **Try again** added to family settings and to the several-families gate. Every other portal page already had one
  (each page was opened with its data reads failing).
- **Calendar specs.** The family config now sends `Origin`, as the root config does.
- Tests: `e2e/next87.spec.ts` (family name, chat reconnect, map form, try again).
