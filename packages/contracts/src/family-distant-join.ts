/**
 * Distant relatives and "place not known yet" (docs/20-Many-Families-Plan.md,
 * "When the relation is not direct"). Behind `familyDistantJoin` (FAMILY_DISTANT_JOIN_ENABLED).
 */

export type DistantJoinWay = 'LINK' | 'QR';

export type DistantJoinStatus =
  | 'OPEN'
  | 'WAITING_SECOND'
  | 'JOINED'
  | 'SOMEONE_ELSE'
  | 'NOT_SURE'
  | 'DECLINED'
  | 'CANCELLED'
  | 'UNDONE';

export type PathStepRelation = 'SELF' | 'PARENT' | 'CHILD' | 'SPOUSE' | 'SIBLING';

export interface RelationPathStepDto {
  /** Null or blank means "Name not known" — never invented. */
  name: string | null;
  relation: PathStepRelation;
  relationLabel?: string;
  personId?: string | null;
  isInTree: boolean;
  isViewer?: boolean;
  isTarget?: boolean;
  fillInLater?: boolean;
  gender?: 'MALE' | 'FEMALE' | 'OTHER' | 'UNKNOWN' | null;
}

export interface DistantJoinSummaryDto {
  id: string;
  familyId: string;
  targetPersonId: string;
  personNameNe: string | null;
  personNameEn: string | null;
  fatherNameNe: string | null;
  fatherNameEn: string | null;
  place: string | null;
  familyNameNe: string | null;
  familyNameEn: string | null;
  inviterUserId: string;
  inviterNameNe: string | null;
  inviterNameEn: string | null;
  way: DistantJoinWay;
  status: DistantJoinStatus;
  relationPath: RelationPathStepDto[];
  isExpired: boolean;
  alreadyAnswered: boolean;
  createdAt: string;
  expiresAt: string;
  /** Nobody else can confirm: this viewer's yes is enough, and can be undone for 7 days. */
  alone?: boolean;
}

export interface IssueDistantJoinDto {
  targetPersonId: string;
  way?: DistantJoinWay;
  relationPath?: RelationPathStepDto[];
}

export interface IssueDistantJoinResultDto {
  id: string;
  token: string;
  way: DistantJoinWay;
  expiresAt: string;
}

export type SecondYesDecision = 'YES' | 'SOMEONE_ELSE' | 'NOT_SURE';

export interface SecondYesAnswerDto {
  decision: SecondYesDecision;
  moveToUnplaced?: boolean;
}

export interface RelationPathDraftDto {
  id: string;
  familyId: string;
  targetName: string | null;
  steps: RelationPathStepDto[];
  status: 'DRAFT' | 'SUBMITTED' | 'CANCELLED';
  changeRequestIds: string[];
  createdAt: string;
  updatedAt: string;
  /** Placing somebody, when nobody else could confirm: the people were added and the account has the last place. */
  joined?: boolean;
}

/** One decision an admin made without a second person, while it can still be undone. */
export interface AloneDecisionDto {
  id: string;
  personId: string;
  personName: { ne?: string; en?: string };
  accountName: string | null;
  decidedByName: string | null;
  decidedAt: string;
  undoUntil: string;
}

export type UnplacedStatus = 'WAITING' | 'MIT_FRIEND' | 'PLACED' | 'ENDED' | 'LEFT';

export type UnplacedInviteKind = 'NEEDS_PLACE' | 'MIT_FRIEND';

export interface UnplacedMeDto {
  id: string;
  familyId: string;
  familyNameNe: string | null;
  familyNameEn: string | null;
  viewerName: string;
  inviterUserId: string;
  inviterNameNe: string | null;
  inviterNameEn: string | null;
  inviterAvailable: boolean;
  status: UnplacedStatus;
  inviteCount: number;
  createdAt: string;
}

export interface UnplacedInvitedItemDto {
  id: string;
  kind: 'POST' | 'EVENT';
  title: string;
  createdAt: string;
  startsAt?: string | null;
}

export interface UnplacedMemberAdminDto {
  id: string;
  familyId: string;
  accountId: string;
  name: string;
  inviterUserId: string;
  inviterNameNe: string | null;
  inviterNameEn: string | null;
  status: UnplacedStatus;
  daysAgo: number;
  note: string | null;
  createdAt: string;
}

export interface UnplacedListAdminDto {
  familyId: string;
  familyNameNe: string | null;
  familyNameEn: string | null;
  members: UnplacedMemberAdminDto[];
}

export interface UnplacedChatMessageDto {
  id: string;
  senderId: string;
  isMine: boolean;
  text: string;
  createdAt: string;
}

export type UnplacedChatCounterpartRole = 'INVITER' | 'FAMILY_ADMIN';

export interface UnplacedChatThreadDto {
  threadKey: string;
  conversationId: string | null;
  otherUserId: string;
  role: UnplacedChatCounterpartRole;
  nameNe: string | null;
  nameEn: string | null;
  lastMessageText: string | null;
  lastMessageAt: string | null;
  messageCount: number;
  blocked: boolean;
  blockedByMe: boolean;
  canWrite: boolean;
}

export interface UnplacedChatDetailDto {
  threadKey: string;
  conversationId: string | null;
  otherUserId: string;
  otherRole: UnplacedChatCounterpartRole;
  otherNameNe: string | null;
  otherNameEn: string | null;
  blocked: boolean;
  blockedByMe: boolean;
  canWrite: boolean;
  messages: UnplacedChatMessageDto[];
}
