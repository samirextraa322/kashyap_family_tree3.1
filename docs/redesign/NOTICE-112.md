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

Proof: `services/api/test/notice-walls.integration.spec.ts`.

## Left open

- A join request that loses its place because somebody else is placed on it (approval or "other place") is ended by
  `claims/person-join.ts` before the approval path looks for competitors, so `FAMILY_CODE_JOIN_ENDED` is never made and
  the applicant is not told. Found while testing; not part of this job, not changed.
- Inbox lines already recorded for reminders and family-code reviews stay listed (general wording only).
- The batched calendar push does not ask the actor wall at its first sending; it checks the host, and retries are covered.
- Several-family home unread counts do not include an outsider's own refusal. The notice list does.
- A birthday is not sent to people of a connected family that the family wall already keeps the person from.
