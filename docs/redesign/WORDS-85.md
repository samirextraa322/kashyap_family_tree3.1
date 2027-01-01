# WORDS-85: nobody loses what they typed, nobody misses what went wrong

Two faults first found in My change requests (commit `bfbd3fcd`):

- **A.** A reload (pull down, a refresh button, a timer) replaced or wiped unsent input.
- **B.** An error or result appeared where the person could not see it after pressing the button (320×640, text ×2).

"Back" below means the phone's back button with unsent words.

## App-wide reloads

- App language and dark mode only rebuild the screens (the `MaterialApp` key changes with the session alone), so typed words stay.
- Coming back to the app refreshes the outbox, push and capabilities. It does not rebuild open forms.
- A change of sign-in clears forms on purpose. That is left as it is.

## Repaired

| Screen | Fault | Repair |
|---|---|---|
| Chat group details | A: pull down, any member action or a failed save replaced the typed name and description. B: errors at the top. Back lost edits. | Changed boxes keep their words; a lost connection no longer removes the form; error beside the button pressed; back asks. |
| Policy acknowledgements | A: pull down removed the tick. B: failed confirmation at the top of a long page. | Tick kept for the same text (id and content hash); error above that confirm button. |
| Household area editor | B: save failure at the top; "Required" under boxes far above Save. Back lost seven boxes. | Failure above Save; first invalid box brought into view; back asks. |
| Wrong person linked | B: failed photo upload said at the top. Back lost the reason and photos. | Said above the photo button; back asks. |
| Claim status (correction) | A: "Refresh status" replaced the words and removed photos and ticks. B: errors at the top. Back lost words. | Words kept; photos and ticks kept while the request's version is the same; errors beside their buttons; back asks. |
| Claim profile | B: failed send and failed upload said far from their buttons. | Each above its button. |
| Yearly reminders | B: errors and the preview at the top or above the list. | Beside the button or inside the row. |
| Reported comments | B: failed review or restore said at the top. | In that comment's card. |
| Family connections (link requests) | B: results and errors near the top while buttons are in cards far below. | Brought into view. |
| New branch | B: "name needed" under the name boxes, button far below. | Moved above the button. |
| My family | B: failed admin or code setting said at the top. | The page moves to it. |
| Connected families | B: refusal card under the buttons, off screen. | Brought into view. |
| Add memorial page | Back left the whole three-step form and lost it. | Back goes one step; on the first step it asks. |
| Invites | B: failed cancel said above the Invite button, cancel buttons are below. | Snack bar, as for family codes. |
| Ask to be added | A: "Try again" replaced a typed name. | Filled only when the box is empty. |
| Event change (dialog) | B: failure at the end of the scrolled form, buttons fixed below. | Scrolled to, as the create dialog does. |
| Event page | B: failed reply said far below the reply buttons. | Above the reply buttons. |
| My birth date; man or woman | B: failure under the Save button. | Above the button. |
| Comments | B: a comment that did not go was said at the top of the list. | Above the comment box. |
| New video | Back lost the caption and chosen video. | Back asks. |

The leave question is the one from Our Roots, moved to `widgets/throw_away_question.dart` and used by both.

## Checked and left as it is

| Screen | Why safe |
|---|---|
| My change requests, change request, person page, review queue | Done before this job; not touched. |
| Sign in | Error above the button; draft remembered; nothing reloads the boxes. |
| Authenticator, change password | Boxes are not reloaded; the error is above the button. Not measured separately. |
| Profile privacy | No reload while editing; notice above Save; already asks on back. |
| Household map list | Pull down does not touch the district filter. |
| Event roster, people search, person finder, help, culture, chat search | A search box or filter only; nothing reloads it. |
| Person invitation, same person, link request create, add close family, write article, Our Roots | Errors at the button; drafts kept or leave question already there. |
| Shraddha day form | Error above Save; small optional boxes. |
| Branch detail | Boxes only in dialogs, errors above their buttons. |
| Community post editor | Drafts kept, asks about what cannot be kept. |
| Community review, sharing, reel upload error | No reload; reel error already above the button. |
| Community feed and filters, follow manager, notification settings | Choices apply at once; nothing is pending. |
| New family steps, first people, family step, QR scan | Words handed up as typed; errors above buttons. |
| Join by family code, add yourself, admin join review, connect ask and answer | Errors at the buttons; typed words stay in state. |
| Family code chat, unplaced chat, chat conversation, new group | Composer is not reloaded; failures shown beside it, in a banner outside the list or in a snack bar. |
| Distant-join views (how related, second yes, place not known, find their place) | Action errors already sit above the buttons; load errors replace the page. |
| Guest picker (audience) | Nothing reloads the choices; error above the button. |
| Invite a relative, family code box, no family yet, report dialog | Message filled once; errors at the buttons. |
| Profile photo editor | A reload does not clear a picked photo being cropped; errors above buttons. |
| Calendar, family events, our roots page, tree | No forms; filters only. |
| Delete account | Measured: after a failed deletion the message at the top is fully on screen. Moving it to the button showed less of it, so it was not moved. |
| Sign-up profile (birth date) | Measured: after "Save" the message under the only box is on screen. |
| Add image to a post (failed upload) | Measured: the message at the top is fully on screen. Above the button it was cut off, so it was not moved. |

## Known small edges, not changed

- Event photos and the Shraddha section show a failure just under the button; if the button sits at the very bottom edge the words can be a line below the screen.
- The join-by-code family switcher (`family_places_view`) shows its error under the list.
- Reported comments: the typed review note is lost when the send fails, because its page has already closed.
- Add image: back does not ask about chosen photos (there are no typed words).
- A long message put above a button that sits at the very bottom edge starts where the button was, so its last lines (and the button) can be below the screen until a scroll.
- The community post editor's "Write a few words" check was read, not measured.

## What was run

From `apps/mobile`, each command through `kft-heavy.sh`, on the final code:

- `flutter analyze --no-pub`: no issues.
- `flutter test` on 129 files (the tests naming a changed screen's class, `theme_guard_test.dart` and `words_85_test.dart`): 2686 passed, 8 skipped, none failed.
- `words_85_test.dart`: 29 repairs, each in English and Nepali, 58 passed.
- The same test with every changed file put back to `bfbd3fcd` (the new `throw_away_question.dart` left in place): 0 passed, 58 failed. So each test fails on the old code. It shows the test fails there, not that every failure was read line by line.

Three changes first made were dropped, because measuring showed the old screen already kept the message on screen (delete account, sign-up birth date, add image; see the table).

## Not checked

- No real phone or emulator; everything is a widget test at 320×640, text ×2. The real keyboard, the system back gesture and predictive back were not tried.
- Dark mode was not looked at for the moved messages, and no pictures were compared.
- The whole Flutter suite was not run.
- Screens listed as safe were judged by reading the code; only the three named above were measured.
- The tests check that the middle of a message is on screen, not every line of a long one.
