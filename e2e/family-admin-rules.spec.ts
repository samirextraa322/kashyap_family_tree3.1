import { test, expect } from '@playwright/test';
import { Role } from '@kashyap/contracts';
import {
  branchDisplayLabel,
  canArchivePeople,
  canModerateChatReports,
  canViewClaimDisputes,
  familyAdminRoleLabel,
  isFamilyBranchCode,
  isFamilyOnlyAdmin,
  isFamilyRestricted,
  needsFamilyLookup,
  pickFamilyAdmin,
  visibleBranchCode,
  type FamilyAccess,
} from '../apps/admin/src/lib/family-admin';
import { isFamilyRestrictedRoute, mayOpen } from '../apps/admin/src/lib/nav-roles';

const ALL_SIDEBAR_HREFS = [
  '/',
  '/people',
  '/members',
  '/not-joined',
  '/missing-details',
  '/tree',
  '/invitations',
  '/claims',
  '/change-requests',
  '/duplicates',
  '/marriages',
  '/gotra',
  '/removal-requests',
  '/branches',
  '/imports',
  '/lookup',
  '/community',
  '/chat',
  '/reports',
  '/broadcasts',
  '/calendar',
  '/cultural',
  '/map',
  '/follows',
  '/audit',
  '/media-operations',
  '/policies',
  '/notifications',
  '/profile',
  '/mfa?setup=1',
  '/devices',
  '/settings',
];

const HIDDEN_FOR_FAMILY_ADMIN = [
  '/branches',
  '/gotra',
  '/imports',
  '/cultural',
  '/mfa?setup=1',
  '/lookup',
  '/follows',
];

const ownerAccess: FamilyAccess = {
  status: 'ready',
  family: { familyId: 'fam-1', name: 'Gurung Family', role: 'OWNER' },
};
const adminAccess: FamilyAccess = {
  status: 'ready',
  family: { familyId: 'fam-1', name: 'Gurung Family', role: 'ADMIN' },
};
const noFamilyAccess: FamilyAccess = { status: 'ready', family: null };
const loadingAccess: FamilyAccess = { status: 'loading', family: null };
const errorAccess: FamilyAccess = { status: 'error', family: null };
const idleAccess: FamilyAccess = { status: 'idle', family: null };

test('pickFamilyAdmin parses OWNER and ADMIN, prefers active, and rejects malformed payloads', () => {
  expect(pickFamilyAdmin({ families: [], canStartFamily: true })).toBeNull();
  expect(
    pickFamilyAdmin({
      families: [{ familyId: 'f1', nameEnglish: 'Gurung Family', nameNepali: null, role: 'MEMBER', isActive: true }],
      canStartFamily: false,
    }),
  ).toBeNull();
  expect(
    pickFamilyAdmin({
      families: [
        { familyId: 'f1', nameEnglish: 'First Family', nameNepali: null, role: 'ADMIN', isActive: false },
        { familyId: 'f2', nameEnglish: 'Gurung Family', nameNepali: 'गुरुङ परिवार', role: 'OWNER', isActive: true },
      ],
      canStartFamily: false,
    }),
  ).toEqual({ familyId: 'f2', name: 'Gurung Family', role: 'OWNER' });
  expect(
    pickFamilyAdmin({
      families: [{ familyId: 'f3', nameEnglish: '', nameNepali: 'गुरुङ परिवार', role: 'ADMIN', isActive: true }],
      canStartFamily: false,
    }),
  ).toEqual({ familyId: 'f3', name: 'गुरुङ परिवार', role: 'ADMIN' });

  // Malformed answers must throw so auth context fails closed.
  expect(() => pickFamilyAdmin([])).toThrow();
  expect(() => pickFamilyAdmin(null)).toThrow();
  expect(() => pickFamilyAdmin({})).toThrow();
});

test('needsFamilyLookup skips global roles and checks everyone else', () => {
  expect(needsFamilyLookup([Role.SUPER_ADMIN])).toBe(false);
  expect(needsFamilyLookup([Role.SUPER_ADMIN, Role.BRANCH_ADMIN])).toBe(false);
  expect(needsFamilyLookup([Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN])).toBe(false);
  expect(needsFamilyLookup([Role.CULTURAL_HISTORIAN, Role.BRANCH_ADMIN])).toBe(true);
  expect(needsFamilyLookup([Role.BRANCH_ADMIN])).toBe(true);
  expect(needsFamilyLookup([Role.BRANCH_VERIFIER])).toBe(true);
  expect(needsFamilyLookup([])).toBe(false);
});

