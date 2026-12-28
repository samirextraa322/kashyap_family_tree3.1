import { accountOwnsPersonSql, familySqlScopeEnabled } from '../../common/family/request-place';
/**
 * One person can hold several accounts, so some pairs of accounts never count as a second opinion for each other.
 * This is that rule, in one place. A join that was undone no longer counts, and time alone changes nothing.
 *
 * Two accounts are not independent when:
 * 1. one gave the other its place by a relative's invitation or a QR code (one step), or
 * 2. one stands above the other in the line of who brought whom in, or
 * 3. both lines meet at one account, and a QR join nobody has confirmed lies on either side below the meeting.
 *
 * The line goes up from an account through joins nobody independent has backed, and stops at an account that stands
 * by itself: one that joined another way (reviewed by an administrator, an administrator's invitation, a founder)
 * or whose QR join a second relative confirmed. A relative's invitation records no such second word: only the
 * inviter answers it. So it never ends a line. It also does not by itself tie two branches together (rule 3):
 * nearly every real family comes from one founder, and brothers and sisters invited that way would then never
 * confirm each other again.
 *
 * `a` and `b` are SQL expressions for account ids, never request values.
 */
export function notIndependentSql(a: string, b: string): string {
  return `(${oneStep(a, b)} OR ${oneStep(b, a)} OR EXISTS (WITH RECURSIVE ${line('ind_a', a)}, ${line('ind_b', b)}
    SELECT 1 WHERE (${a})::uuid IN (SELECT id FROM ind_b) OR (${b})::uuid IN (SELECT id FROM ind_a)
       OR (EXISTS (SELECT 1 FROM ind_a JOIN ind_b USING (id))
         AND EXISTS (SELECT 1 FROM qr_join_codes ind_q
               WHERE ind_q.status = 'USED' AND ind_q.vouched_at IS NULL AND ind_q.used_by IN (
                 (SELECT id FROM ind_a EXCEPT SELECT id FROM ind_b) UNION ALL (SELECT id FROM ind_b EXCEPT SELECT id FROM ind_a))))))`;
}

/** The inviter is the account that sent it, or whichever account holds the inviter's place now. */
function oneStep(inviter: string, newcomer: string): string {
  const same = (alias: string) => familySqlScopeEnabled() ? `(${alias}.inviter_user_id = ${inviter} OR EXISTS(SELECT 1 FROM user_accounts holder WHERE holder.id=${inviter} AND ${accountOwnsPersonSql('holder',`${alias}.inviter_person_id`)}))` : `(${alias}.inviter_user_id = ${inviter} OR ${alias}.inviter_person_id = (SELECT person_id FROM user_accounts WHERE id = ${inviter}))`;
  // The aliases must differ from the callers' own: `newcomer` may be a column of the caller's qr_join_codes row.
  return `(EXISTS (SELECT 1 FROM relative_invitations ind_i WHERE ind_i.status = 'JOINED' AND ind_i.opened_by = ${newcomer} AND ${same('ind_i')})
    OR EXISTS (SELECT 1 FROM qr_join_codes ind_c WHERE ind_c.status = 'USED' AND ind_c.used_by = ${newcomer} AND ${same('ind_c')}))`;
}

/**
 * The account and everybody above it, as a recursive table. UNION drops an account already seen, so a loop ends.
 * There is no depth limit on purpose: a limit would be passed by making the chain one longer.
 */
function line(name: string, account: string): string {
  return `${name}(id) AS (
    SELECT (${account})::uuid
    UNION
    SELECT up.id FROM ${name} w CROSS JOIN LATERAL (
      SELECT j.inviter_user_id, j.inviter_person_id FROM qr_join_codes j WHERE j.used_by = w.id AND j.status = 'USED' AND j.vouched_at IS NULL
      UNION ALL
      SELECT r.inviter_user_id, r.inviter_person_id FROM relative_invitations r WHERE r.opened_by = w.id AND r.status = 'JOINED'
    ) came CROSS JOIN LATERAL (
      SELECT came.inviter_user_id AS id
      UNION ALL
      SELECT holder.id FROM user_accounts holder WHERE ${accountOwnsPersonSql('holder','came.inviter_person_id')}
    ) up)`;
}
