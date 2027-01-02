// ============================================================================
// Genealogy & Person Domain Contracts (M3 Production Baseline)
// ============================================================================

import { Gender, LivingStatus, ParentType, SpouseStatus, PrivacyVisibility, DuplicateCandidateStatus } from './enums.js';

export interface PersonNameDto {
  language: 'ne' | 'en';
  firstName: string;
  middleName?: string;
  lastName: string;
  fullName: string;
  isPrimary: boolean;
}

export interface PersonSummaryDto {
  id: string;
  primaryNameNepali: string;
  primaryNameEnglish: string;
  gender: Gender;
  livingStatus: LivingStatus;
  generation: number;
  branchId: string;
  branchName: string;
  birthYearBs?: number;
  birthYearAd?: number;
  deathYearBs?: number;
  avatarUrl?: string;
  /** Opaque; present only when the viewer may see a photo (GET /genealogy/people/:id/photo). */
  photoVersion?: string;
  isClaimed: boolean;
  claimedByUserId?: string;
  isArchived?: boolean;
  version?: number;
  isMinorProtected?: boolean;
  /** A distant relative on the family line: only the name and generation are given, and there is no page to open. */
  nameOnly?: boolean;
  /** Somebody of a connected family: a short card (name, and what their own settings allow), read only. */
  fromConnectedFamily?: boolean;
}

export interface PersonDetailDto extends PersonSummaryDto {
  /** `branchName` is the Nepali name; this is the English one. */
  branchNameEnglish?: string;
  names: PersonNameDto[];
  birthDateBs?: string;
  birthDateAd?: string;
  /** CAL-08: BS date outside BS 2000-2090; stored without an AD date. */
  birthDateBsOnly?: boolean;
  /** e.g. "1985-05-10 BS (BS only)"; absent when an AD date exists or the date is in the table. */
  birthDateLabel?: string;
  birthPlace?: string;
  deathDateBs?: string;
  deathDateAd?: string;
  deathDateBsOnly?: boolean;
  deathDateLabel?: string;
  deathPlace?: string;
  /** Null or absent: nobody has recorded it. Never filled in from anyone else. */
  gotra?: string | null;
  kuldevata?: string;
  moolGhar?: string;
  currentAddress?: string;
  biography?: string;
  occupation?: string;
  education?: string;
  privacy: {
    phoneVisibility: PrivacyVisibility;
    addressVisibility: PrivacyVisibility;
    dobVisibility: PrivacyVisibility;
    /** Governs biography, occupation, education and avatar. Optional: older payloads omit it. */
    profileVisibility?: PrivacyVisibility;
  };
  parents: Array<{
    id: string;
    personId: string;
    parentType: ParentType;
    person: PersonSummaryDto;
  }>;
  spouses: Array<{
    id: string;
    spousePersonId: string;
    status: SpouseStatus;
    marriageDateBs?: string;
    person: PersonSummaryDto;
  }>;
  children: Array<{
    id: string;
    personId: string;
    parentType: ParentType;
    person: PersonSummaryDto;
  }>;
  /** People who share at least one verified BIOLOGICAL or ADOPTIVE parent; optional so older apps keep working. */
  siblings?: Array<{
    id: string;
    personId: string;
    parentType: ParentType;
    person: PersonSummaryDto;
  }>;
  canonicalPersonId?: string; // Populated if this ID was merged
  /** Whether distant relatives see the name. Only for those who may edit the record, and only without an account. */
  showInFamilyLine?: boolean;
  /** Verified account phone number; omitted unless the viewer may see it and the person is a living adult (not a protected child). */
  contactPhone?: string;
}

export interface TreeNodeDto {
  id: string;
  nameNepali: string;
  nameEnglish: string;
  gender: Gender;
  generation: number;
  livingStatus: LivingStatus;
  isClaimed: boolean;
  avatarUrl?: string;
  photoVersion?: string;
  spouses: TreeNodeDto[];
  children: TreeNodeDto[];
  ancestors?: TreeNodeDto[];
  hasMoreAncestors: boolean;
  hasMoreDescendants: boolean;
  /** Children this viewer may see who are not in this answer, and in a very big tree also a wife or husband who did not fit.
   * Counts only people the viewer may see. */
  hiddenChildren?: number;
  /** The same for parents. */
  hiddenAncestors?: number;
  /** A distant relative on the family line: only the name and generation are given, and there is no page to open. */
  nameOnly?: boolean;
  /** Somebody of a connected family. */
  fromConnectedFamily?: boolean;
}