test('family-only admin hides the 7 pages while keeping direct story links open', () => {
  const roles = [Role.BRANCH_ADMIN];
  for (const href of HIDDEN_FOR_FAMILY_ADMIN) {
    expect(mayOpen(href, roles, ownerAccess), `owner should not open ${href}`).toBe(false);
    expect(mayOpen(href, roles, adminAccess), `admin should not open ${href}`).toBe(false);
    expect(isFamilyRestrictedRoute(href.split('?')[0], roles, ownerAccess)).toBe(true);
  }
  expect(isFamilyRestrictedRoute('/cultural/rule-proposals', roles, ownerAccess)).toBe(true);
  // Direct link to one assigned story stays open.
  expect(mayOpen('/cultural/story-123', roles, ownerAccess)).toBe(true);
  expect(isFamilyRestrictedRoute('/cultural/story-123', roles, ownerAccess)).toBe(false);

  // Allowed core pages stay open.
  for (const href of ['/', '/people', '/not-joined', '/missing-details', '/tree', '/claims', '/change-requests', '/duplicates', '/marriages', '/community', '/chat', '/reports', '/broadcasts', '/calendar', '/map', '/policies', '/notifications', '/profile', '/devices']) {
    expect(mayOpen(href, roles, ownerAccess), `owner should open ${href}`).toBe(true);
  }
});

test('loading or error fails closed for forbidden items and never grants dispute/report moderation', () => {
  const roles = [Role.BRANCH_ADMIN];
  for (const state of [loadingAccess, errorAccess]) {
    expect(isFamilyRestricted(roles, state)).toBe(true);
    expect(isFamilyOnlyAdmin(roles, state)).toBe(false);
    expect(canViewClaimDisputes(roles, state)).toBe(false);
    expect(canModerateChatReports(roles, state)).toBe(false);
    for (const href of HIDDEN_FOR_FAMILY_ADMIN) {
      expect(mayOpen(href, roles, state)).toBe(false);
    }
  }
});

test('old Branch Admins, Verifiers, Super Admin, Central Admin, and Cultural Historian see exactly what they see today', () => {
  const cases: Array<{ name: string; roles: string[]; access: FamilyAccess }> = [
    { name: 'old BRANCH_ADMIN (empty families)', roles: [Role.BRANCH_ADMIN], access: noFamilyAccess },
    {
      name: 'old BRANCH_ADMIN (MEMBER only)',
      roles: [Role.BRANCH_ADMIN],
      access: { status: 'ready', family: null },
    },
    { name: 'BRANCH_VERIFIER (empty families)', roles: [Role.BRANCH_VERIFIER], access: noFamilyAccess },
    { name: 'SUPER_ADMIN even with OWNER', roles: [Role.SUPER_ADMIN, Role.BRANCH_ADMIN], access: ownerAccess },
    { name: 'SUPER_ADMIN while error', roles: [Role.SUPER_ADMIN], access: errorAccess },
    { name: 'CENTRAL_ADMIN even with ADMIN', roles: [Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN], access: adminAccess },
    { name: 'CULTURAL_HISTORIAN only', roles: [Role.CULTURAL_HISTORIAN], access: idleAccess },
  ];

  for (const { name, roles, access } of cases) {
    const today = ALL_SIDEBAR_HREFS.filter((href) => mayOpen(href, roles));
    const after = ALL_SIDEBAR_HREFS.filter((href) => mayOpen(href, roles, access));
    expect(after, `${name} menu changed`).toEqual(today);
    expect(isFamilyOnlyAdmin(roles, access), `${name} must not be family-only`).toBe(false);
    expect(isFamilyRestricted(roles, access), `${name} must not be restricted`).toBe(false);
  }
});

