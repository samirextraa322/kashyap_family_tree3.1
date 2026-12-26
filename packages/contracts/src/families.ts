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

export interface FamilySummaryDto {
  familyId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
  originPlace: string | null;
  role: FamilyRole;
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
}

export interface FamilyAdminDto {
  personId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
  role: 'OWNER' | 'ADMIN';
}

export interface FamilyDetailDto extends FamilySummaryDto {
  admins: FamilyAdminDto[];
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
