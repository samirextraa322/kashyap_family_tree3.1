import type {
  CreateFamilyBranchRequest,
  FamilyBranchAdminDto,
  FamilyBranchAdminOffersDto,
  FamilyBranchChangeDto,
  FamilyBranchChangesDto,
  FamilyBranchDetailDto,
  FamilyBranchDto,
  FamilyBranchPreviewDto,
  FamilyBranchPersonDto,
  FamilyBranchesDto,
  JoinFamilyBranchRequest,
  MoveToFamilyBranchRequest,
  UpdateFamilyBranchRequest,
} from '@kashyap/contracts';
import { ApiClient, ApiError } from './api-client';

export const FAMILY_BRANCH_MAX_ADMINS = 4;
export const FAMILY_BRANCH_MAX_CREATE_ADMINS = 2;
export const FAMILY_BRANCH_MAX_NAME_LENGTH = 60;
export const FAMILY_BRANCH_UNDO_DAYS = 7;

const DEVANAGARI_RE = /[\u0900-\u097F]/;

/**
 * Strictly parses GET /capabilities for the familyBranches flag.
 * Fails closed (returns false) for null, arrays, malformed objects, or anything other than boolean true.
 */
export function parseFamilyBranchesCapability(payload: unknown): boolean {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    return false;
  }
  return (payload as { familyBranches?: unknown }).familyBranches === true;
}

/**
 * Returns true when an error came from a lost network response (no HTTP status from server).
 */
export function isLostAnswerError(error: unknown): boolean {
  if (error instanceof ApiError) return false;
  if (!error || typeof error !== 'object') return true;
  if (error instanceof DOMException && error.name === 'AbortError') return true;
  if (error instanceof TypeError) return true;
  const msg = error instanceof Error ? error.message.toLowerCase() : '';
  return msg.includes('failed to fetch') || msg.includes('network') || msg.includes('load failed');
}

export const LOST_ANSWER_WRITE_MESSAGE =
  'We did not get an answer from the server. Your change may or may not have gone through. Refresh this page to check before trying again.';

export const LOST_ANSWER_READ_MESSAGE =
  'We could not reach the server. Please check your internet connection and try again.';

const ERROR_MESSAGES: Record<string, string> = {
  BRANCH_PRIVATE: 'A private branch is in the way. Its admins need to open it first.',
  BRANCH_PRIVACY_TOO_SOON: 'Privacy can be changed only once a day. Please try again tomorrow.',
  BRANCH_CHANGED: 'This branch changed since you opened it. Refresh this page before saving.',
  BRANCH_CHANGED_SINCE:
    'Something has changed since this move. Undoing it now would lose that change, so nothing was done.',
  UNDO_CLOSED: 'The 7-day Undo window for this move has ended. Nobody was moved.',
  BRANCH_HAS_ADMIN: 'This option is only for a private branch that has no admin left.',
  BRANCH_ADMINS_DECIDE: 'This branch is private. Only its own admins choose or remove its admins.',
  BRANCH_ADMIN_REQUIRED: 'Only an admin of this branch can change its privacy setting.',
  NOT_A_BRANCH_ADMIN: 'Choose from the admins of the two branches being joined.',
  NOT_A_BRANCH_MEMBER:
    'Only someone in this branch who has joined with their own account can be made an admin.',
  TOO_MANY_ADMINS: 'This branch already has enough admins (up to 4 per branch, 2 when creating or joining).',
  TOO_MANY_BRANCHES: 'This family already has the maximum of 40 branches.',
  BRANCH_FIRST_ANCESTOR: 'A branch starts from this person. Join the two branches instead.',
  BRANCH_STARTS_THERE: 'A branch already starts from this person.',
  BRANCH_NEEDS_DESCENDANTS: 'A branch must start from someone who has children recorded in the tree.',
  SAME_BRANCH: 'Choose two different branches.',
  NAME_REQUIRED: 'Please enter a name for this branch.',
  NAME_INVALID: 'Use a short name (up to 60 characters) with letters, numbers, and simple marks.',
  PRIVATE_REQUIRED: 'Choose whether this branch should be private or open.',
  MINOR_NOT_ALLOWED: 'Only adults (age 18 or older) can look after a branch.',
  FAMILY_OWNER_REQUIRED: 'Only the family owner can do this.',
  FAMILY_BRANCH_NOT_FOUND: 'This branch could not be found.',
  BRANCH_CHANGE_NOT_FOUND: 'This move could not be found.',
  BRANCH_OFFER_NOT_FOUND: 'This offer is no longer available.',
  PERSON_NOT_FOUND: 'That person could not be found.',
  FAMILY_NOT_FOUND: 'Your family could not be found.',
};