export interface TreeQueryDto {
  rootPersonId: string;
  ancestorGenerations?: number; // default 2
  descendantGenerations?: number; // default 2
  includeSpouses?: boolean;
}

export interface CreatePersonDto {
  names: PersonNameDto[];
  gender: Gender;
  livingStatus: LivingStatus;
  branchId: string;
  generation: number;
  birthYearBs?: number;
  birthDateBs?: string;
  birthDateAd?: string;
  birthPlace?: string;
  deathYearBs?: number;
  deathDateBs?: string;
  deathDateAd?: string;
  deathPlace?: string;
  gotra?: string;
  kuldevata?: string;
  moolGhar?: string;
  currentAddress?: string;
  occupation?: string;
  education?: string;
  biography?: string;
  phoneVisibility?: PrivacyVisibility;
  addressVisibility?: PrivacyVisibility;
  dobVisibility?: PrivacyVisibility;
  isMinorProtected?: boolean;
  parentPersonIds?: Array<{ personId: string; parentType: ParentType }>;
  spousePersonIds?: Array<{ personId: string; status: SpouseStatus; marriageDateBs?: string }>;
}

export interface AdminCreatePersonDto extends CreatePersonDto {
  justificationReason: string;
  allowDuplicateOverride?: boolean;
}

export interface AdminUpdatePersonDto {
  names?: PersonNameDto[];
  gender?: Gender;
  livingStatus?: LivingStatus;
  branchId?: string;
  generation?: number;
  /** For the dates: null clears the stored value, absent leaves it alone. */
  birthYearBs?: number | null;
  birthDateBs?: string | null;
  birthDateAd?: string | null;
  birthPlace?: string;
  deathYearBs?: number | null;
  deathDateBs?: string | null;
  deathDateAd?: string | null;
  deathPlace?: string;
  /** Null or blank clears it: unknown. */
  gotra?: string | null;
  kuldevata?: string;
  moolGhar?: string;
  currentAddress?: string;
  occupation?: string;
  education?: string;
  biography?: string;
  phoneVisibility?: PrivacyVisibility;
  addressVisibility?: PrivacyVisibility;
  dobVisibility?: PrivacyVisibility;
  isMinorProtected?: boolean;
  /** Only for a record without an account; a member decides this for themself. */
  showInFamilyLine?: boolean;
  justificationReason: string;
  version: number;
}

export interface AdminArchivePersonDto {
  reason: string;
}

export interface AddParentLinkDto {
  parentId: string;
  childId: string;
  parentType?: ParentType;
  justificationReason?: string;
}

export interface RemoveParentLinkDto {
  parentId: string;
  childId: string;
  justificationReason?: string;
}

export interface AddSpouseLinkDto {
  personId: string;
  spouseId: string;
  status?: SpouseStatus;
  marriageDateBs?: string;
  justificationReason?: string;
}

export interface RemoveSpouseLinkDto {
  personId: string;
  spouseId: string;
  justificationReason?: string;
}

export interface PersonSearchQueryDto {
  query?: string;
  branchId?: string;
  generation?: number;
  livingStatus?: LivingStatus;
  gender?: Gender;
  moolGhar?: string;
  includeArchived?: boolean;
  page?: number;
  limit?: number;
  cursor?: string;
}

export interface PersonSearchItemDto {
  /** Present on permitted administrative search results. */
  isArchived?: boolean;
  childOf?: { nameNepali: string; nameEnglish: string };
  id: string;
  primaryNameNepali: string;
  primaryNameEnglish: string;
  gender: Gender;
  livingStatus: LivingStatus;
  generation: number;
  branchId: string;
  branchName: string;
  /** `branchName` is the Nepali name; this is the English one. */
  branchNameEnglish?: string;
  birthYearBs?: number;
  deathYearBs?: number;
  moolGhar?: string;
  isClaimed: boolean;
  similarityScore?: number;
  version: number;
  photoVersion?: string;
  /** A distant relative on the family line: only the name and generation are given, and there is no page to open. */
  nameOnly?: boolean;
  /** Found only through a relative's invitation or family code: a link can be asked for, the page is closed. */
  askOnly?: boolean;
}

