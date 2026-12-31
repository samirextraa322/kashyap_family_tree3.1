/** FAMILIES (docs/20-Many-Families-Plan.md): starting a family, and who runs it. Behind `familiesStart`. */

export type FamilyRole = 'OWNER' | 'ADMIN' | 'MEMBER';

/** Why this account cannot start a family; each is also the errorCode of POST /families. */
export type FamilyStartRefusal =
  | 'ACCOUNT_NOT_VERIFIED'
  | 'PROFILE_REQUIRED'
  | 'MINOR_NOT_ALLOWED'
  | 'ADULT_AGE_NOT_KNOWN'
  | 'ALREADY_IN_A_FAMILY'
  | 'JOIN_ALREADY_ASKED'
  | 'FAMILY_LIMIT_REACHED'
  | 'FAMILY_TOO_SOON';

export interface StartFamilyRequest {
  /** One id for one "start": sending it again answers the same family. */
  clientRequestId: string;
  /** Either, both or neither. With neither the family is "My Family" / "मेरो परिवार". At most 60 characters. */
  nameNepali?: string;
  nameEnglish?: string;
  /** The place that feels like home. At most 80 characters. */
  originPlace?: string;
}

export interface UpdateFamilyRequest {
  nameNepali?: string;
  nameEnglish?: string;
  /** Empty removes it. */
  originPlace?: string;
}

export interface FamilyPlaceRights {
  owner: boolean;
  admin: boolean;
  assignments: Array<{role: string; branchId: string}>;
}

export interface FamilySummaryDto {
  /** Live authority in this family only; present with several families enabled. */
  rights?: FamilyPlaceRights;
  pictureUrl?: string | null;
  /** Opaque place cache token; present only with several families enabled. */
  placeVersion?: string;
  ownName?: string | null;
  ownNameEnglish?: string | null;
  ownNameNepali?: string | null;
  placeRole?: FamilyRole | 'BRANCH_ADMIN' | 'WAITING';
  visiblePeopleCount?: number | null;
  /** Additive for older apps; EVERYBODY is the default. */
  codeSharing?: 'EVERYBODY' | 'ADMINS';
  mayShareCode?: boolean;
  /** Separate from name/place editing, especially for the first family. */
  canEditCodeSharing?: boolean;
  familyId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
  originPlace: string | null;
  role: FamilyRole;
  /** A member who looks after a private branch here: requests inside it wait in their "to decide" lists. */
  reviewsRequests?: boolean;
  /** The family of the account's own record; what a write goes to when the app names none. */
  isActive: boolean;
  /** The account's own record in this family. */
  personId: string | null;
  /** Accounts that are members. */
  memberCount: number;
  /** People in the tree. */
  peopleCount: number;
  createdAt: string;
}

export interface MyFamiliesDto {
  families: FamilySummaryDto[];
  canStartFamily: boolean;
  cannotStartReason?: FamilyStartRefusal;
  /** Has a task in the app itself, besides running an own family (an old branch admin, for example). */
  hasAppRole?: boolean;
}

export interface FamilyAdminDto {
  personId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
  role: 'OWNER' | 'ADMIN';
}

export interface FamilyDetailDto extends FamilySummaryDto {
  admins: FamilyAdminDto[];
  /** Names of eligible code sharers; only sent when the caller cannot share. */
  codeSharers?: Array<Pick<FamilyAdminDto, 'nameNepali' | 'nameEnglish'>>;
  /** The caller may add and remove admins and hand the family over. */
  canManageAdmins: boolean;
  /** The caller may change the name and the place. */
  canEdit: boolean;
  /** Nobody else has an account here yet, so what the owner adds counts at once. */
  additionsCountAtOnce: boolean;
}

export interface FamilyPersonRequest {
  personId: string;
}

/*
 * Connecting two families through a marriage. Behind `familiesConnect`. One side asks and gets a one-time code, the
 * other spouse opens it and answers; the asker confirms that the right person answered; then the admins of both
 * families have 7 days to object.
 */

export interface AskFamilyConnectionRequest {
  /** Which of the caller's families asks. Absent: the family of the caller's own record. */
  familyId?: string;
  /** The one of the couple in that family. Absent: the caller. Another person only by an admin, for somebody without an account. */
  personId?: string;
  /** Their husband or wife as recorded in that family. Absent: the only marriage that stands. */
  spouseId?: string;
}

