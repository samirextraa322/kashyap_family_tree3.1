export const PUSH_NOTIFICATION_PROVIDER = Symbol('PUSH_NOTIFICATION_PROVIDER');
export type PushProviderOutcome =
  | { status: 'ACCEPTED'; receiptHash: string }
  | { status: 'INVALID_TOKEN' | 'REJECTED' | 'UNKNOWN' | 'SKIPPED' };

/** Non-terminal deferral for calendar push (quiet hours or stale audience fence). */
export class CalendarPushDeferred extends Error {
  constructor(readonly resumeAt: Date, message = 'CALENDAR_PUSH_QUIET_HOURS') {
    super(message);
    this.name = 'CalendarPushDeferred';
  }
}

/** Batched sends add one definite, retryable outcome: FCM answered unavailable, internal or quota. */
export type PushBatchOutcome = PushProviderOutcome | { status: 'TRANSIENT' };

/** `eventType` only chooses the general wording of the notification. */
export interface PushFamilySource {familyId:string;familyName:string}
/** deadlineAt is a monotonic performance.now() deadline inside the claimed attempt lease. */
export interface PushBatchItem { deadlineAt?: number; authorize?:()=>Promise<boolean>; family?:PushFamilySource; token: string; deliveryId: string; eventType?: string; language?: string | null }

/** Acceptance is an authenticated provider acknowledgement, never device delivery. */
export interface PushNotificationProvider {
  send(token: string, deliveryId: string, authorize: () => Promise<boolean>, eventType?: string, language?: string | null, family?:PushFamilySource): Promise<PushProviderOutcome>;
  /**
   * E0-6: send up to 500 tokens in one call and answer per token, in input order. A rejected promise
   * means nothing is known about any item (callers record UNKNOWN, never resend).
   */
  sendBatch?(items: PushBatchItem[]): Promise<PushBatchOutcome[]>;
}