export interface PersonSearchResponseDto {
  items: PersonSearchItemDto[];
  total: number;
  page: number;
  limit: number;
  hasMore: boolean;
}

export interface EvaluatePersonDto {
  names: PersonNameDto[];
  gender?: Gender;
  livingStatus?: LivingStatus;
  branchId?: string;
  generation?: number;
  birthYearBs?: number;
  birthPlace?: string;
  parentPersonIds?: Array<{ personId: string; parentType: ParentType }>;
  spousePersonIds?: Array<{ personId: string; status: SpouseStatus }>;
  /** Matching v1 (doc 15): given names of the proposed Person's parents, as typed. Never a link. */
  fatherNameHint?: string;
  motherNameHint?: string;
  /** `self_registration` excludes deceased candidates. Default `proposal`. */
  matchIntent?: 'self_registration' | 'proposal';
}

export interface DuplicateDetectionSignals {
  nameSimilarity: number;
  matchingNames: string[];
  birthYearDiff?: number;
  sameBranch: boolean;
  sharedParentsCount: number;
  reasons: string[];
  /** Matching v1 signals (doc 15 section 6). Optional so stored v0 signals still parse. */
  givenSimilarity?: number;
  familySimilarity?: number;
  sexMismatch?: boolean;
}

export interface DuplicateCandidateDto {
  id: string;
  personAId: string;
  personBId: string;
  personA: PersonSummaryDto;
  personB: PersonSummaryDto;
  confidenceScore: number;
  detectionSignals: DuplicateDetectionSignals;
  status: DuplicateCandidateStatus;
  reviewNotes?: string;
  reviewedBy?: string;
  reviewedAt?: string;
  createdAt: string;
  /** Present when a family member said these two may be the same person. */
  memberReport?: { at: string; note?: string };
}

export interface DuplicateCandidateQueryDto {
  status?: DuplicateCandidateStatus;
  branchId?: string;
  page?: number;
  limit?: number;
}

/** "These two may be the same person", from a member. It changes neither record. */
export interface MemberDuplicateReportDto {
  personAId: string;
  personBId: string;
  /** Up to 300 characters, read only by the reviewers. */
  note?: string;
}

export interface MemberDuplicateReportResultDto {
  /** ALREADY_WAITING: the pair was reported before. ALREADY_CHECKED: an admin has already decided about it. */
  outcome: 'SENT' | 'ALREADY_WAITING' | 'ALREADY_CHECKED';
}

export interface DuplicateCompareDto {
  candidateId?: string;
  /** Why the merge would be refused for the sake of a family branch, keeping person A or person B. */
  branchRefusals?: { keepA?: string; keepB?: string };
  personA: PersonDetailDto;
  personB: PersonDetailDto;
  confidenceScore: number;
  detectionSignals: DuplicateDetectionSignals;
  fieldDifferences: Array<{
    field: string;
    labelNepali: string;
    labelEnglish: string;
    valueA: any;
    valueB: any;
    hasConflict: boolean;
  }>;
  sharedRelationships: {
    parents: Array<{ idA?: string; idB?: string; person: PersonSummaryDto; matched: boolean }>;
    spouses: Array<{ idA?: string; idB?: string; person: PersonSummaryDto; matched: boolean }>;
    children: Array<{ idA?: string; idB?: string; person: PersonSummaryDto; matched: boolean }>;
  };
}

export interface ResolveDuplicateCandidateDto {
  status: DuplicateCandidateStatus.NOT_A_DUPLICATE | DuplicateCandidateStatus.CONFIRMED_DUPLICATE;
  notes?: string;
}

export interface MergePersonsDto {
  survivingPersonId: string;
  mergedPersonId: string;
  fieldResolutions?: Record<string, any>;
  justificationReason: string;
  survivingPersonVersion?: number;
  mergedPersonVersion?: number;
}

export interface MergeResultDto {
  canonicalPersonId: string;
  mergedPersonId: string;
  migratedParentLinksCount: number;
  migratedChildLinksCount: number;
  migratedSpouseLinksCount: number;
  migratedClaimsCount: number;
  migratedRequestsCount: number;
  executedAt: string;
}