test('somebody who also has a task in the app keeps every page and gets the tools of the own family', () => {
  const both = pickFamilyAdmin({
    families: [{ familyId: 'f2', nameEnglish: 'Gurung Family', nameNepali: null, role: 'OWNER', isActive: true }],
    canStartFamily: false,
    hasAppRole: true,
  });
  const cases: Array<[string[], FamilyAccess]> = [
    [[Role.BRANCH_ADMIN], { status: 'ready', family: both }],
    [[Role.BRANCH_VERIFIER, Role.BRANCH_ADMIN], { status: 'ready', family: both }],
    [[Role.CULTURAL_HISTORIAN, Role.BRANCH_ADMIN], ownerAccess],
  ];
  for (const [roles, access] of cases) {
    expect(ALL_SIDEBAR_HREFS.filter((href) => mayOpen(href, roles, access))).toEqual(ALL_SIDEBAR_HREFS.filter((href) => mayOpen(href, roles)));
    expect(canViewClaimDisputes(roles, access)).toBe(true);
    expect(canModerateChatReports(roles, access)).toBe(true);
  }
  // A Culture editor's own pages do not wait for the answer about families.
  expect(isFamilyRestricted([Role.CULTURAL_HISTORIAN], loadingAccess)).toBe(false);
  expect(canViewClaimDisputes([Role.CULTURAL_HISTORIAN], errorAccess)).toBe(false);
});

test('claim disputes, chat reports, and archive buttons match server guards', () => {
  expect(canViewClaimDisputes([Role.SUPER_ADMIN], idleAccess)).toBe(true);
  expect(canViewClaimDisputes([Role.BRANCH_ADMIN], ownerAccess)).toBe(true);
  expect(canViewClaimDisputes([Role.BRANCH_ADMIN], adminAccess)).toBe(true);
  expect(canViewClaimDisputes([Role.BRANCH_ADMIN], noFamilyAccess)).toBe(false);
  expect(canViewClaimDisputes([Role.BRANCH_VERIFIER], noFamilyAccess)).toBe(false);

  expect(canModerateChatReports([Role.SUPER_ADMIN], idleAccess)).toBe(true);
  expect(canModerateChatReports([Role.CENTRAL_ADMIN], idleAccess)).toBe(true);
  expect(canModerateChatReports([Role.COMMUNITY_MODERATOR], idleAccess)).toBe(true);
  expect(canModerateChatReports([Role.BRANCH_ADMIN], ownerAccess)).toBe(true);
  expect(canModerateChatReports([Role.BRANCH_ADMIN], adminAccess)).toBe(true);
  expect(canModerateChatReports([Role.BRANCH_ADMIN], noFamilyAccess)).toBe(false);

  expect(canArchivePeople([Role.SUPER_ADMIN])).toBe(true);
  expect(canArchivePeople([Role.CENTRAL_ADMIN])).toBe(true);
  expect(canArchivePeople([Role.BRANCH_ADMIN])).toBe(false);
  expect(canArchivePeople([Role.BRANCH_VERIFIER])).toBe(false);
});

test('role labels and raw FAM- code hiding behave correctly', () => {
  expect(familyAdminRoleLabel(ownerAccess.family)).toBe('Family owner');
  expect(familyAdminRoleLabel(adminAccess.family)).toBe('Family admin');
  expect(familyAdminRoleLabel(null)).toBeNull();

  expect(isFamilyBranchCode('FAM-0123456789abcdef')).toBe(true);
  expect(isFamilyBranchCode('fam-a1b2c3')).toBe(true);
  expect(isFamilyBranchCode('KASKI')).toBe(false);
  expect(isFamilyBranchCode('FAM-BRANCH')).toBe(false);

  expect(visibleBranchCode('FAM-0123456789abcdef')).toBeNull();
  expect(visibleBranchCode('KASKI')).toBe('KASKI');

  expect(branchDisplayLabel({ nameEnglish: 'Gurung Family', code: 'FAM-0123456789abcdef' })).toBe('Gurung Family');
  expect(branchDisplayLabel({ nameEnglish: '', code: 'FAM-0123456789abcdef' }, 'Family branch', true)).toBe('Family branch');
  expect(branchDisplayLabel({ nameEnglish: '', nameNepali: 'कास्की शाखा', code: 'KASKI' }, 'Family branch', true)).toBe('KASKI');
  expect(branchDisplayLabel({ nameEnglish: '', nameNepali: 'गुरुङ परिवार', code: 'FAM-abcd' })).toBe('गुरुङ परिवार');
});
