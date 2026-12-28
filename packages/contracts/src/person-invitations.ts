import type { FamilyJoinProfileChoice } from './families.js';
export interface IssuePersonInvitationDto {
  creationKey: string;
  personId: string;
  recipient: { channel: 'EMAIL' | 'PHONE'; value: string };
  expiresInHours?: number;
  reason: string;
}
export interface PersonInvitationReceiptDto {
  id: string;
  expiresAt: string;
  status: 'PENDING' | 'EXPIRED' | 'REVOKED' | 'REDEEMED';
  /** Returned on first issuance only. Never include in logs, analytics or URLs. */
  token?: string;
  alreadyIssued: boolean;
  tokenRecovery: 'RETURNED_ONCE' | 'REVOKE_AND_REISSUE';
}
export interface RedeemPersonInvitationDto { token: string; joinProfile?: FamilyJoinProfileChoice; }
export interface PersonInvitationRedemptionDto { status: 'LINKED'; personId: string; alreadyRedeemed: boolean; }

/** What the invited person is to the member who invites. */
export type CloseRelation = 'PARENT' | 'CHILD' | 'SPOUSE' | 'SIBLING';
export interface PersonNamesDto { nameNe: string | null; nameEn: string | null; }
/** A close relative who has not joined and may be invited by the caller. */
export interface InvitableRelativeDto extends PersonNamesDto {
  personId: string;
  relation: CloseRelation;
  /** Set while the caller's own invitation is open. */
  invitation?: { id: string; status: 'OPEN' | 'WAITING'; createdAt: string; expiresAt: string };
}
/** Someone opened the caller's link and says they are this relative. */
export interface RelativeInvitationReplyDto extends PersonNamesDto {
  id: string;
  personId: string;
  account: { name: string | null; contact: string | null };
  openedAt: string;
  expiresAt: string;
}
export interface RelativeInvitationsDto { relatives: InvitableRelativeDto[]; replies: RelativeInvitationReplyDto[]; }
export interface RelativeInvitationIssuedDto extends PersonNamesDto {
  id: string;
  personId: string;
  createdAt: string;
  expiresAt: string;
  /** Returned once. The token is after '#', so it reaches no web server. Never log or store it. */
  link: string;
}
/** All a newcomer sees before joining: who invited them and the name on their place. */
export interface RelativeInvitationPreviewDto {
  person: PersonNamesDto;
  inviter: PersonNamesDto & { photo: string | null };
}
/** EXPIRED: it ran out while the inviter had not answered. CLOSED: ended in any other way. */
export type RelativeInvitationProgress = 'WAITING' | 'JOINED' | 'DECLINED' | 'EXPIRED' | 'CLOSED';
export interface RelativeInvitationProgressDto {
  status: RelativeInvitationProgress;
  /** Only while waiting or joined. */
  person?: PersonNamesDto;
  inviter?: PersonNamesDto;
}
export type RelativeInvitationState =
  'OPEN' | 'WAITING' | 'JOINED' | 'DECLINED' | 'CANCELLED' | 'REPLACED' | 'WITHDRAWN' | 'UNDONE' | 'EXPIRED';
export interface AdminRelativeInvitationDto {
  id: string;
  /** By a link, or by a QR code shown to the person beside them. */
  way: 'LINK' | 'QR';
  status: RelativeInvitationState;
  /** Null for a QR code whose two people are no longer close family. */
  relation: CloseRelation | null;
  person: PersonNamesDto & { id: string };
  inviter: PersonNamesDto & { userId: string };
  account: { userId: string; name: string | null; contact: string | null } | null;
  createdAt: string;
  openedAt: string | null;
  decidedAt: string | null;
  undoneAt: string | null;
  canUndo: boolean;
  /** After an undo: whom that account brought in, whose additions it confirmed, and access invites it gave out, while it was joined. */
  later: AdminLaterThroughDto[];
  /** True when `later` was cut off at the display limit. */
  laterTruncated?: boolean;
}
export interface AdminLaterThroughDto {
  /** JOIN: brought in by that account. ADDITION: somebody was added to this person because the account said yes. ACCESS_INVITE: an access invite it gave out. */
  kind: 'JOIN' | 'ADDITION' | 'ACCESS_INVITE';
  person: (PersonNamesDto & { id: string }) | null;
  at: string;
  /** False once that join was undone, or once that invite was revoked, expired or its account closed. */
  standing: boolean;
}
export interface AdminRelativeInvitationPageDto { items: AdminRelativeInvitationDto[]; nextCursor: string | null; }

/** Private requester intent. The family sees the chosen details only after approval. */
export interface AnswerRelativeInvitationDto { token: string; isMe: boolean; joinProfile?: FamilyJoinProfileChoice; }
/** Explicit target for a waiting invitation while already placed in another family. */
export interface WithdrawRelativeInvitationDto { familyId?: string; }