export interface GenealogyExportQueryDto {
  branchId?: string;
  generationStart?: number;
  generationEnd?: number;
  format?: 'json' | 'csv';
}

export interface GenealogyExportDto {
  exportedAt: string;
  exportedBy: string;
  viewerRole: string;
  branchId?: string;
  totalRecords: number;
  persons: any[];
  parentLinks: any[];
  spouseLinks: any[];
}

export interface FamilySuggestionItemDto {
  id: string;
  displayName: string;
  generation: number;
  branchId?: string;
  branchName?: string;
}

export interface FamilySuggestionsResponseDto {
  items: FamilySuggestionItemDto[];
  message?: string;
}

export type LinkRequestStatus =
  | 'proposed'
  | 'half_accepted'
  | 'committing'
  | 'committed'
  | 'needs_review'
  | 'declined'
  | 'withdrawn'
  | 'expired'
  | 'reverted';

export type LinkRequestRelation = 'PARENT_OF_ME' | 'CHILD_OF_ME' | 'SPOUSE_OF_ME' | 'SIBLING_OF_ME';

export interface CreateLinkRequestDto {
  targetPersonId: string;
  relation: LinkRequestRelation;
  parentRole?: ParentType;
}

export interface LinkRequestDto {
  id: string;
  /** For 'spouse' and 'sibling' the parent* fields are the member who was asked and the child* fields the newcomer. */
  kind: 'parent_child' | 'spouse' | 'sibling';
  parentPersonId: string;
  childPersonId: string | null;
  /** Self-reported fullName when childPersonId is null and the newcomer has no Person; null otherwise or when unavailable. */
  childName: string | null;
  /** For the child side of a listed request: the parent's name, when that parent may be found or has agreed. */
  parentNames?: { ne?: string; en?: string };
  /** For the member asked to confirm a brother or sister: their own recorded parents, whom the newcomer will be added under. */
  commonParentNames?: Array<{ ne?: string; en?: string }>;
  childAccountId: string | null;
  proposerAccountId: string;
  proposerRelation: LinkRequestRelation;
  parentRole: ParentType;
  viewerSide: 'parent' | 'child';
  status: LinkRequestStatus;
  /** Closed because the tree already has the two as parent, child or spouse. */
  alreadyConnected?: boolean;
  parentAcceptedAt: string | null;
  childAcceptedAt: string | null;
  expiresAt: string;
  committedEdgeId: string | null;
  createdPersonId: string | null;
  reviewReason: string | null;
  createdAt: string;
  updatedAt: string;
}

export interface LinkRequestListResponseDto {
  incoming: LinkRequestDto[];
  outgoing: LinkRequestDto[];
}

export interface LinkReviewCandidateDto {
  personId: string;
  displayName: string;
  birthYearBs?: number;
  birthYearAd?: number;
  score: number;
  signals: Record<string, unknown>;
}

export type LinkSampleStatus = 'pending' | 'kept' | 'reverted' | 'escalated';

export type LinkSampleDecision = 'keep' | 'approve' | 'revert';

export interface LinkSampleQueueItemDto {
  id: string;
  linkRequestId: string;
  branchId: string | null;
  sampleRate: number;
  sampleReason: string;
  status: LinkSampleStatus;
  reviewDeadlineAt: string;
  escalatedAt: string | null;
  reviewedBy: string | null;
  reviewedAt: string | null;
  decisionReason: string | null;
  createdAt: string;
  updatedAt: string;
}

export interface LinkSampleQueueListResponseDto {
  items: LinkSampleQueueItemDto[];
}

export interface LinkSampleEscalatedCountDto {
  count: number;
  escalatedCount: number;
  pendingCount: number;
  generatedAt: string;
}

export interface LinkSamplePersonFactsDto {
  personId: string;
  displayName: string;
  branchId: string | null;
  generation: number;
  gender: Gender | string;
  livingStatus: LivingStatus | string;
  birthYearBs: number | null;
  birthYearAd: number | null;
  birthSource: 'verified' | 'self_reported' | null;
  createdVia: string | null;
  nameSource: 'verified' | 'self_reported' | null;
  isClaimed: boolean;
  isArchived: boolean;
}

