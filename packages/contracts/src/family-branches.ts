/**
 * Family branches (docs/20-Many-Families-Plan.md, "Branches"). Behind `familyBranches`. A branch starts from an
 * ancestor: everybody below that person, with their husbands and wives, belongs to it. These are not the record
 * keeping `branches` of the admin catalogue.
 */

export interface FamilyBranchPersonDto {
  personId: string;
  nameNepali: string;
  nameEnglish: string;
}

/** An admin of a branch. `personId` is absent for somebody who sees only that the branch exists. */
export interface FamilyBranchAdminDto {
  personId?: string;
  nameNepali: string;
  nameEnglish: string;
  /** The caller. */
  me: boolean;
}

export interface FamilyBranchDto {
  branchId: string;
  familyId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
  isPrivate: boolean;
  firstAncestor: FamilyBranchPersonDto | null;
  /** Null when the branch is private and the caller is not one of its people: "people hidden". */
  peopleCount: number | null;
  /** The caller belongs to it. */
  isMember: boolean;
  /** Empty for somebody outside a private branch who is not the family owner. */
  admins: FamilyBranchAdminDto[];
  /** Fewer than two admins: warn, nothing is refused. */
  needsSecondAdmin: boolean;
  /** The caller is an admin of it now. */
  isAdmin: boolean;
  /** Private, no admin left, and the caller is one of its people: they may offer to look after it. */
  canOfferToLookAfter: boolean;
  /** The caller may rename, split, join, move and archive it (the family owner; some only while it is open). */
  canManage: boolean;
  version: number;
}

export interface FamilyBranchesDto {
  familyId: string;
  branches: FamilyBranchDto[];
  /** The caller is the family owner and may make a branch. */
  canCreate: boolean;
}

export interface FamilyBranchDetailDto extends FamilyBranchDto {
  /** Present on creation: the exact committed change, for permission-checked undo. */
  changeId?: string;
  /** The people of the branch the caller may see. Empty for somebody outside a private branch. */
  members: FamilyBranchPersonDto[];
}

export interface FamilyBranchNamesRequest {
  /** At least one of the two, at most 60 characters. */
  nameNepali?: string;
  nameEnglish?: string;
}

export interface CreateFamilyBranchRequest extends FamilyBranchNamesRequest {
  /** The first ancestor. */
  personId: string;
  /** Records of living adults with accounts who will belong to the branch. Two are wished for. */
  adminPersonIds?: string[];
}

export interface FamilyBranchPreviewRequest {
  personId: string;
}

/** What a branch from this person would hold, before anybody is moved. */
export interface FamilyBranchPreviewDto {
  peopleCount: number;
  /** For each child of the chosen person: how many of those people are the child and below. */
  byChild: Array<FamilyBranchPersonDto & { peopleCount: number }>;
}

export interface UpdateFamilyBranchRequest extends FamilyBranchNamesRequest {
  /** The version the caller saw. */
  version: number;
}

export interface FamilyBranchAdminRequest {
  personId: string;
}

export interface FamilyBranchPrivacyRequest {
  private: boolean;
}

export type FamilyBranchChangeKind = 'CREATE' | 'MOVE' | 'JOIN' | 'ARCHIVE' | 'MADE_PRIVATE' | 'MADE_OPEN';

export interface FamilyBranchChangeDto {
  branchId?: string;
  changeId: string;
  kind: FamilyBranchChangeKind;
  /** Null when details are private: the branch is private and the caller is not one of its people. */
  branchNameNepali: string | null;
  branchNameEnglish: string | null;
  otherBranchNameNepali: string | null;
  otherBranchNameEnglish: string | null;
  peopleCount: number | null;
  byNameNepali: string | null;
  byNameEnglish: string | null;
  madeAt: string;
  undoUntil: string;
  undoneAt: string | null;
  canUndo: boolean;
}

export interface FamilyBranchChangesDto {
  changes: FamilyBranchChangeDto[];
}

export interface JoinFamilyBranchRequest {
  /** The branch that is kept. */
  intoBranchId: string;
  /** Who looks after the joined branch; at most two of the admins of both. Absent: the kept branch's stay. */
  adminPersonIds?: string[];
}

export interface MoveToFamilyBranchRequest {
  /** This person and everybody below them go into the branch. */
  personId: string;
}

/** An offer to look after a private branch that has no admin. Names only: the owner does not look inside. */
export interface FamilyBranchAdminOfferDto {
  offerId: string;
  nameNepali: string;
  nameEnglish: string;
  offeredAt: string;
}

export interface FamilyBranchAdminOffersDto {
  offers: FamilyBranchAdminOfferDto[];
}
