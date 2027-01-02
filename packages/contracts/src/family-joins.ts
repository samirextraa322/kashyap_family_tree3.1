/**
 * Joining several families under one shared ancestor (docs/22-Common-Ancestor-Plan.md, decisions 26-32).
 * Behind `familyCommonAncestor` in /capabilities; while off every route here answers 404.
 *
 * The shared ancestor is any person, woman or man. Nothing is merged: each family keeps its own records, and a
 * big family is a group over them. A family is in at most one big family.
 *
 * EVERY request names the family the caller is acting for (`familyId`, in the body of a write and in the query of
 * a read). Only an OWNER or ADMIN of that family may use the join routes.
 */

/** ---------- J4: joining two sides ---------- */

export type FamilyJoinStatus =
  /** Invited; waiting for the other side to pick the person, or for the inviting side to agree to compare. */
  | 'ASKED'
  /** Both agreed to compare; waiting for the inviting side's approval. */
  | 'COMPARED'
  /** The inviting side approved; waiting for the other side. */
  | 'WAITING_B'
  /** Both approved an upward join; other branches have 7 days to object. */
  | 'OBJECTING'
  | 'ACTIVE'
  /** Separation asked; ends at `separatesAt` unless cancelled. */
  | 'SEPARATING'
  | 'SEPARATED'
  | 'DECLINED'
  | 'OBJECTED'
  | 'WITHDRAWN'
  | 'EXPIRED';

/** A is the inviting side, B the side that answered. */
export type FamilyJoinSide = 'A' | 'B';

export interface FamilyNameDto {
  familyId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
}

/** POST /family-joins */
export interface CreateFamilyJoinRequest {
  familyId: string;
  /** This family's record of the shared ancestor. */
  ancestorPersonId: string;
  /** Generations that are known to be missing below the ancestor; 0 when omitted. Never guessed. */
  missingGenerations?: number;
}
/** The token and the code are given once and are never readable again. Both stop after 7 days or one answer. */
export interface FamilyJoinInviteDto {
  joinId: string;
  token: string;
  /** Short code to read out: 10 letters and digits. */
  code: string;
  expiresAt: string;
}

/** POST /family-joins/look: tells nothing about the family that asked. Send `token` or `code`. */
export interface LookFamilyJoinRequest {
  familyId: string;
  token?: string;
  code?: string;
}
export interface FamilyJoinLookDto {
  expiresAt: string;
}

/** POST /family-joins/accept: pick the same ancestor and agree to compare the two records. */
export interface AcceptFamilyJoinRequest {
  familyId: string;
  token?: string;
  code?: string;
  ancestorPersonId: string;
  agreeToCompare: true;
}

/** POST /family-joins/:id/compare-consent (the inviting side). `agree: false` takes the invitation back. */
export interface CompareConsentRequest {
  familyId: string;
  agree: boolean;
}

/** POST /family-joins/:id/{approve,object,cancel,separate,cancel-separation} */
export interface FamilyJoinActionRequest {
  familyId: string;
}

export interface FamilyJoinDto {
  joinId: string;
  status: FamilyJoinStatus;
  /** The caller's side, or null for another branch that may only object. */
  side: FamilyJoinSide | null;
  /** The inviting side: somebody answered, and it is now this side's turn to agree to compare. */
  otherAnswered: boolean;
  /** Names of the other side. Empty until both sides agreed to compare, and again once a join is not going on. */
  otherFamilies: FamilyNameDto[];
  /** True when either side is already a big family, so approval is followed by 7 days to object. */
  upward: boolean;
  missingGenerations: number;
  hasWarnings: boolean;
  approvedByMySide: boolean;
  approvedByOtherSide: boolean;
  askedAt: string;
  expiresAt: string;
  objectionDeadline: string | null;
  activatedAt: string | null;
  separatesAt: string | null;
  separatedAt: string | null;
  canConsentToCompare: boolean;
  canApprove: boolean;
  canObject: boolean;
  canCancel: boolean;
  canSeparate: boolean;
  canCancelSeparation: boolean;
}
/** GET /family-joins?familyId= ; GET /family-joins/:id?familyId= answers one FamilyJoinDto. */
export interface FamilyJoinsDto {
  joins: FamilyJoinDto[];
}