export interface FamilyConnectionCodeDto {
  connectionId: string;
  /** Shown once, to hand to the other spouse privately. It works once, for this long. */
  code: string;
  expiresAt: string;
}

export interface FamilyConnectionCodeRequest {
  code: string;
}

/** What somebody holding the code sees: the couple and the family's name, nothing more. */
export interface FamilyConnectionPreviewDto {
  familyNameNepali: string | null;
  familyNameEnglish: string | null;
  personNameNepali: string;
  personNameEnglish: string;
  spouseNameNepali: string;
  spouseNameEnglish: string;
  expiresAt: string;
}

export interface AnswerFamilyConnectionRequest {
  code: string;
  accept: boolean;
  /** The caller's side. Absent: their only other family. */
  familyId?: string;
  /** The asked spouse, as recorded in the caller's family. Absent: the caller. */
  personId?: string;
  /** The asker, as recorded in the caller's family. Absent: the only marriage that stands. */
  spouseId?: string;
}

export type FamilyConnectionState =
  | 'WAITING_ANSWER'
  | 'EXPIRED'
  /** The other side said yes; the asker has 72 hours to confirm who answered. Nothing is open or counting yet. */
  | 'WAITING_CONFIRMATION'
  /** Confirmed; the admins' time to object is running. */
  | 'WAITING_PERIOD'
  | 'OBJECTED'
  | 'OPEN'
  | 'DECLINED'
  | 'WITHDRAWN'
  | 'UNDONE';

/** Somebody of the other family the caller sees because of this connection. */
export interface ConnectedPersonDto {
  personId: string;
  nameNepali: string;
  nameEnglish: string;
  relation: 'SPOUSE' | 'PARENT' | 'SIBLING';
}

/**
 * What the answering side wrote about itself, for the asker to check. Anybody holding the code can have written
 * it: the app must show it as the other side's words, not as something checked.
 */
export interface FamilyConnectionOtherSideDto {
  /** The record of whoever pressed yes, in their own family; null when they have none there. */
  personNameNepali: string | null;
  personNameEnglish: string | null;
  familyNameNepali: string | null;
  familyNameEnglish: string | null;
}

export interface ConfirmFamilyConnectionRequest {
  /** True: that is them, start the 7 days. False: it is not; the connection ends. */
  same: boolean;
}

export interface FamilyConnectionDto {
  connectionId: string;
  state: FamilyConnectionState;
  /** The caller's side. */
  familyId: string | null;
  /** Known once the other side has said yes. */
  otherFamilyNameNepali: string | null;
  otherFamilyNameEnglish: string | null;
  /** The couple as the caller's own family records them; absent for a relative who only sees people through it. */
  personId?: string;
  personNameNepali?: string;
  personNameEnglish?: string;
  spouseId?: string;
  spouseNameNepali?: string;
  spouseNameEnglish?: string;
  askedAt: string;
  /** By when the code must be answered; after an answer, by when the asker must confirm it. */
  expiresAt: string;
  answeredAt: string | null;
  opensAt: string | null;
  endedAt: string | null;
  objectedByMySide: boolean;
  objectedByOtherSide: boolean;
  approvedByMySide: boolean;
  approvedByOtherSide: boolean;
  /** The caller asked, and may say whether the right person answered. */
  canConfirm: boolean;
  /** Only for the asker, while canConfirm. */
  otherSideSays?: FamilyConnectionOtherSideDto;
  canObject: boolean;
  canWithdrawObjection: boolean;
  canApprove: boolean;
  canUndo: boolean;
  people: ConnectedPersonDto[];
}

export interface FamilyConnectionsDto {
  connections: FamilyConnectionDto[];
}

/** FAMILY_SEVERAL_ENABLED only. A private one-time choice, never included in family-facing replies.
 * Copy requires the account's own active placed membership. Later edits remain local.
 */
export type FamilyJoinProfileChoice =
  | { copyFromFamilyId: string; fullName?: never; nameLanguage?: never; photoAssetId?: never }
  | { copyFromFamilyId?: never; fullName?: string; nameLanguage?: 'en' | 'ne'; photoAssetId?: string | null };