/**
 * Translates any error from a family-branches API call into plain English without leaking raw codes.
 */
export function familyBranchErrorMessage(
  error: unknown,
  fallback: string,
  options?: { isWrite?: boolean },
): string {
  if (isLostAnswerError(error)) {
    return options?.isWrite ? LOST_ANSWER_WRITE_MESSAGE : LOST_ANSWER_READ_MESSAGE;
  }
  if (error instanceof ApiError) {
    if (error.code && ERROR_MESSAGES[error.code]) {
      return ERROR_MESSAGES[error.code];
    }
    const rawCode =
      error.details && typeof error.details.code === 'string' ? error.details.code : undefined;
    if (rawCode && ERROR_MESSAGES[rawCode]) {
      return ERROR_MESSAGES[rawCode];
    }
    if (error.status === 404) {
      return 'This branch feature or item is not available right now.';
    }
    if (error.status === 403) {
      return 'You do not have permission to do this.';
    }
    if (error.status === 429) {
      return 'Too many requests right now. Please wait a moment and try again.';
    }
    if (error.status >= 500) {
      return options?.isWrite
        ? 'The server could not finish saving. Please refresh to check whether it went through before trying again.'
        : fallback;
    }
    if (error.message && !DEVANAGARI_RE.test(error.message)) {
      return error.message;
    }
  }
  return fallback;
}

/**
 * Returns true if the error specifically indicates an explicit server refusal (4xx) rather than a network outage.
 */
export function isExplicitBranchRefusal(error: unknown): boolean {
  return error instanceof ApiError && error.status >= 400 && error.status < 500;
}

function cleanEnglishText(value: string | null | undefined): string {
  if (typeof value !== 'string') return '';
  const trimmed = value.trim();
  if (!trimmed || DEVANAGARI_RE.test(trimmed)) return '';
  return trimmed;
}

/**
 * English-only branch label. Never shows Devanagari on the English portal.
 */
export function englishBranchName(
  branch: { nameEnglish?: string | null; nameNepali?: string | null } | null | undefined,
  fallback = 'Unnamed branch',
): string {
  if (!branch) return fallback;
  return cleanEnglishText(branch.nameEnglish) || fallback;
}

/**
 * English-only person label. Never shows Devanagari or phone numbers on the English portal.
 */
export function englishPersonName(
  person: { nameEnglish?: string | null; nameNepali?: string | null } | null | undefined,
  fallback = 'Name not in English',
): string {
  if (!person) return fallback;
  const en = cleanEnglishText(person.nameEnglish);
  if (!en || en.toLowerCase() === 'unknown') return fallback;
  return en;
}

export function formatShortBranchDate(iso: string | null | undefined, withTime = false): string {
  if (!iso) return 'Date unavailable';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return 'Date unavailable';
  try {
    const formatted = new Intl.DateTimeFormat('en-GB', {
      timeZone: 'Asia/Kathmandu',
      day: 'numeric',
      month: 'short',
      year: 'numeric',
      hour: withTime ? '2-digit' : undefined,
      minute: withTime ? '2-digit' : undefined,
    }).format(d);
    return withTime ? `${formatted} · Nepal time` : formatted;
  } catch {
    return d.toDateString();
  }
}

export interface UndoWindowInfo {
  state: 'undone' | 'closed' | 'open';
  daysLeft: number;
  isUrgent: boolean;
  progressPercent: number;
  label: string;
}

