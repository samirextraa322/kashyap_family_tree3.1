import type { FamilyJoinProfileChoice } from './families.js';
/**
 * Join with a family code + half-approved stage (docs/20-Many-Families-Plan.md, decisions 23 & 24).
 * Behind `familyCodeJoin` (FAMILY_CODE_JOIN_ENABLED).
 */

export type FamilyCodeJoinStage = 'STAGE_0' | 'STAGE_1' | 'MEMBER';

export type FamilyCodeJoinRequestKind = 'CLAIM_EXISTING' | 'ADD_SELF';

export type FamilyCodeJoinRelation = 'CHILD' | 'PARENT' | 'SIBLING' | 'SPOUSE';

export type FamilyCodeJoinStatus =
  | 'WAITING'
  | 'APPROVED'
  | 'DECLINED'
  | 'WITHDRAWN'
  | 'ENDED_CODE_REVOKED'
  | 'ENDED_PLACE_TAKEN'
  | 'ENDED_ACCOUNT_CLOSED';

export interface FamilyCodePreviewDto {
  familyId: string;
  familyNameNepali: string | null;
  familyNameEnglish: string | null;
  inviterFirstName: string | null;
  peopleCount: number;
  stage: FamilyCodeJoinStage;
  waitingRequestId?: string;
}

export type FamilyCodeTreeNodeState = 'JOINED' | 'FREE' | 'WAITING' | 'CLOSED_BRANCH';

/**
 * Names-only tree node for Stage 0 and Stage 1.
 * Strictly NO photos, dates, gender, places, contacts, notes or posts.
 */
export interface FamilyCodeTreeNodeDto {
  id: string;
  name: string;
  state: FamilyCodeTreeNodeState;
  generation: number | null;
  parentIds: string[];
  spouseIds: string[];
  /** Present only for WAITING proposal nodes (never a real person row). */
  requestId?: string;
  /** Present only for WAITING proposal nodes: relation to anchor relative. */
  relationToRelative?: FamilyCodeJoinRelation;
  /** Present only for CLOSED_BRANCH boxes (never lists member names or count). */
  branchId?: string;
  branchNameNepali?: string | null;
  branchNameEnglish?: string | null;
}

export interface FamilyCodeNamesTreeDto {
  familyId: string;
  familyNameNepali: string | null;
  familyNameEnglish: string | null;
  peopleCount: number;
  nodes: FamilyCodeTreeNodeDto[];
}

export interface SubmitFamilyCodeJoinRequestDto {
  /** Optional private name/photo choice while several-family joining is enabled. */
  joinProfile?: FamilyJoinProfileChoice;
  kind: FamilyCodeJoinRequestKind;
  /** Required when kind === 'CLAIM_EXISTING'. */
  targetPersonId?: string;
  /** Required when kind === 'ADD_SELF'. */
  relativePersonId?: string;
  /** Required when kind === 'ADD_SELF'. */
  relationToRelative?: FamilyCodeJoinRelation;
  /** Required when kind === 'ADD_SELF'. */
  proposedName?: string;
  proposedNameLanguage?: 'ne' | 'en';
  note?: string;
}

export interface FamilyCodeJoinRequestDto {
  reviewState?: 'WAITING_FIRST_APPROVAL' | 'ONE_MORE_ADMIN_NEEDED' | 'COMPLETED';
  firstApprovalAt?: string | null;
  firstApprovalPlacement?: FamilyCodeJoinAdminDecisionDto | null;
  id: string;
  familyId: string;
  familyNameNepali: string | null;
  familyNameEnglish: string | null;
  codeId: string;
  accountId: string;
  /** The name the person gave at sign-up. Only an admin deciding the request gets it; null for everybody else. */
  applicantName?: string | null;
  kind: FamilyCodeJoinRequestKind;
  status: FamilyCodeJoinStatus;
  targetPersonId: string | null;
  targetPersonName: string | null;
  relativePersonId: string | null;
  relativePersonName: string | null;
  relationToRelative: FamilyCodeJoinRelation | null;
  proposedName: string | null;
  proposedNameLanguage: 'ne' | 'en' | null;
  note: string | null;
  issuerPersonId: string | null;
  issuerFirstName: string | null;
  placedPersonId: string | null;
  placedByOtherPlace: boolean;
  decisionReason: string | null;
  /** Seam for kft-WHO placement undo (7-day window). */
  undoUntil: string | null;
  createdAt: string;
  decidedAt: string | null;
  endedAt: string | null;
}

export interface FamilyCodeJoinFeedPostDto {
  id: string;
  title: string;
  content: string;
  category: string;
  createdAt: string;
  updatedAt: string;
}

export interface FamilyCodeJoinEventDto {
  id: string;
  title: string;
  description: string | null;
  startsAt: string | null;
  endsAt: string | null;
  dateBs: string | null;
  location: string | null;
  lifecycleState: string;
}

export interface FamilyCodeJoinChatThreadDto {
  otherUserId: string;
  nameNe: string | null;
  nameEn: string | null;
  conversationId: string | null;
  lastMessageText: string | null;
  lastMessageAt: string | null;
  messageCount: number;
  blocked: boolean;
  blockedByMe: boolean;
  canWrite: boolean;
}

export interface FamilyCodeJoinChatMessageDto {
  id: string;
  senderId: string;
  isMine: boolean;
  text: string;
  createdAt: string;
}

export interface FamilyCodeJoinChatDetailDto {
  conversationId: string | null;
  otherUserId: string;
  otherNameNe: string | null;
  otherNameEn: string | null;
  blocked: boolean;
  blockedByMe: boolean;
  canWrite: boolean;
  messages: FamilyCodeJoinChatMessageDto[];
}

export interface FamilyCodeJoinAdminDecisionDto {
  decision: 'APPROVE' | 'OTHER_PLACE' | 'DECLINE';
  /** For OTHER_PLACE: either an existing free person, or a relative + relation to add them beside. */
  existingPersonId?: string;
  relativePersonId?: string;
  relationToRelative?: FamilyCodeJoinRelation;
  proposedName?: string;
  proposedNameLanguage?: 'ne' | 'en';
  reason?: string;
}
