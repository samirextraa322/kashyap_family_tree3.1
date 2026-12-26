import { ForbiddenException } from '@nestjs/common';

type Query = { query(text: string, params?: unknown[]): Promise<{ rows: unknown[] }> };

/** How long somebody who joined by a QR code has to wait, unless a second relative says they know them. */
export const QR_TRIAL_DAYS = 7;

/**
 * SQL, true while the account joined by a QR code and only its inviter stands behind it. It reads, chats and
 * answers events like any member, and speaks for nobody else yet. `account` is a SQL expression, never a request value.
 */
export function onTrialSql(account: string): string {
  return `EXISTS (SELECT 1 FROM qr_join_codes trial WHERE trial.used_by = ${account} AND trial.status = 'USED'
    AND trial.vouched_at IS NULL AND trial.used_at > CURRENT_TIMESTAMP - INTERVAL '${QR_TRIAL_DAYS} days')`;
}

/** Refuses what a member on trial cannot do yet: invite, bring in, confirm, or become a guardian. */
export async function assertNotOnTrial(tx: Query, accountId: string): Promise<void> {
  if ((await tx.query(`SELECT 1 WHERE ${onTrialSql('$1::uuid')}`, [accountId])).rows.length) {
    throw new ForbiddenException({ errorCode: 'QR_TRIAL', code: 'QR_TRIAL', message: 'You joined a short time ago. This opens after 7 days, or when another relative says they know you.' });
  }
}