export interface LinkSampleSelfReportedMarkersDto {
  isNewcomerCommit: boolean;
  personCreatedVia: string | null;
  birthSource: 'verified' | 'self_reported' | null;
  nameSource: 'verified' | 'self_reported' | null;
  claimVia: string | null;
  edgeTrust: string | null;
}

export interface LinkSampleDetailDto extends LinkSampleQueueItemDto {
  proposerRelation: LinkRequestRelation;
  parentRole: ParentType;
  parentAcceptedAt: string | null;
  childAcceptedAt: string | null;
  committedEdgeId: string | null;
  createdPersonId: string | null;
  reviewReason: string | null;
  edge: {
    id: string;
    parentId: string;
    childId: string;
    parentType: ParentType;
    confidence: string;
    trust: string;
    createdAt: string;
  } | null;
  parent: LinkSamplePersonFactsDto;
  child: LinkSamplePersonFactsDto;
  selfReportedMarkers: LinkSampleSelfReportedMarkersDto;
  duplicateCandidates: LinkReviewCandidateDto[];
}

export interface DecideLinkSampleDto {
  decision: LinkSampleDecision;
  reason?: string;
}

export interface DecideLinkSampleResponseDto {
  sample: LinkSampleQueueItemDto;
  linkRequestStatus: LinkRequestStatus;
  edgeArchived: boolean;
  personArchived: boolean;
  claimRevoked: boolean;
  verifiedRoleRemoved: boolean;
}

/**
 * KIN-04 (REL-FR-008/009): neutral relation steps only. Never a kinship term: clients may label a path later
 * from an approved dataset. A step reads "from the previous person, the next person is their <kind>".
 */
export type KinshipPathStepKind = 'parent' | 'child' | 'spouse';

/** A visible Person on the path (id only) or a neutral placeholder with no id and no name. */
export type KinshipPathNodeDto = { personId: string } | { hidden: true };

export interface KinshipPathDto {
  nodes: KinshipPathNodeDto[];
  /** steps.length === nodes.length - 1; steps[i] relates nodes[i] to nodes[i + 1]. */
  steps: KinshipPathStepKind[];
  hops: number;
}

export interface KinshipPathResponseDto {
  path: KinshipPathDto;
  /** Present only for an authorised admin who asked for `alternates=true`. */
  alternates?: KinshipPathDto[];
}

/** People whose stored gotra may only be the old default, within the admin's branches. */
export interface GotraToCheckDto {
  items: Array<{ id: string; name: string | null; generation: number | null; branchName: string | null }>;
  total: number;
}

/** Living grown-ups in the tree without an account, within the admin's branches. */
export interface NotJoinedItemDto {
  id: string;
  name: string | null;
  generation: number | null;
  branchName: string | null;
  lastInvitedAt?: string | null;
  lastInvitedStatus?: string | null;
  inviteCount?: number;
}

export interface NotJoinedDto {
  items: NotJoinedItemDto[];
  total: number;
}

/** Living or deceased people missing key family-book details, within the admin's branches. */
export type MissingDetailKind = 'birth' | 'photo' | 'parents';

export interface MissingDetailItemDto {
  id: string;
  name: string | null;
  generation: number | null;
  branchId: string | null;
  branchName: string | null;
  missing: MissingDetailKind[];
}

export interface MissingDetailsDto {
  items: MissingDetailItemDto[];
  total: number;
  counts: { birth: number; photo: number; parents: number };
  branches: Array<{ id: string; name: string }>;
}

/**
 * RELATED #1: short neutral relation summary from the signed-in member's Person to another Person.
 * - `self`: the target is the viewer's own Person.
 * - `relative`: a confirmed path exists, but at least one intermediate Person is hidden; never reveals steps or count.
 * - `steps`: all intermediate Persons and the target are visible; neutral parent/child/spouse steps only.
 */
export type KinshipRelationSummaryDto =
  | { kind: 'self' }
  | { kind: 'relative' }
  | { kind: 'steps'; steps: KinshipPathStepKind[] };

export interface KinshipRelationsRequestDto {
  personIds: string[];
}

export interface KinshipRelationsResponseDto {
  relations: Record<string, KinshipRelationSummaryDto>;
}