export function getUndoWindowInfo(
  change: Pick<FamilyBranchChangeDto, 'undoUntil' | 'undoneAt'>,
  nowMs: number = Date.now(),
): UndoWindowInfo {
  if (change.undoneAt) {
    return {
      state: 'undone',
      daysLeft: 0,
      isUrgent: false,
      progressPercent: 0,
      label: `Undone on ${formatShortBranchDate(change.undoneAt)}`,
    };
  }
  const untilMs = new Date(change.undoUntil).getTime();
  if (Number.isNaN(untilMs) || untilMs <= nowMs) {
    return {
      state: 'closed',
      daysLeft: 0,
      isUrgent: false,
      progressPercent: 0,
      label: '0 days left of 7',
    };
  }
  const remainingMs = untilMs - nowMs;
  const daysLeft = Math.min(FAMILY_BRANCH_UNDO_DAYS, Math.max(1, Math.ceil(remainingMs / 86_400_000)));
  const progressPercent = Math.round((daysLeft / FAMILY_BRANCH_UNDO_DAYS) * 100);
  return {
    state: 'open',
    daysLeft,
    isUrgent: daysLeft <= 2,
    progressPercent,
    label: `${daysLeft} ${daysLeft === 1 ? 'day' : 'days'} left of 7`,
  };
}

export function describeBranchChange(change: FamilyBranchChangeDto): {
  title: string;
  detail: string;
  isPrivate: boolean;
} {
  const branchName = englishBranchName(
    { nameEnglish: change.branchNameEnglish, nameNepali: change.branchNameNepali },
    'Family branch',
  );
  const otherName = change.otherBranchNameEnglish || change.otherBranchNameNepali
    ? englishBranchName(
        { nameEnglish: change.otherBranchNameEnglish, nameNepali: change.otherBranchNameNepali },
        'another branch',
      )
    : null;
  const isPrivate = change.peopleCount === null;
  const countText =
    typeof change.peopleCount === 'number'
      ? `${change.peopleCount} ${change.peopleCount === 1 ? 'person' : 'people'}`
      : null;

  if (change.kind === 'MADE_PRIVATE' || change.kind === 'MADE_OPEN') {
    return {
      title: `${branchName} made ${change.kind === 'MADE_PRIVATE' ? 'private' : 'open'}`,
      detail: 'Branch privacy changed',
      isPrivate,
    };
  }

  if (isPrivate) {
    return {
      title: `${branchName} updated`,
      detail: 'Details private',
      isPrivate: true,
    };
  }

  switch (change.kind) {
    case 'CREATE':
      return {
        title: otherName ? `Split ${branchName} from ${otherName}` : `Created ${branchName}`,
        detail: countText ? `${countText} moved into ${branchName}` : `Started ${branchName}`,
        isPrivate: false,
      };
    case 'MOVE':
      return {
        title: countText ? `Moved ${countText} into ${branchName}` : `Moved people into ${branchName}`,
        detail: otherName ? `From ${otherName} into ${branchName}` : `Into ${branchName}`,
        isPrivate: false,
      };
    case 'JOIN':
      return {
        title: otherName ? `Joined ${otherName} into ${branchName}` : `Joined into ${branchName}`,
        detail: countText ? `${countText} moved into ${branchName}` : 'Branches joined together',
        isPrivate: false,
      };
    case 'ARCHIVE':
      return {
        title: `Archived ${branchName}`,
        detail: countText ? `${countText} returned to the family tree` : 'Branch put away',
        isPrivate: false,
      };
  }
}

