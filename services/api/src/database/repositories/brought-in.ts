/**
 * SQL, true when one of the two accounts gave the other its place by an invitation, whichever way round.
 * One person can hold both accounts, so neither counts as a second opinion for the other, however long ago it was.
 * `a` and `b` are SQL expressions for account ids, never request values. A join that was undone no longer counts.
 */
export function broughtInSql(a: string, b: string): string {
  const joined = (inviter: string, newcomer: string) =>
    `EXISTS (SELECT 1 FROM relative_invitations i WHERE i.status = 'JOINED' AND i.opened_by = ${newcomer}
       AND (i.inviter_user_id = ${inviter} OR i.inviter_person_id = (SELECT person_id FROM user_accounts WHERE id = ${inviter})))`;
  return `(${joined(a, b)} OR ${joined(b, a)})`;
}
