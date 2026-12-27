import { test, expect } from '@playwright/test';
import { Role, type FamilyBranchChangeDto, type FamilyBranchDto } from '@kashyap/contracts';
import {
  canAddBranchAdmin,
  canArchiveBranch,
  canCreateBranch,
  canJoinBranch,
  canMoveIntoBranch,
  canOfferToLookAfterBranch,
  canRemoveBranchAdmin,
  canRenameBranch,
  canReviewBranchOffers,
  canToggleBranchPrivacy,
  describeBranchChange,
  englishBranchName,
  englishPersonName,
  familyBranchErrorMessage,
  getUndoWindowInfo,
  isLostAnswerError,
  isPrivateOutsideView,
  parseFamilyBranchesCapability,
  validateBranchNameInput,
} from '../apps/admin/src/lib/family-branches';
import { pickFamilyAdmin, type FamilyAccess } from '../apps/admin/src/lib/family-admin';
import { isFamilyBranchRoute, mayOpen } from '../apps/admin/src/lib/nav-roles';
import { ApiError } from '../apps/admin/src/lib/api-client';

const DEVANAGARI_RE = /[\u0900-\u097F]/;

const ownerAccess: FamilyAccess = {
  status: 'ready',
  family: { familyId: 'fam-1', name: 'Gurung Family', role: 'OWNER' },
};
const adminAccess: FamilyAccess = {
  status: 'ready',
  family: { familyId: 'fam-1', name: 'Gurung Family', role: 'ADMIN' },
};
const noFamilyAccess: FamilyAccess = { status: 'ready', family: null };

const baseBranch = (overrides: Partial<FamilyBranchDto> = {}): FamilyBranchDto => ({
  branchId: 'b-1',
  familyId: 'fam-1',
  nameNepali: 'पोखरा शाखा',
  nameEnglish: 'Pokhara branch',
  isPrivate: false,
  firstAncestor: { personId: 'p-1', nameNepali: 'हरि', nameEnglish: 'Hari Gurung' },
  peopleCount: 43,
  isMember: false,
  admins: [
    { personId: 'p-2', nameNepali: 'मीना', nameEnglish: 'Meena Gurung', me: false },
    { personId: 'p-3', nameNepali: 'राजु', nameEnglish: 'Raju Tamang', me: false },
  ],
  needsSecondAdmin: false,
  isAdmin: false,
  canOfferToLookAfter: false,
  canManage: true,
  version: 1,
  ...overrides,
});

test('parseFamilyBranchesCapability fails closed on anything other than boolean true', () => {
  expect(parseFamilyBranchesCapability({ familyBranches: true })).toBe(true);
  expect(parseFamilyBranchesCapability({ familyBranches: false })).toBe(false);
  expect(parseFamilyBranchesCapability({ familyBranches: 'true' })).toBe(false);
  expect(parseFamilyBranchesCapability({ familyBranches: 1 })).toBe(false);
  expect(parseFamilyBranchesCapability({})).toBe(false);
  expect(parseFamilyBranchesCapability([])).toBe(false);
  expect(parseFamilyBranchesCapability(null)).toBe(false);
  expect(parseFamilyBranchesCapability(undefined)).toBe(false);
});

test('mayOpen hides all /family-branches routes when capability is off or user has no family role', () => {
  const routes = [
    '/family-branches',
    '/family-branches/new',
    '/family-branches/join',
    '/family-branches/history',
    '/family-branches/admins',
    '/family-branches/abc-123',
  ];
  for (const route of routes) {
    expect(isFamilyBranchRoute(route)).toBe(true);
    expect(mayOpen(route, [Role.BRANCH_ADMIN], ownerAccess, false)).toBe(false);
    expect(mayOpen(route, [Role.BRANCH_ADMIN], noFamilyAccess, true)).toBe(false);
    expect(mayOpen(route, [Role.REGISTERED_USER], ownerAccess, true)).toBe(false);
    expect(mayOpen(route, [Role.GUEST], ownerAccess, true)).toBe(false);
    expect(mayOpen(route, [Role.BRANCH_ADMIN], { status: 'loading', family: null }, true)).toBe(false);
    expect(mayOpen(route, [Role.BRANCH_ADMIN], { status: 'error', family: null }, true)).toBe(false);
    expect(mayOpen(route, [Role.BRANCH_ADMIN], ownerAccess, true)).toBe(true);
    expect(mayOpen(route, [Role.BRANCH_ADMIN], adminAccess, true)).toBe(true);
  }
  // Old /branches route is never confused with /family-branches.
  expect(isFamilyBranchRoute('/branches')).toBe(false);
  expect(mayOpen('/branches', [Role.BRANCH_ADMIN], ownerAccess, true)).toBe(false);
  expect(mayOpen('/branches', [Role.BRANCH_ADMIN], noFamilyAccess, true)).toBe(true);
});

