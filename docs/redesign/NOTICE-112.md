# NOTICE-112: background notices keep the same walls as requests

Repairs REVIEW-111 F1 to F4 and the two suspicions. No sentence, feature switch or migration changed. All findings were true.

## The rule now

What is asked for at the first sending is asked again at every later one: retry, device (FCM) callback, and for notices
about a person also the list, the counts, marking as read and the tap target.

| Finding | What was open | Where it is asked now |
|---|---|---|
| F1 birthdays, F4 remembrance days | No family wall or private branch when made; nothing asked again afterwards | `calendar/person-notices.ts`, one piece: one facts statement for all receivers, with `accountsWalledFrom` and the circles. Used at making, sending, retry, device, list, count, home unread counts, tap target. Held if it cannot be asked. |
| F2 reminders | Retry and device did not ask `reminderTarget` | `stillToBeTold` in the dispatcher |
| F3 own result | An applicant outside that family got nothing | `ownJoinResultSql`: their own refused or ended request only, without the family's name or id |
| (a) own result, hidden reviewer | Dropped because the actor was hidden | `ownRequestSql`: it arrives; the name stays behind the wall |
| (b) code reviews and request chat | Receivers fixed when the notice was made | `family-code-join-notices.ts`: request still waiting, role still held, no block |
| Other rows | Private-branch actor/host/post filter at first sending only; claim, addition and follower rechecks on a retry only with several families on | Asked on every later sending |

Proof: `services/api/test/notice-walls.integration.spec.ts` (walls, receipt, Home) and `join-ended.integration.spec.ts`
(the table below).

In one full run of the affected database files, five `notice-walls` tests failed: receivers were missing after a retry,
and a failed case then left its change in place for later ones. The file passed in all 13 later runs on the same code.
The cause is not known.

## Every way a waiting family-code request ends without its applicant

Each makes one `FAMILY_CODE_JOIN_ENDED` (the sentence that existed, nobody named) in the transaction that ends it.
The shared piece is `database/repositories/family-code-ended.ts`.

| Way | Covered by | Driven by a test row |
|---|---|---|
| Place taken by an approved claim | `claims/person-join.ts` `joinAccountToPerson` → `endRequestsWithoutPlace` | yes |
| By a person invitation | same line | yes |
| By a close relative's invitation | same line | yes |
| By a QR code | same line | yes |
| By an admin adding a newcomer | same line | yes |
| By a distant relative's second yes | same line | yes |
| By "other place" for another applicant | same line (the second path in the approval service is removed) | yes |
| By plain approval of another applicant | same line | no: one waiting request per place is a database rule |
| Merge: the record that stays has an account | `person-merge.ts` → `endRequestsWithoutPlace` | yes |
| Merge: somebody waits for each record | `person-merge.ts` → `closeEndedRequests` | yes |
| Record archived (asked for, or stood beside) | `genealogy.service.ts` `archivePerson` → `endRequestsWithoutPlace` | yes |
| Record closed by a link-sample revert, a sole-admin undo, an import rollback | the same call in each | only the shared call itself |
| Code revoked, waiting removed or not | `family-codes.service.ts` `revoke` → `tellRequestsEnded` | yes, both |
| Owner takes the applicant out | `families.service.ts` `leave` → `tellRequestsEnded` | yes |
| Family closed | no code closes a family | none |

Nothing is sent to the one who got the place, or when the applicant withdraws, leaves or closes the account.
Revoking without removing leaves the row in the admins' queue, as the choice says; the applicant is told then,
because their app already reads it as ended, and nothing later tells them again. A device receipt and Home's unread
number now include the applicant's own result.

## Left open

- A request also stops being usable, with no row ended and no notice, when its code expires, its maker leaves or is
  suspended, or the place is marked deceased.
- An account that came only to ask is signed out when its request ends, as before. Its phone gets no push; the line
  is in the list at the next sign-in.
- Codes revoked before this change told nobody, and their kept rows are not told later.
- Inbox lines already recorded for reminders and family-code reviews stay listed (general wording only).
- The batched calendar push does not ask the actor wall at its first sending; it checks the host, and retries are covered.
- A birthday is not sent to people of a connected family that the family wall already keeps the person from.

## The unexplained failure, explained

`UPDATE ... WHERE id IN (SELECT ... LIMIT 1 FOR UPDATE SKIP LOCKED)` may be answered as a nested loop that asks the subquery
again for every row. Each time it skips the row already taken and locks the next, so the claim takes **all** waiting rows
while the code handles only the first. The others stay `PROCESSING` until their lease ends (60 s) and go out late. PostgreSQL
chooses this plan by itself when it believes the table is nearly empty. On a temporary table 5 of 28 plans did it;
`id = ANY(ARRAY(SELECT ...))` is asked once in every plan (0 of 10).

Repaired in seven statements: retry and recovery of messages, the calendar push batch, event audiences, analytics, retention
(two places). `notice-walls` forces that plan (the old claim reaches 1 of 4 receivers, the new one all 4), and
`architecture/ratchets` refuses the old form anywhere in `src`.
