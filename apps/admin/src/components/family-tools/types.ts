/**
 * Shared types for the Bansaj family-tools page bodies (p3, p4, p5, p6, p9, p10).
 *
 * All components take data and async actions as props. No fetch calls or
 * hard-coded sample records live in this folder.
 *
 * Every runtime consumer treats nested fields defensively because server
 * responses may omit optional properties.
 */

export type ActionResult =
  | { ok: true; message?: string }
  | { ok: false; error?: string };

export type ActionResponse = void | ActionResult;

export interface FamilyViewer {
  /** Stable identifier used to guard against self-assignment (never rendered). */
  id: string;
  /** Display name used in calm, plain-English sentences. */
  name: string;
  /** Plain-English role label, e.g. "Family owner". */
  roleLabel?: string | null;
}

export interface BranchSummary {
  id: string;
  name: string;
  isPrivate: boolean;
  /**
   * Living/total member count. Must only be provided for open branches.
   * Components never display a count when `isPrivate` is true.
   */
  memberCount?: number | null;
  adminCount?: number | null;
  firstAncestorName?: string | null;
  /** Optional list of current admin names for summary rows. */
  adminNames?: string[];
  /** Optional label for why the branch needs attention, e.g. "Only 1 admin". */
  statusLabel?: string | null;
}

export interface AdultMember {
  id: string;
  name: string;
  /** Non-sensitive subtitle, e.g. "Joined 2 years ago · Lives in Bharatpur". Never phone or email. */
  subtitle?: string | null;
  /** Optional short branch label shown in pickers. */
  branchName?: string | null;
  /** Optional life-years hint, e.g. "1944–2016". */
  lifeYears?: string | null;
}

export interface BranchAdminPerson {
  id: string;
  name: string;
  /** Non-sensitive subtitle, e.g. "Admin since April 2026 · Bharatpur". */
  sinceLabel?: string | null;
  location?: string | null;
  roleNote?: string | null;
}

/* -------------------------------------------------------------------------- */
/* p3 — Split a branch                                                        */
/* -------------------------------------------------------------------------- */

export interface SplitChildLine {
  id: string;
  name: string;
  /** Descendants strictly below this child (excluding the child). */
  belowCount: number;
  /** Total moving from this child's line (including the child). */
  totalCount: number;
  /** Optional sample names to display in the calm pill below the card. */
  sampleNames?: string[];
  /** Optional remaining count beyond `sampleNames`. */
  moreCount?: number | null;
}

export interface SplitAncestorOption {
  id: string;
  name: string;
  lifeYears?: string | null;
  /** Current branch label when staying, e.g. "Kathmandu branch". */
  currentBranchName?: string | null;
  /** People below this ancestor, if already known. */
  peopleCount?: number | null;
  /** When true, the owner may not split below this ancestor. */
  isInPrivateBranch?: boolean;
  privateBranchName?: string | null;
}

export interface SplitPreviewData {
  ancestorId: string;
  totalMoving: number;
  childLines: SplitChildLine[];
  /** Optional message if the split is blocked by privacy or policy rules. */
  blockedReason?: string | null;
}

export interface SplitBranchInput {
  ancestorId: string;
  branchName: string;
  adminIds: string[];
}

export interface SplitBranchViewProps {
  familyName?: string | null;
  /** Optional shared-ancestor heading shown above the selectable ancestors. */
  sharedAncestorsLabel?: string | null;
  ancestors: SplitAncestorOption[];
  selectedAncestorId?: string | null;
  /** Called when the user selects an ancestor so the caller can fetch/update the preview. */
  onSelectAncestor?: (ancestorId: string) => void | Promise<void>;
  /** Exact move count and child-line breakdown for `selectedAncestorId`. */
  preview?: SplitPreviewData | null;
  previewLoading?: boolean;
  previewError?: string | null;
  onRetryPreview?: () => void;
  /** Eligible adult candidates who can be picked as branch admins. */
  adminCandidates: AdultMember[];
  /** Existing branch names (case-insensitive check) to prevent duplicates. */
  existingBranchNames?: string[];
  /** Optional initial branch name and admin IDs. */
  initialBranchName?: string;
  initialAdminIds?: string[];
  loading?: boolean;
  error?: string | null;
  onRetry?: () => void;
  onCancel?: () => void;
  /** Called once the user confirms inside the dialog. */
  onSplitBranch: (input: SplitBranchInput) => Promise<ActionResponse>;
}

