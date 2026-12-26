/** QR-JOIN: a close relative shows a code on their phone; the person beside them scans it and is in. */

export interface QrJoinCodeDto {
  id: string;
  /** A link in the app's own scheme, with the secret after '#'. Shown only as a QR code. */
  link: string;
  expiresInSeconds: number;
}

export type QrJoinCodeState = 'OPEN' | 'EXPIRED' | 'CLOSED' | 'JOINED' | 'UNDONE';

export interface QrJoinStatusDto {
  status: QrJoinCodeState;
  joined?: {
    /** The account that joined, when it had a name of its own; contact is shortened. Null for a new account. */
    account: { name: string | null; contact: string | null } | null;
    /** Seconds left for the inviter to undo this themselves; 0 when over. */
    undoSecondsLeft: number;
  };
}

export interface QrJoinPreviewDto {
  person: { nameNe: string | null; nameEn: string | null };
  inviter: { nameNe: string | null; nameEn: string | null };
  /** Set while a minimum age applies: the newcomer must say they are at least this old. */
  minimumAge: number | null;
}