/** One of the two chosen records. Years are given for somebody recorded as deceased only. */
export interface AncestorRecordDto {
  nameNepali: string | null;
  nameEnglish: string | null;
  gender: 'MALE' | 'FEMALE' | 'OTHER' | 'UNKNOWN';
  deceased: boolean;
  birthYearBs: number | null;
  birthYearAd: number | null;
  deathYearBs: number | null;
  deathYearAd: number | null;
}
/** What differs between the two records. A warning only: both records stay as they are. */
export interface AncestorDifferences {
  name: boolean;
  gender: boolean;
  birthYear: boolean;
  deathYear: boolean;
  deceased: boolean;
  /** The two families have not recorded the same husbands or wives. No names are given. */
  spouses: boolean;
}
/** GET /family-joins/:id/compare?familyId= */
export interface FamilyJoinCompareDto {
  joinId: string;
  mine: AncestorRecordDto;
  theirs: AncestorRecordDto;
  differences: AncestorDifferences;
  hasWarnings: boolean;
}

/** GET /family-joins/:id/preview?familyId= */
export interface FamilyJoinPreviewDto {
  joinId: string;
  /** People of the caller's own family that the caller can see. No count of the other side is given. */
  myPeopleCount: number;
  myFamilies: FamilyNameDto[];
  otherFamilies: FamilyNameDto[];
  upward: boolean;
  missingGenerations: number;
  /** Never shared by joining. */
  staysPrivate: Array<'POSTS' | 'CHATS' | 'PHONES' | 'PRIVATE_BRANCHES'>;
}

/** ---------- J3: the big family, its shared name and picture ---------- */

/** OWN: the caller's family. CLOSE: linked to it through the same ancestor. FAR: elsewhere in the big family. */
export type FamilyCloseness = 'OWN' | 'CLOSE' | 'FAR';
export interface GroupFamilyDto extends FamilyNameDto {
  closeness: FamilyCloseness;
}
export interface FamilyGroupProposalDto {
  proposalId: string;
  kind: 'NAME' | 'PICTURE';
  nameNepali: string | null;
  nameEnglish: string | null;
  pictureAssetId: string | null;
  proposedByFamilyId: string;
  createdAt: string;
  /** An OWNER of another family of this big family, with a different account. */
  canApprove: boolean;
  canReject: boolean;
}
export interface FamilyGroupDto {
  groupId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
  pictureAssetId: string | null;
  version: number;
  families: GroupFamilyDto[];
  proposals: FamilyGroupProposalDto[];
  canPropose: boolean;
}
/** GET /family-groups?familyId= : at most one group. Any member of the family may read it. */
export interface FamilyGroupsDto {
  groups: FamilyGroupDto[];
}
/** POST /family-groups/:id/proposals (an OWNER). */
export type CreateFamilyGroupProposalRequest =
  | { familyId: string; kind: 'NAME'; nameNepali?: string; nameEnglish?: string }
  | { familyId: string; kind: 'PICTURE'; pictureAssetId: string };
/** POST /family-groups/:id/proposals/:proposalId/{approve,reject} */
export interface DecideFamilyGroupProposalRequest {
  familyId: string;
}

/** ---------- J7: the joined tree, search and pictures (not built yet) ---------- */

/** A folded branch. Counts stay null until they can be given without telling about hidden people. */
export interface FoldedBranchDto {
  familyId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
  closeness: FamilyCloseness;
  /** This family's record of the ancestor under which it hangs. */
  anchorPersonId: string | null;
  missingGenerations: number;
  pictureUrl: string | null;
  peopleCount: null;
}
/** GET /family-groups/:id/branches?familyId= */
export interface FamilyGroupBranchesDto {
  groupId: string;
  branches: FoldedBranchDto[];
}
export interface BranchPersonDto {
  personId: string;
  familyId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
  closeness: FamilyCloseness;
  /** Close branches only; null for far branches. */
  avatarUrl: string | null;
}
/** GET /family-groups/:id/search?familyId=&q= */
export interface FamilyGroupSearchDto {
  people: BranchPersonDto[];
  nextCursor: string | null;
}
/** POST /family-groups/:id/picture answers the asset to put in a PICTURE proposal. */
export interface FamilyGroupPictureUploadedDto {
  pictureAssetId: string;
}

/** ---------- J8: inviting branches to an event (not built yet) ---------- */

