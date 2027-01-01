# PORTAL-81 — Members, Invitations, Audit, Removal requests and Settings with contents

Looked at 360 and 1280 wide with a mocked API and made-up data. Each repair has a test in `e2e/portal81.spec.ts` that failed on the old page.

| # | Page | What went wrong | Repaired |
| --- | --- | --- | --- |
| 1 | Removal requests | The second approver's "erase" question named the person who **asked**, not the person to be erased. Now the chosen record is named, and erasing waits until its name is read. | Yes |
| 2 | Removal requests | A lost reply said "That did not work" and left old buttons; success said only "Saved."; on a phone the message was off screen; nothing said the asker is not told. | Yes |
| 3 | Members | A done suspension or role change could be reported as failed (lost reply, or the re-read failing). | Yes |
| 4 | Members | Role questions did not name the branch or say who is told; the suspend question did not say the reason may be shown to that person. | Yes |
| 5 | Settings | A refused or unanswered save closed the panel, threw away the reason and said "Could not load settings". A good save said nothing. | Yes |
| 6 | Invitations | After Undo join, rows from "Show more" vanished; a lost reply was called a failure; messages appeared far from the button. | Yes |
| 7 | Audit | A failed check or older page said "Could not load audit history"; a failed load also said "No records match"; a healthy check had a warning colour and a broken one showed a code. | Yes |
| 8 | Audit | Searching "Account suspend", as the list writes it, found nothing. | Yes |
| 9 | Audit | Technical delivery panels (ISO times, IDs, "OTP", worker codes) fill several phone screens above the history. | No |
| 10 | Invitations, Members | Person-name links are under 44 px high. | No |
| 11 | Invitations | A filter can be changed while "Show more" is loading, so rows of the old filter may be added. | No |

## Needs the server or the owner
- The removal list is the first 200 by due date, decided ones included (`person-removal.service.ts`). Past 200 requests, new ones would not have shown. Repaired by the manager: open requests come first.
- Nobody is sent a message when a removal is decided. The owner should say who tells the asker, or the server should send it.
- A suspension reason is returned to the suspended person by `jwt.strategy.ts` and phone sign-in. The owner should decide whether administrators' reasons are meant to be read by them.
- Settings history gives only an account id, so every change shows as "Administrator". The server would need to send the name.
- Audit search needs the exact action name. A list of actions from the server would let the page offer a choice.
- Turning on "Bikram Sambat date conversion" needs only a reason, with no second question. The owner should decide whether it needs one (D-04).

## Not looked at
The live portal and a real server (all replies were mocked). Dialogs for restoring an account and the first approval were not pictured, and no keyboard or screen-reader pass was made.
Specs that need a live API (`audit`, `push-investigation`, `application-settings`, `admin-real-2`) were not run.