/* -------------------------------------------------------------------------- */
/* p4 — Join two branches                                                     */
/* -------------------------------------------------------------------------- */

export interface JoinBranchOption {
  id: string;
  name: string;
  memberCount: number;
  isPrivate: boolean;
  /** True only when a private branch's own admins have already agreed to join. */
  privateConsentGranted?: boolean;
  admins: BranchAdminPerson[];
}

export interface JoinBranchesInput {
  sourceBranchId: string;
  targetBranchId: string;
  keptAdminIds: string[];
  /** Always "JOIN" when triggered from the confirmation dialog. */
  confirmationWord: 'JOIN';
}

export interface JoinBranchesViewProps {
  familyName?: string | null;
  /** Branch being joined in (absorbed into target). */
  sourceBranch?: JoinBranchOption | null;
  /** Main branch kept after joining. */
  targetBranch?: JoinBranchOption | null;
  /** Optional list of branches allowing the user to switch source and target. */
  availableBranches?: JoinBranchOption[];
  onSelectBranches?: (sourceBranchId: string, targetBranchId: string) => void | Promise<void>;
  /** Defaults to 2 (recommended number of admins). */
  maxKeptAdmins?: number;
  loading?: boolean;
  error?: string | null;
  onRetry?: () => void;
  onCancel?: () => void;
  onJoinBranches: (input: JoinBranchesInput) => Promise<ActionResponse>;
}

/* -------------------------------------------------------------------------- */
/* p5 — Move history with 7-day undo                                          */
/* -------------------------------------------------------------------------- */

export type MoveKind = 'split' | 'join' | 'move' | 'create' | 'private_update';

export type MoveHistoryRange = '30d' | '90d' | 'all';

export interface MoveHistoryEntry {
  id: string;
  kind?: MoveKind | null;
  /** Short headline, e.g. "Split Pokhara branch from Main family". */
  title: string;
  /** Plain-English summary. Ignored when `isPrivate` is true. */
  description?: string | null;
  /** Branch name shown when `isPrivate` is true so private details never leak. */
  branchName?: string | null;
  isPrivate?: boolean;
  /** Number of people affected (never shown when `isPrivate` is true). */
  peopleCount?: number | null;
  actorName?: string | null;
  actorRole?: string | null;
  /** ISO timestamp when the move occurred. */
  createdAt?: string | null;
  /** Optional explicit expiry ISO timestamp (capped at 7 days from `createdAt`). */
  undoExpiresAt?: string | null;
  /** ISO timestamp when this move was undone, if already reversed. */
  undoneAt?: string | null;
  /** Optional name of the person who reversed the move. */
  undoneByName?: string | null;
  /** Caller may explicitly lock undo even within the 7-day window. */
  canUndo?: boolean;
}

export interface MoveHistoryViewProps {
  familyName?: string | null;
  /**
   * Current timestamp supplied by the caller (ISO string or Date).
   * Used for all 7-day undo window calculations so results are deterministic.
   */
  now: string | Date;
  entries: MoveHistoryEntry[];
  /** Optional controlled timeframe filter. */
  range?: MoveHistoryRange;
  onRangeChange?: (range: MoveHistoryRange) => void;
  loading?: boolean;
  error?: string | null;
  onRetry?: () => void;
  onUndoMove: (entryId: string) => Promise<ActionResponse>;
}

/* -------------------------------------------------------------------------- */
/* p6 — Branch admins                                                         */
/* -------------------------------------------------------------------------- */

export interface BranchAdminsRecord {
  branch: BranchSummary;
  admins: BranchAdminPerson[];
  /** Eligible adults inside this branch who are not currently admins. */
  candidates: AdultMember[];
}

export interface ReplaceBranchAdminInput {
  branchId: string;
  removeAdminId: string;
  addMemberId: string;
}

export interface BranchAdminsViewProps {
  familyName?: string | null;
  branches: BranchAdminsRecord[];
  selectedBranchId?: string | null;
  onSelectBranch?: (branchId: string) => void;
  loading?: boolean;
  error?: string | null;
  onRetry?: () => void;
  onAddAdmin: (branchId: string, memberId: string) => Promise<ActionResponse>;
  onRemoveAdmin: (branchId: string, adminId: string) => Promise<ActionResponse>;
  onReplaceAdmin: (input: ReplaceBranchAdminInput) => Promise<ActionResponse>;
}