export function validateBranchNameInput(name: string): string | null {
  const normalized = name.normalize('NFC').replace(/\s+/g, ' ').trim();
  if (!normalized) {
    return 'Please enter a name for this branch.';
  }
  if (Array.from(normalized).length > FAMILY_BRANCH_MAX_NAME_LENGTH) {
    return `Keep the branch name under ${FAMILY_BRANCH_MAX_NAME_LENGTH} characters.`;
  }
  if (DEVANAGARI_RE.test(normalized)) {
    return 'Please write the branch name in English letters.';
  }
  if (!/^[A-Za-z0-9 .,'’()\-&/]+$/.test(normalized) || !/[A-Za-z]/.test(normalized)) {
    return 'Use English letters, numbers, and simple punctuation in the branch name.';
  }
  return null;
}

// ---- Guard helpers mirroring services/api/src/modules/families/branches.service.ts

/** POST /families/:familyId/branches and /preview: OWNER only. */
export function canCreateBranch(list: Pick<FamilyBranchesDto, 'canCreate'> | null): boolean {
  return Boolean(list?.canCreate);
}

/** PATCH /family-branches/:id: owner only, hidden on private branch owner view (p10). */
export function canRenameBranch(branch: Pick<FamilyBranchDto, 'canManage' | 'isPrivate'>): boolean {
  return branch.canManage && !branch.isPrivate;
}

/** POST /family-branches/:id/archive: owner only and branch must be open. */
export function canArchiveBranch(branch: Pick<FamilyBranchDto, 'canManage' | 'isPrivate'>): boolean {
  return branch.canManage && !branch.isPrivate;
}

/** POST /family-branches/:id/move: owner only and branch must be open. */
export function canMoveIntoBranch(branch: Pick<FamilyBranchDto, 'canManage' | 'isPrivate'>): boolean {
  return branch.canManage && !branch.isPrivate;
}

/** POST /family-branches/:id/join: owner only and both branches must be open. */
export function canJoinBranch(branch: Pick<FamilyBranchDto, 'canManage' | 'isPrivate'>): boolean {
  return branch.canManage && !branch.isPrivate;
}

/** POST /family-branches/:id/admins: private -> branch admin; open -> owner; max 4. */
export function canAddBranchAdmin(
  branch: Pick<FamilyBranchDto, 'isPrivate' | 'isAdmin' | 'canManage' | 'admins'>,
): boolean {
  const allowed = branch.isPrivate ? branch.isAdmin : branch.canManage;
  return allowed && branch.admins.length < FAMILY_BRANCH_MAX_ADMINS;
}

/** DELETE /family-branches/:id/admins/:personId: self always; others -> owner on open branch. Requires personId. */
export function canRemoveBranchAdmin(
  branch: Pick<FamilyBranchDto, 'isPrivate' | 'canManage'>,
  admin: Pick<FamilyBranchAdminDto, 'personId' | 'me'>,
): boolean {
  if (!admin.personId) return false;
  if (admin.me) return true;
  return branch.canManage && !branch.isPrivate;
}

/** POST /family-branches/:id/privacy: branch admin only. */
export function canToggleBranchPrivacy(branch: Pick<FamilyBranchDto, 'isAdmin'>): boolean {
  return branch.isAdmin;
}

/** GET/POST /family-branches/:id/admin-offers (accept): owner on private branch with no admin left. */
export function canReviewBranchOffers(
  branch: Pick<FamilyBranchDto, 'isPrivate' | 'canManage' | 'admins'>,
): boolean {
  return branch.isPrivate && branch.canManage && branch.admins.length === 0;
}

/** POST /family-branches/:id/admin-offers: server sets canOfferToLookAfter. */
export function canOfferToLookAfterBranch(
  branch: Pick<FamilyBranchDto, 'canOfferToLookAfter'>,
): boolean {
  return branch.canOfferToLookAfter;
}

/** Owner viewing a private branch they do not belong to (p10). */
export function isPrivateOutsideView(
  branch: Pick<FamilyBranchDto, 'isPrivate' | 'isMember'>,
): boolean {
  return branch.isPrivate && !branch.isMember;
}

/** Checks whether the user may open the family-branches section. */
export function hasFamilyBranchPortalRole(roles: readonly string[]): boolean {
  return roles.some((role) => role !== 'GUEST' && role !== 'REGISTERED_USER');
}

// ---- API methods (all use ApiClient.json which keeps status + errorCode + details)

export const FamilyBranchesApi = {
  list(familyId: string, token: string): Promise<FamilyBranchesDto> {
    return ApiClient.json<FamilyBranchesDto>(
      `/families/${encodeURIComponent(familyId)}/branches`,
      token,
    );
  },

  getOne(branchId: string, token: string): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/family-branches/${encodeURIComponent(branchId)}`,
      token,
    );
  },

  preview(familyId: string, personId: string, token: string): Promise<FamilyBranchPreviewDto> {
    return ApiClient.json<FamilyBranchPreviewDto>(
      `/families/${encodeURIComponent(familyId)}/branches/preview`,
      token,
      'POST',
      { personId },
    );
  },

  create(
    familyId: string,
    body: CreateFamilyBranchRequest,
    token: string,
  ): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/families/${encodeURIComponent(familyId)}/branches`,
      token,
      'POST',
      body,
    );
  },

  rename(
    branchId: string,
    body: UpdateFamilyBranchRequest,
    token: string,
  ): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/family-branches/${encodeURIComponent(branchId)}`,
      token,
      'PATCH',
      body,
    );
  },

  addAdmin(branchId: string, personId: string, token: string): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/family-branches/${encodeURIComponent(branchId)}/admins`,
      token,
      'POST',
      { personId },
    );
  },

  removeAdmin(branchId: string, personId: string, token: string): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/family-branches/${encodeURIComponent(branchId)}/admins/${encodeURIComponent(personId)}`,
      token,
      'DELETE',
    );
  },

  ancestors(familyId: string, token: string): Promise<{ ancestors: FamilyBranchPersonDto[] }> {
    return ApiClient.json<{ ancestors: FamilyBranchPersonDto[] }>(
      `/families/${encodeURIComponent(familyId)}/branch-ancestors`, token,
    );
  },

  setPrivacy(branchId: string, isPrivate: boolean, token: string): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/family-branches/${encodeURIComponent(branchId)}/privacy`,
      token,
      'POST',
      { private: isPrivate },
    );
  },

  move(
    branchId: string,
    body: MoveToFamilyBranchRequest,
    token: string,
  ): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/family-branches/${encodeURIComponent(branchId)}/move`,
      token,
      'POST',
      body,
    );
  },

  join(
    sourceBranchId: string,
    body: JoinFamilyBranchRequest,
    token: string,
  ): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/family-branches/${encodeURIComponent(sourceBranchId)}/join`,
      token,
      'POST',
      body,
    );
  },

  archive(branchId: string, token: string): Promise<{ success: true }> {
    return ApiClient.json<{ success: true }>(
      `/family-branches/${encodeURIComponent(branchId)}/archive`,
      token,
      'POST',
    );
  },

  changes(familyId: string, token: string): Promise<FamilyBranchChangesDto> {
    return ApiClient.json<FamilyBranchChangesDto>(
      `/families/${encodeURIComponent(familyId)}/branch-changes`,
      token,
    );
  },

  undoChange(changeId: string, token: string): Promise<{ success: true }> {
    return ApiClient.json<{ success: true }>(
      `/family-branch-changes/${encodeURIComponent(changeId)}/undo`,
      token,
      'POST',
    );
  },

  offerToLookAfter(branchId: string, token: string): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/family-branches/${encodeURIComponent(branchId)}/admin-offers`,
      token,
      'POST',
    );
  },

  listOffers(branchId: string, token: string): Promise<FamilyBranchAdminOffersDto> {
    return ApiClient.json<FamilyBranchAdminOffersDto>(
      `/family-branches/${encodeURIComponent(branchId)}/admin-offers`,
      token,
    );
  },

  acceptOffer(branchId: string, offerId: string, token: string): Promise<FamilyBranchDetailDto> {
    return ApiClient.json<FamilyBranchDetailDto>(
      `/family-branches/${encodeURIComponent(branchId)}/admin-offers/${encodeURIComponent(offerId)}/accept`,
      token,
      'POST',
    );
  },
};
