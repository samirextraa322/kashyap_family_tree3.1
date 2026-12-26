import type { AuthSessionDto } from './auth';

/**
 * QR-JOIN: a close relative shows a code on their phone and the person beside them scans it. Both phones then
 * show the same number, and nothing is made or joined until the relative says that the numbers match.
 */

export interface QrJoinCodeDto {
  id: string;
  /** A link in the app's own scheme, with the secret after '#'. Shown only as a QR code. */
  link: string;
  expiresInSeconds: number;
}

/** WAITING: a phone scanned it and the inviter has not answered. MATCHED: the inviter said yes; the phone is joining. */
export type QrJoinCodeState = 'OPEN' | 'WAITING' | 'MATCHED' | 'EXPIRED' | 'CLOSED' | 'REFUSED' | 'JOINED' | 'UNDONE';

export interface QrJoinAccountDto { name: string | null; contact: string | null; }

export interface QrJoinStatusDto {
  status: QrJoinCodeState;
  waiting?: {
    /** Four digits, shown on both phones. */
    matchNumber: string;
    /** The account that asks, when somebody already signed in scanned it; contact is shortened. Null for a new account. */
    account: QrJoinAccountDto | null;
    secondsLeft: number;
  };
  joined?: {
    account: QrJoinAccountDto | null;
    /** Seconds left for the inviter to undo this themselves; 0 when over. */
    undoSecondsLeft: number;
  };
}

export interface QrJoinPreviewDto {
  person: { nameNe: string | null; nameEn: string | null };
  inviter: { nameNe: string | null; nameEn: string | null };
  /** Set when the newcomer must say they are at least this old: always, unless the record shows it. */
  minimumAge: number | null;
}

/** What the phone that scanned gets. The secret stays on that phone; only it can finish. */
export interface QrJoinRequestDto {
  requestToken: string;
  matchNumber: string;
  expiresInSeconds: number;
}

export type QrJoinFinishDto = { status: 'WAITING'; secondsLeft: number } | { status: 'JOINED'; session?: AuthSessionDto };

/** What a member who joined by a code should know about their own account. */
export interface QrJoinMeDto {
  /** Nothing to sign in again with yet. */
  needsEmail: boolean;
  /** A first email that is not added yet. */
  emailWaiting: { id: string; until: string } | null;
  /** The account goes for good at this time, unless its owner keeps it. */
  deletionAt: string | null;
  /** Until then this member does not yet invite, bring in or confirm anybody. */
  trialUntil: string | null;
}

/** A join by QR code of a close relative, for the one who showed the code and for the close family. */
export interface QrJoinRecentDto {
  id: string;
  person: { id: string; nameNe: string | null; nameEn: string | null };
  inviter: { nameNe: string | null; nameEn: string | null };
  mine: boolean;
  joinedAt: string;
  /** The inviter's own undo; 0 for everybody else and when it is over. */
  undoSecondsLeft: number;
  /** A second relative already said they know this person, or the first days are over. */
  confirmed: boolean;
  /** The caller may say "I know this person". */
  canConfirm: boolean;
  /** A first email added to the account in the last days. */
  email: { id: string; waitingUntil: string | null } | null;
  deletionAt: string | null;
}