/* -------------------------------------------------------------------------- */
/* p9 — People without a place (never phone or email)                         */
/* -------------------------------------------------------------------------- */

export type PlacementRelation =
  | 'child'
  | 'spouse'
  | 'parent'
  | 'sibling'
  | 'distant';

export interface UnplacedPerson {
  id: string;
  name: string;
  /** Name of the person who invited them. */
  invitedByName?: string | null;
  /** Plain-English waiting time, e.g. "Waiting 3 days". */
  waitingLabel?: string | null;
  /** Short plain-English date/age label, e.g. "3 days ago". */
  invitedAgoLabel?: string | null;
  /** Note provided at invite time. Never include phone numbers or emails. */
  note?: string | null;
  /** True when the person is currently kept as a close friend or mit. */
  isFriendOrMit?: boolean;
  /** Optional hint badge, e.g. "Mit". */
  tagLabel?: string | null;
}

export interface RelativeOption {
  id: string;
  name: string;
  branchName?: string | null;
  lifeYears?: string | null;
}

export interface PlacePersonInput {
  personId: string;
  relativeId: string;
  relation: PlacementRelation;
  /** Optional intermediate relation description for distant links. Defaults to "name not known". */
  intermediateLabel?: string | null;
}

export interface PeopleWithoutPlaceViewProps {
  familyName?: string | null;
  /** People currently waiting to be placed in the tree. */
  waiting: UnplacedPerson[];
  /** People kept as close family friends or mit without a branch link. */
  friendsAndMit: UnplacedPerson[];
  /** Relatives that a waiting person can be connected to. */
  relativeOptions: RelativeOption[];
  loading?: boolean;
  error?: string | null;
  onRetry?: () => void;
  /** Optional callback to search relatives when the list is large. */
  onSearchRelatives?: (query: string) => void;
  /** Called once confirmed to place a person or send for a second yes. */
  onPlacePerson: (input: PlacePersonInput) => Promise<ActionResponse>;
  /** Called once confirmed to keep someone outside the tree as a friend / mit. */
  onKeepAsFriendOrMit: (personId: string) => Promise<ActionResponse>;
}

/* -------------------------------------------------------------------------- */
/* p10 — Private branch as the family owner sees it                           */
/* -------------------------------------------------------------------------- */

/**
 * Intentionally excludes any list or count of living people inside the branch.
 */
export interface PrivateBranchOwnerData {
  id: string;
  name: string;
  /** When false, the branch admins turned privacy off. */
  isPrivate: boolean;
  /** ISO date or formatted date string since the branch became private. */
  privateSince?: string | null;
  /** Name of the branch admin who turned on the private setting. */
  madePrivateByName?: string | null;
  /** First ancestor of the branch (visible to everyone). */
  firstAncestor?: {
    name: string;
    lifeYears?: string | null;
  } | null;
  /** Shared ancestor heading above this branch, e.g. "Bhim Bahadur & Indra Maya Gurung". */
  sharedAncestorsLabel?: string | null;
  /** Current branch admins. Empty array only when no admin is left. */
  admins: BranchAdminPerson[];
}

export interface MessageBranchAdminsInput {
  branchId: string;
  /** When omitted, the message goes to all admins of the branch. */
  recipientAdminId?: string | null;
  message: string;
}

export interface PrivateBranchOwnerViewProps {
  familyName?: string | null;
  viewer: FamilyViewer;
  branch?: PrivateBranchOwnerData | null;
  /**
   * Adults who may be chosen as a replacement admin when `branch.admins` is empty.
   * The viewer is always excluded even if accidentally included by the caller.
   */
  replacementAdminCandidates?: AdultMember[];
  loading?: boolean;
  error?: string | null;
  onRetry?: () => void;
  onBack?: () => void;
  /** Called if the branch became open again and the owner taps to open it. */
  onOpenBranch?: (branchId: string) => void;
  /** Called when sending a message to all admins or a specific admin. */
  onMessageAdmins?: (input: MessageBranchAdminsInput) => Promise<ActionResponse>;
  /**
   * Called only when no admin is left and the owner chooses someone other than themselves.
   */
  onAssignAdminWhenEmpty?: (branchId: string, memberId: string) => Promise<ActionResponse>;
}
