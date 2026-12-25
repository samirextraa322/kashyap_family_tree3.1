# Who gets into the family tree: two rules for the main admin

Written before the code (LAST-GAPS, 25 Dec 2026). Both answer a newcomer's own "Ask to be added" request
(`genealogy_change_requests`, type `ADD_ME`). Code: `services/api/src/modules/newcomers/newcomers.service.ts`.
Tests: `services/api/test/last-gaps.integration.spec.ts`.

## 1. The first person of an empty tree (`POST /newcomers/:id/add-first`)

Allowed only when **all** of these hold, checked inside one transaction that holds the tree lock:

1. The tree is empty: no person record that is not archived. One record, living or dead, and the ordinary way applies.
2. The one who answers is a main admin (`SUPER_ADMIN`) now, read again from the database.
3. The newcomer asked, and the request still waits. The admin cannot answer their own request.
4. The newcomer's account is active, has a verified number or e-mail, a saved name and birth date, no place in the
   tree and no open claim.
5. They are certainly 18 or older. Somebody who may be a child is only ever added below a parent.
6. The admin names the branch. Nothing is guessed: no relatives, no gender. The birth date is marked as self-reported.
7. The newcomer becomes an ordinary member. No admin role comes with being first.

Two newcomers at the same moment: one becomes the first person, the other is refused and is added as a relative.

## 2. The same person with a new number or e-mail (`POST /newcomers/:id/move-join`)

What happens at sign-in: an account belongs to a phone number or an e-mail. A new one makes a new, empty account. The
app never compares names, and never joins the two by itself. The way back is to sign in with the old number or e-mail;
from there an e-mail can be linked in Settings.

When the old one is lost, a main admin may move the place. It is one undo and one approval, together or not at all.

- **Undo checks** (as for an upheld dispute or an undone invitation): a main admin now; not the owner of the old
  account; not close family of the record; not the relative who confirmed the invitation; no open dispute or claim.
- **Approval checks** (as for any newcomer): the new account asked and still waits; it is not the admin's; active,
  verified, with saved details, and no other place; the record is living, not archived and has a branch.
- A reason is written: how the admin knows it is the same person. The admin sees when the old account last signed in.
- An old account that holds an admin role is refused until that role is taken away. Roles never move.
- Afterwards the old account has no place and no member access. As with any undone join it leaves the family's chats
  and groups, its posts for relatives are taken away, and its event answers are asked again of the new account.
- Because it was the right person, their stories and what they wrote about themself stay on their page.
- Recorded twice: the old join as undone, the new one as approved, both with who and why.
- The old account is told on its Home page for 30 days, so a wrong move is noticed. It can be undone as any join.
- The newcomer is never told whose account holds the record. A branch admin is told only that one does.