export interface EventBranchInviteDto extends FamilyNameDto {
  invited: boolean;
  grantedAt: string | null;
  version: number;
}
/** GET /events/:id/branch-invites?familyId= (the host side). */
export interface EventBranchInvitesDto {
  eventId: string;
  branches: EventBranchInviteDto[];
}
/** POST /events/:id/branch-invites ; DELETE /events/:id/branch-invites/:invitedFamilyId */
export interface InviteBranchesRequest {
  familyId: string;
  familyIds: string[];
}

/** ---------- J9: replying across branches (not built yet) ---------- */

export type BranchRsvpResponse = 'GOING' | 'MAYBE' | 'DECLINED';
/** POST /events/:id/branch-rsvp */
export interface BranchRsvpRequest {
  familyId: string;
  response: BranchRsvpResponse;
}
export interface BranchRsvpDto {
  eventId: string;
  response: BranchRsvpResponse;
}
/** GET /events/:id/branch-attendees?familyId= : names of those coming, and nothing else about them. */
export interface BranchAttendeesDto {
  eventId: string;
  going: Array<{ familyId: string; nameNepali: string | null; nameEnglish: string | null }>;
}

/** ---------- Error codes (`errorCode`) ---------- */

export type FamilyJoinErrorCode =
  | 'FAMILY_NOT_FOUND'
  /** Not an OWNER or ADMIN of this family. */
  | 'JOIN_ADMIN_REQUIRED'
  | 'JOIN_OWNER_REQUIRED'
  | 'MINOR_NOT_ALLOWED'
  | 'ADULT_AGE_NOT_KNOWN'
  | 'ACCOUNT_CLOSING'
  /** The chosen record is unknown, hidden, archived, of a living child or in a private branch. */
  | 'JOIN_ANCESTOR_NOT_AVAILABLE'
  /** One answer for a token or code that is unknown, used, over, taken back or blocked. */
  | 'JOIN_CODE_UNAVAILABLE'
  | 'JOIN_NOT_FOUND'
  | 'JOIN_SAME_FAMILY'
  | 'JOIN_ALREADY'
  | 'JOIN_NOT_COMPARED'
  /** The inviting side approves first. */
  | 'JOIN_NOT_YOUR_TURN'
  /** One account cannot approve both sides. */
  | 'JOIN_NEEDS_SECOND_PERSON'
  | 'JOIN_NOT_WAITING'
  /** The families or records changed since; both sides have to approve again. */
  | 'JOIN_CHANGED'
  /** Joining these two records would make somebody their own ancestor. */
  | 'JOIN_ANCESTRY_CYCLE'
  | 'GROUP_CYCLE_DETECTED'
  | 'JOIN_OBJECTION_OVER'
  | 'JOIN_NOT_ACTIVE'
  | 'JOIN_SEPARATION_OVER'
  | 'JOIN_TOO_MANY'
  | 'GROUP_NOT_FOUND'
  | 'GROUP_NAME_INVALID'
  | 'GROUP_PICTURE_NOT_AVAILABLE'
  | 'GROUP_PROPOSAL_NOT_FOUND'
  | 'GROUP_PROPOSAL_NEEDS_OTHER_BRANCH'
  /** The big family changed since this was proposed. */
  | 'GROUP_PROPOSAL_OUTDATED'
  /** J8, J9. */
  | 'EVENT_NOT_FOUND'
  | 'EVENT_BRANCH_NOT_IN_GROUP'
  | 'EVENT_BRANCH_NOT_INVITED'
  | 'EVENT_ALREADY_ANSWERED_ELSEWHERE';

/** POST /family-groups/:id/picture: an owner of a family inside puts a picture forward, then proposes it. */
export interface UploadFamilyGroupPictureRequest {
  familyId: string;
  mimeType: 'image/jpeg' | 'image/png' | 'image/webp';
  dataBase64: string;
}
export interface FamilyGroupPictureDto {
  pictureAssetId: string;
}
// GET /family-groups/:id/picture?familyId=&assetId=&variant=display answers the image itself.

/**
 * Where a FAMILY_JOIN_* or FAMILY_GROUP_* notice leads (push kind `family_join`). `familyId` is the family it was
 * sent for. The inbox line of a FAMILY_JOIN_* notice also carries `joinId`.
 */
export type FamilyJoinNoticeTarget =
  | { kind: 'familyJoin'; id: string; familyId: string }
  | { kind: 'familyGroup'; id: string; familyId: string };