test('hasAppRole accounts keep full menu and gain /family-branches when capability is on', () => {
  const both = pickFamilyAdmin({
    families: [{ familyId: 'f-1', nameEnglish: 'Gurung Family', nameNepali: null, role: 'OWNER', isActive: true }],
    canStartFamily: false,
    hasAppRole: true,
  });
  const access: FamilyAccess = { status: 'ready', family: both };
  expect(mayOpen('/branches', [Role.BRANCH_ADMIN], access, true)).toBe(true);
  expect(mayOpen('/gotra', [Role.BRANCH_ADMIN], access, true)).toBe(true);
  expect(mayOpen('/family-branches', [Role.BRANCH_ADMIN], access, true)).toBe(true);
  expect(mayOpen('/family-branches', [Role.BRANCH_ADMIN], access, false)).toBe(false);
});

test('button guard helpers match server guards strictly', () => {
  const openOwner = baseBranch({ canManage: true, isPrivate: false, isAdmin: false });
  expect(canCreateBranch({ canCreate: true })).toBe(true);
  expect(canCreateBranch({ canCreate: false })).toBe(false);
  expect(canRenameBranch(openOwner)).toBe(true);
  expect(canArchiveBranch(openOwner)).toBe(true);
  expect(canMoveIntoBranch(openOwner)).toBe(true);
  expect(canJoinBranch(openOwner)).toBe(true);
  expect(canAddBranchAdmin(openOwner)).toBe(true);
  expect(canToggleBranchPrivacy(openOwner)).toBe(false);
  expect(canRemoveBranchAdmin(openOwner, { personId: 'p-2', me: false })).toBe(true);

  // Owner viewing private branch they do not belong to (p10): no mutations allowed except rescue offers when 0 admins.
  const privateOwner = baseBranch({
    isPrivate: true,
    isMember: false,
    isAdmin: false,
    canManage: true,
    peopleCount: null,
    admins: [{ nameNepali: 'दिपक', nameEnglish: 'Deepak Gurung', me: false }],
  });
  expect(isPrivateOutsideView(privateOwner)).toBe(true);
  expect(canRenameBranch(privateOwner)).toBe(false);
  expect(canArchiveBranch(privateOwner)).toBe(false);
  expect(canMoveIntoBranch(privateOwner)).toBe(false);
  expect(canJoinBranch(privateOwner)).toBe(false);
  expect(canAddBranchAdmin(privateOwner)).toBe(false);
  expect(canToggleBranchPrivacy(privateOwner)).toBe(false);
  expect(canRemoveBranchAdmin(privateOwner, { nameEnglish: 'Deepak Gurung', nameNepali: '', me: false } as never)).toBe(false);
  expect(canReviewBranchOffers(privateOwner)).toBe(false);

  // Private branch with 0 admins: owner reviews offers, member may offer.
  const orphanPrivateOwner = baseBranch({
    isPrivate: true,
    isMember: false,
    isAdmin: false,
    canManage: true,
    peopleCount: null,
    admins: [],
  });
  expect(canReviewBranchOffers(orphanPrivateOwner)).toBe(true);

  const orphanPrivateMember = baseBranch({
    isPrivate: true,
    isMember: true,
    isAdmin: false,
    canManage: false,
    admins: [],
    canOfferToLookAfter: true,
  });
  expect(canOfferToLookAfterBranch(orphanPrivateMember)).toBe(true);
  expect(canReviewBranchOffers(orphanPrivateMember)).toBe(false);

  // Branch admin of private branch can add admins and toggle privacy, and step down.
  const privateAdmin = baseBranch({
    isPrivate: true,
    isMember: true,
    isAdmin: true,
    canManage: false,
    admins: [{ personId: 'p-me', nameNepali: 'दिपक', nameEnglish: 'Deepak Gurung', me: true }],
  });
  expect(canAddBranchAdmin(privateAdmin)).toBe(true);
  expect(canToggleBranchPrivacy(privateAdmin)).toBe(true);
  expect(canRemoveBranchAdmin(privateAdmin, { personId: 'p-me', me: true })).toBe(true);
  expect(canRemoveBranchAdmin(privateAdmin, { personId: 'p-other', me: false })).toBe(false);
  expect(canArchiveBranch(privateAdmin)).toBe(false);

  // Max 4 admins blocks adding.
  const fullBranch = baseBranch({
    admins: [
      { personId: 'a1', nameNepali: '', nameEnglish: 'One', me: false },
      { personId: 'a2', nameNepali: '', nameEnglish: 'Two', me: false },
      { personId: 'a3', nameNepali: '', nameEnglish: 'Three', me: false },
      { personId: 'a4', nameNepali: '', nameEnglish: 'Four', me: false },
    ],
  });
  expect(canAddBranchAdmin(fullBranch)).toBe(false);
});

test('error codes map to plain English with no raw codes or Devanagari, and lost answers are detected', () => {
  const codes = [
    'BRANCH_PRIVATE',
    'BRANCH_PRIVACY_TOO_SOON',
    'BRANCH_CHANGED',
    'BRANCH_CHANGED_SINCE',
    'UNDO_CLOSED',
    'BRANCH_HAS_ADMIN',
    'BRANCH_ADMINS_DECIDE',
    'BRANCH_ADMIN_REQUIRED',
    'NOT_A_BRANCH_ADMIN',
    'NOT_A_BRANCH_MEMBER',
    'TOO_MANY_ADMINS',
    'TOO_MANY_BRANCHES',
    'BRANCH_FIRST_ANCESTOR',
    'BRANCH_STARTS_THERE',
    'BRANCH_NEEDS_DESCENDANTS',
    'SAME_BRANCH',
    'NAME_REQUIRED',
    'NAME_INVALID',
    'PRIVATE_REQUIRED',
    'MINOR_NOT_ALLOWED',
  ];
  for (const code of codes) {
    const err = new ApiError(409, code, 'raw message');
    const msg = familyBranchErrorMessage(err, 'Fallback');
    expect(msg).not.toBe('Fallback');
    expect(msg).not.toContain(code);
    expect(DEVANAGARI_RE.test(msg)).toBe(false);
    expect(isLostAnswerError(err)).toBe(false);
  }

  expect(isLostAnswerError(new TypeError('Failed to fetch'))).toBe(true);
  const lostMsg = familyBranchErrorMessage(new TypeError('Failed to fetch'), 'Fallback', { isWrite: true });
  expect(lostMsg).toContain('may or may not have gone through');
});

test('English-only name helpers and branch name validator never leak Devanagari', () => {
  expect(englishBranchName({ nameEnglish: 'Pokhara branch', nameNepali: 'पोखरा शाखा' })).toBe('Pokhara branch');
  expect(englishBranchName({ nameEnglish: null, nameNepali: 'पोखरा शाखा' })).toBe('Unnamed branch');
  expect(englishPersonName({ nameEnglish: 'Hari Gurung', nameNepali: 'हरि' })).toBe('Hari Gurung');
  expect(englishPersonName({ nameEnglish: 'हरि', nameNepali: 'हरि' })).toBe('Name not in English');
  expect(englishPersonName({ nameEnglish: 'Unknown', nameNepali: 'अज्ञात' })).toBe('Name not in English');

  expect(validateBranchNameInput('Pokhara branch')).toBeNull();
  expect(validateBranchNameInput('')).not.toBeNull();
  expect(validateBranchNameInput('पोखरा शाखा')).not.toBeNull();
  expect(validateBranchNameInput('A'.repeat(61))).not.toBeNull();
  expect(validateBranchNameInput('12345')).not.toBeNull();
});

test('undo window info and branch change descriptions behave honestly', () => {
  const now = Date.parse('2026-12-27T06:00:00.000Z');
  expect(
    getUndoWindowInfo(
      { undoUntil: '2027-01-03T06:00:00.000Z', undoneAt: null },
      now,
    ),
  ).toMatchObject({ state: 'open', daysLeft: 7, isUrgent: false, label: '7 days left of 7' });

  expect(
    getUndoWindowInfo(
      { undoUntil: '2026-12-29T05:00:00.000Z', undoneAt: null },
      now,
    ),
  ).toMatchObject({ state: 'open', daysLeft: 2, isUrgent: true, label: '2 days left of 7' });

  expect(
    getUndoWindowInfo(
      { undoUntil: '2026-12-26T00:00:00.000Z', undoneAt: null },
      now,
    ),
  ).toMatchObject({ state: 'closed', daysLeft: 0, label: '0 days left of 7' });

  expect(
    getUndoWindowInfo(
      { undoUntil: '2027-01-01T00:00:00.000Z', undoneAt: '2026-12-20T00:00:00.000Z' },
      now,
    ).state,
  ).toBe('undone');

  const privateChange: FamilyBranchChangeDto = {
    changeId: 'c-priv',
    kind: 'MOVE',
    branchNameNepali: 'धरान शाखा',
    branchNameEnglish: 'Dharan branch',
    otherBranchNameNepali: null,
    otherBranchNameEnglish: null,
    peopleCount: null,
    byNameNepali: null,
    byNameEnglish: 'Deepak Gurung',
    madeAt: '2026-12-15T00:00:00.000Z',
    undoUntil: '2026-12-22T00:00:00.000Z',
    undoneAt: null,
    canUndo: false,
  };
  expect(describeBranchChange(privateChange)).toEqual({
    title: 'Dharan branch updated',
    detail: 'Details private',
    isPrivate: true,
  });

  const splitChange: FamilyBranchChangeDto = {
    ...privateChange,
    changeId: 'c-split',
    kind: 'CREATE',
    branchNameEnglish: 'Pokhara branch',
    otherBranchNameEnglish: 'Kathmandu branch',
    peopleCount: 43,
  };
  expect(describeBranchChange(splitChange)).toEqual({
    title: 'Split Pokhara branch from Kathmandu branch',
    detail: '43 people moved into Pokhara branch',
    isPrivate: false,
  });
});
