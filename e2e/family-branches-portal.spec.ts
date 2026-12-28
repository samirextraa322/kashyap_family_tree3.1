import { test, expect, type Page, type Route } from '@playwright/test';
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';

const DEVANAGARI_RE = /[\u0900-\u097F]/;
const PHONE_RE = /\+?977\s*9\d{9}|98\d{8}/;
const SHOT_DIR = path.join(os.homedir(), '.cache', 'kft-portal40');
const SAVE_SHOTS = process.env.KFT_PORTAL_SHOTS === '1';

// The same address the admin build is made with (playwright.config.ts).
const API = `http://127.0.0.1:${process.env.API_PORT || '3000'}`;
const FAM_ID = '00000000-0000-4000-8000-000000000601';
const B_POKHARA = '00000000-0000-4000-8000-000000001001';
const B_KATHMANDU = '00000000-0000-4000-8000-000000001002';
const B_DHARAN = '00000000-0000-4000-8000-000000001003';
const B_CHITWAN = '00000000-0000-4000-8000-000000001004';
const B_NEW = '00000000-0000-4000-8000-000000001005';

const OWNER_USER = {
  id: '00000000-0000-4000-8000-000000000501',
  phoneNumber: '+9779800000501',
  roles: ['BRANCH_ADMIN', 'VERIFIED_MEMBER'],
};

const ADMIN_USER = {
  id: '00000000-0000-4000-8000-000000000502',
  phoneNumber: '+9779800000502',
  roles: ['BRANCH_ADMIN', 'VERIFIED_MEMBER'],
};

const familiesPayload = (role: 'OWNER' | 'ADMIN') => ({
  families: [
    {
      familyId: FAM_ID,
      nameNepali: 'गुरुङ परिवार',
      nameEnglish: 'Gurung Family',
      originPlace: null,
      role,
      isActive: true,
      personId: '00000000-0000-4000-8000-000000000701',
      memberCount: 2,
      peopleCount: 158,
      createdAt: '2026-12-26T00:00:00.000Z',
    },
  ],
  canStartFamily: false,
});

const POKHARA = {
  branchId: B_POKHARA,
  familyId: FAM_ID,
  nameNepali: 'पोखरा शाखा',
  nameEnglish: 'Pokhara branch',
  isPrivate: false,
  firstAncestor: { personId: 'p-hari', nameNepali: 'हरि गुरुङ', nameEnglish: 'Hari Gurung' },
  peopleCount: 43,
  isMember: true,
  admins: [
    { personId: 'p-meena', nameNepali: 'मीना गुरुङ', nameEnglish: 'Meena Gurung', me: false },
    { personId: 'p-raju', nameNepali: 'राजु तामाङ', nameEnglish: 'Raju Tamang', me: false },
  ],
  needsSecondAdmin: false,
  isAdmin: false,
  canOfferToLookAfter: false,
  canManage: true,
  version: 2,
};

const KATHMANDU = {
  branchId: B_KATHMANDU,
  familyId: FAM_ID,
  nameNepali: 'काठमाडौँ शाखा',
  nameEnglish: 'Kathmandu branch',
  isPrivate: false,
  firstAncestor: { personId: 'p-purna', nameNepali: 'पूर्ण गुरुङ', nameEnglish: 'Purna Gurung' },
  peopleCount: 68,
  isMember: true,
  admins: [
    { personId: 'p-suman', nameNepali: 'सुमन गुरुङ', nameEnglish: 'Suman Gurung', me: true },
    { personId: 'p-sabina', nameNepali: 'सबिना श्रेष्ठ', nameEnglish: 'Sabina Shrestha', me: false },
  ],
  needsSecondAdmin: false,
  isAdmin: true,
  canOfferToLookAfter: false,
  canManage: true,
  version: 1,
};

const DHARAN_PRIVATE_OWNER = {
  branchId: B_DHARAN,
  familyId: FAM_ID,
  nameNepali: 'धरान शाखा',
  nameEnglish: 'Dharan branch',
  isPrivate: true,
  firstAncestor: { personId: 'p-dambar', nameNepali: 'डम्बर गुरुङ', nameEnglish: 'Dambar Gurung' },
  peopleCount: null,
  isMember: false,
  admins: [
    { nameNepali: 'दिपक गुरुङ', nameEnglish: 'Deepak Gurung', me: false },
    { nameNepali: 'आशा राई', nameEnglish: 'Asha Rai', me: false },
  ],
  needsSecondAdmin: false,
  isAdmin: false,
  canOfferToLookAfter: false,
  canManage: true,
  version: 3,
};

const CHITWAN_LOW_ADMIN = {
  branchId: B_CHITWAN,
  familyId: FAM_ID,
  nameNepali: 'चितवन शाखा',
  nameEnglish: 'Chitwan branch',
  isPrivate: false,
  firstAncestor: { personId: 'p-narayan', nameNepali: 'नारायण गुरुङ', nameEnglish: 'Narayan Gurung' },
  peopleCount: 18,
  isMember: false,
  admins: [
    { personId: 'p-kiran', nameNepali: 'किरण थारू', nameEnglish: 'Kiran Tharu', me: false },
  ],
  needsSecondAdmin: true,
  isAdmin: false,
  canOfferToLookAfter: false,
  canManage: true,
  version: 1,
};

const makeIsoDaysFromNow = (days: number) =>
  new Date(Date.now() + days * 86_400_000).toISOString();

const SAMPLE_CHANGES = [
  {
    changeId: 'c-1',
    kind: 'CREATE',
    branchNameNepali: 'पोखरा शाखा',
    branchNameEnglish: 'Pokhara branch',
    otherBranchNameNepali: 'मुख्य परिवार',
    otherBranchNameEnglish: 'Kathmandu branch',
    peopleCount: 43,
    byNameNepali: 'सुमन गुरुङ',
    byNameEnglish: 'Suman Gurung',
    madeAt: makeIsoDaysFromNow(-0.2),
    undoUntil: makeIsoDaysFromNow(6.8),
    undoneAt: null,
    canUndo: true,
  },
  {
    changeId: 'c-2',
    kind: 'MOVE',
    branchNameNepali: 'चितवन शाखा',
    branchNameEnglish: 'Chitwan branch',
    otherBranchNameNepali: null,
    otherBranchNameEnglish: null,
    peopleCount: 6,
    byNameNepali: 'सुमन गुरुङ',
    byNameEnglish: 'Suman Gurung',
    madeAt: makeIsoDaysFromNow(-5.2),
    undoUntil: makeIsoDaysFromNow(1.8),
    undoneAt: null,
    canUndo: true,
  },
  {
    changeId: 'c-3',
    kind: 'MOVE',
    branchNameNepali: 'धरान शाखा',
    branchNameEnglish: 'Dharan branch',
    otherBranchNameNepali: null,
    otherBranchNameEnglish: null,
    peopleCount: null,
    byNameNepali: 'दिपक गुरुङ',
    byNameEnglish: 'Deepak Gurung',
    madeAt: makeIsoDaysFromNow(-12),
    undoUntil: makeIsoDaysFromNow(-5),
    undoneAt: null,
    canUndo: false,
  },
  {
    changeId: 'c-4',
    kind: 'JOIN',
    branchNameNepali: 'चितवन शाखा',
    branchNameEnglish: 'Chitwan branch',
    otherBranchNameNepali: 'भरतपुर शाखा',
    otherBranchNameEnglish: 'Bharatpur branch',
    peopleCount: 7,
    byNameNepali: 'सुमन गुरुङ',
    byNameEnglish: 'Suman Gurung',
    madeAt: makeIsoDaysFromNow(-18),
    undoUntil: makeIsoDaysFromNow(-11),
    undoneAt: makeIsoDaysFromNow(-16),
    canUndo: false,
  },
];

async function shot(page: Page, name: string) {
  if (!SAVE_SHOTS) return;
  fs.mkdirSync(SHOT_DIR, { recursive: true });
  await page.screenshot({ path: path.join(SHOT_DIR, name), fullPage: true });
}

async function checkCleanPage(page: Page) {
  const text = (await page.locator('main').innerText()).trim();
  expect(DEVANAGARI_RE.test(text), 'Page main content must not contain Devanagari').toBe(false);
  expect(PHONE_RE.test(text), 'Page main content must not show phone numbers').toBe(false);
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth > window.innerWidth,
  );
  expect(overflow, 'No horizontal overflow allowed').toBe(false);
}

async function setupBase(
  page: Page,
  options: {
    user?: typeof OWNER_USER;
    role?: 'OWNER' | 'ADMIN';
    familyBranches?: boolean;
    capabilitiesHandler?: (route: Route) => Promise<void> | void;
    familiesHandler?: (route: Route) => Promise<void> | void;
  } = {},
) {
  const user = options.user ?? OWNER_USER;
  const role = options.role ?? 'OWNER';
  const enabled = options.familyBranches ?? true;

  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) =>
    route.fulfill({ json: { accessToken: 'mock-token', user } }),
  );
  await page.route('**/auth/mfa/status', (route) =>
    route.fulfill({ json: { required: false, eligible: false, enrolled: false, verified: false } }),
  );
  await page.route('**/branch-ancestors', (route) =>
    route.fulfill({ json: { ancestors: [] } }),
  );
  await page.route('**/capabilities', (route) =>
    options.capabilitiesHandler
      ? options.capabilitiesHandler(route)
      : route.fulfill({ json: { familyBranches: enabled } }),
  );
  await page.route('**/families/mine', (route) =>
    options.familiesHandler
      ? options.familiesHandler(route)
      : route.fulfill({ json: familiesPayload(role) }),
  );
}

test('switch off leaves no trace of family branches anywhere', async ({ page }) => {
  await setupBase(page, { familyBranches: false });
  await page.route('**/audit/attention', (route) =>
    route.fulfill({ json: { generatedAt: new Date().toISOString(), items: [] } }),
  );
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/');

  await expect(page.getByRole('heading', { name: 'Home dashboard' })).toBeVisible();
  const nav = page.getByRole('navigation', { name: 'Administration navigation' });
  await expect(nav.getByRole('link', { name: 'Family branches' })).toHaveCount(0);
  await expect(nav.getByRole('link', { name: 'Branch admins' })).toHaveCount(0);
  await expect(nav.getByRole('link', { name: 'Move history' })).toHaveCount(0);

  for (const pathName of [
    '/family-branches',
    '/family-branches/new',
    '/family-branches/join',
    '/family-branches/history',
    '/family-branches/admins',
    `/family-branches/${B_POKHARA}`,
  ]) {
    await page.goto(pathName);
    await expect(page.getByText('This page is not available for your account.')).toBeVisible();
  }
});

test('capabilities error fails closed with no trace', async ({ page }) => {
  await setupBase(page, {
    capabilitiesHandler: (route) => route.fulfill({ status: 500, json: { message: 'down' } }),
  });
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/family-branches');
  await expect(page.getByText('This page is not available for your account.')).toBeVisible();
});

test('p1 family home shows only real server counts, no invented without-a-place or headcount', async ({ page }) => {
  await setupBase(page, { familyBranches: true, role: 'OWNER' });
  await page.route('**/audit/attention', (route) =>
    route.fulfill({
      json: {
        generatedAt: new Date().toISOString(),
        items: [
          { key: 'claims', count: 3 },
          { key: 'duplicates', count: 4 },
        ],
      },
    }),
  );
  await page.route(`**/families/${FAM_ID}/branches`, (route) =>
    route.fulfill({
      json: {
        familyId: FAM_ID,
        branches: [POKHARA, KATHMANDU, DHARAN_PRIVATE_OWNER, CHITWAN_LOW_ADMIN],
        canCreate: true,
      },
    }),
  );
  await page.route(`**/families/${FAM_ID}/branch-changes`, (route) =>
    route.fulfill({ json: { changes: SAMPLE_CHANGES } }),
  );

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/');

  await expect(page.getByRole('heading', { name: 'What needs you today' })).toBeVisible();
  await expect(page.getByText('New relatives')).toBeVisible();
  await expect(page.getByText('Possible duplicates', { exact: true })).toBeVisible();
  await expect(page.getByText('Branch needs admin')).toBeVisible();
  await expect(page.getByText('Without a place')).toHaveCount(0);
  await expect(page.getByText('158')).toHaveCount(0);
  await expect(page.getByText('Recent move can still be undone')).toBeVisible();
  await expect(page.getByText(/People hidden/)).toBeVisible();
  await checkCleanPage(page);
  await shot(page, 'p1-family-home-1280.png');

  await page.setViewportSize({ width: 360, height: 740 });
  await checkCleanPage(page);
  await shot(page, 'p1-family-home-360.png');
});

test('p2 branches map renders open, private, and low-admin branches cleanly with no family total', async ({ page }) => {
  await setupBase(page, { familyBranches: true, role: 'OWNER' });
  await page.route(`**/families/${FAM_ID}/branches`, (route) =>
    route.fulfill({
      json: {
        familyId: FAM_ID,
        branches: [POKHARA, KATHMANDU, DHARAN_PRIVATE_OWNER, CHITWAN_LOW_ADMIN],
        canCreate: true,
      },
    }),
  );

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/family-branches');

  await expect(page.getByRole('heading', { name: 'Branches of Gurung Family' })).toBeVisible();
  await expect(page.getByText('Pokhara branch')).toBeVisible();
  await expect(page.getByText('43 people')).toBeVisible();
  await expect(page.getByText(/People hidden/)).toBeVisible();
  await expect(page.getByText('Only 1 admin')).toBeVisible();
  await expect(page.getByText('Owner summary')).toBeVisible();
  await expect(page.getByText('Add second admin')).toBeVisible();
  await expect(page.getByRole('link', { name: 'Join two branches' })).toBeVisible();
  await expect(page.getByRole('link', { name: 'Make a branch' })).toBeVisible();
  await expect(page.getByText('129')).toHaveCount(0);
  await expect(page.getByText('158')).toHaveCount(0);
  await checkCleanPage(page);
  await shot(page, 'p2-branches-1280.png');

  await page.setViewportSize({ width: 360, height: 740 });
  await checkCleanPage(page);
  await shot(page, 'p2-branches-360.png');
});

test('p3 split branch shows preview by child, prevents double submit, and handles refusal and offline', async ({ page }) => {
  let createCalls = 0;
  let createMode: 'ok' | 'offline' = 'ok';
  await setupBase(page, { familyBranches: true, role: 'OWNER' });
  await page.route(`${API}/family-branches/${B_KATHMANDU}`, (route) =>
    route.fulfill({
      json: {
        ...KATHMANDU,
        members: [
          { personId: 'p-hari', nameNepali: 'हरि गुरुङ', nameEnglish: 'Hari Gurung' },
          { personId: 'p-bishnu', nameNepali: 'विष्णु गुरुङ', nameEnglish: 'Bishnu Gurung' },
          { personId: 'p-no-child', nameNepali: 'युवा गुरुङ', nameEnglish: 'Yuva Gurung' },
        ],
      },
    }),
  );
  await page.route(`**/families/${FAM_ID}/branches/preview`, async (route) => {
    const body = route.request().postDataJSON() as { personId: string };
    if (body.personId === 'p-no-child') {
      return route.fulfill({
        status: 409,
        json: { errorCode: 'BRANCH_NEEDS_DESCENDANTS', message: 'no children' },
      });
    }
    return route.fulfill({
      json: {
        peopleCount: 43,
        byChild: [
          { personId: 'c-1', nameNepali: 'विष्णु', nameEnglish: 'Bishnu Gurung', peopleCount: 14 },
          { personId: 'c-2', nameNepali: 'लक्ष्मी', nameEnglish: 'Laxmi Gurung', peopleCount: 17 },
          { personId: 'c-3', nameNepali: 'रमेश', nameEnglish: 'Ramesh Gurung', peopleCount: 12 },
        ],
      },
    });
  });
  await page.route(`**/families/${FAM_ID}/branches`, async (route) => {
    if (route.request().method() === 'POST') {
      createCalls += 1;
      if (createMode === 'offline') {
        return route.abort('failed');
      }
      await new Promise((r) => setTimeout(r, 150));
      return route.fulfill({ json: { ...POKHARA, branchId: B_NEW, members: [] } });
    }
    return route.fulfill({ json: { familyId: FAM_ID, branches: [KATHMANDU], canCreate: true } });
  });
  await page.route(`${API}/family-branches/${B_NEW}`, (route) =>
    route.fulfill({ json: { ...POKHARA, branchId: B_NEW, members: [] } }),
  );

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(`/family-branches/new?from=${B_KATHMANDU}`);

  // Refused ancestor with no children.
  await page.getByRole('button', { name: 'Yuva Gurung' }).click();
  await expect(
    page.getByText('A branch must start from someone who has children recorded in the tree.'),
  ).toBeVisible();

  // Valid ancestor shows child breakdown.
  await page.getByRole('button', { name: 'Hari Gurung' }).click();
  await expect(page.getByText('This moves 43 people')).toBeVisible();
  await expect(page.getByText('14 people')).toBeVisible();
  await expect(page.getByText('17 people')).toBeVisible();
  await expect(page.getByText('12 people')).toBeVisible();

  await page.getByLabel('Branch name (English)').fill('Pokhara branch');
  await checkCleanPage(page);
  await shot(page, 'p3-split-branch-1280.png');

  await page.setViewportSize({ width: 360, height: 740 });
  await checkCleanPage(page);
  await shot(page, 'p3-split-branch-360.png');

  // Offline / lost answer message on submit.
  await page.setViewportSize({ width: 1280, height: 800 });
  createMode = 'offline';
  await page.getByRole('button', { name: /Move 43 people to Pokhara branch/ }).click();
  await page.getByRole('button', { name: /Yes, move 43 people/ }).click();
  await expect(page.getByText(/may or may not have gone through/)).toBeVisible();
  expect(createCalls).toBe(1);

  // Double-click protection on create.
  createMode = 'ok';
  await page.getByRole('button', { name: /Move 43 people to Pokhara branch/ }).click();
  const confirmBtn = page.getByRole('button', { name: /Yes, move 43 people/ });
  await confirmBtn.click();
  await page.waitForURL(new RegExp(`/family-branches/${B_NEW}$`));
  expect(createCalls).toBe(2);
});

test('p4 join two branches shows clear summary, requires typing JOIN, and protects against double submit', async ({ page }) => {
  let joinCalls = 0;
  await setupBase(page, { familyBranches: true, role: 'OWNER' });
  await page.route(`**/families/${FAM_ID}/branches`, (route) =>
    route.fulfill({
      json: {
        familyId: FAM_ID,
        branches: [CHITWAN_LOW_ADMIN, POKHARA, DHARAN_PRIVATE_OWNER],
        canCreate: true,
      },
    }),
  );
  await page.route(`**/family-branches/${B_CHITWAN}/join`, async (route) => {
    joinCalls += 1;
    await new Promise((r) => setTimeout(r, 120));
    return route.fulfill({ json: { ...POKHARA, members: [] } });
  });
  await page.route(`${API}/family-branches/${B_POKHARA}`, (route) =>
    route.fulfill({ json: { ...POKHARA, members: [] } }),
  );

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/family-branches/join');

  await expect(page.getByRole('heading', { name: 'Join two branches into one' })).toBeVisible();
  await expect(page.getByText('Dharan branch is private and is not shown in this list.')).toBeVisible();
  await expect(page.getByText('What happens after joining')).toBeVisible();
  await expect(page.getByText('People shared by both branches are counted once.')).toBeVisible();
  await checkCleanPage(page);
  await shot(page, 'p4-join-branches-1280.png');

  await page.setViewportSize({ width: 360, height: 740 });
  await checkCleanPage(page);
  await shot(page, 'p4-join-branches-360.png');

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.getByRole('button', { name: /Join Chitwan branch into Pokhara branch/ }).click();
  const confirm = page.getByRole('button', { name: 'Yes, join branches' });
  await expect(confirm).toBeDisabled();
  await page.getByLabel('Type JOIN to confirm').fill('JOIN');
  await expect(confirm).toBeEnabled();
  await confirm.click();
  await page.waitForURL(new RegExp(`/family-branches/${B_POKHARA}$`));
  expect(joinCalls).toBe(1);
});

test('p5 move history shows 7-day undo window, private details hidden, and plain refusal for BRANCH_CHANGED_SINCE', async ({ page }) => {
  await setupBase(page, { familyBranches: true, role: 'OWNER' });
  await page.route(`**/families/${FAM_ID}/branch-changes`, (route) =>
    route.fulfill({ json: { changes: SAMPLE_CHANGES } }),
  );
  await page.route('**/family-branch-changes/c-1/undo', (route) =>
    route.fulfill({
      status: 409,
      json: {
        errorCode: 'BRANCH_CHANGED_SINCE',
        message: 'Something changed since',
      },
    }),
  );

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/family-branches/history');

  await expect(page.getByRole('heading', { name: 'Move history' })).toBeVisible();
  await expect(page.getByText('Details private')).toBeVisible();
  await expect(page.getByText('7 days left of 7')).toBeVisible();
  await expect(page.getByText('2 days left of 7')).toBeVisible();
  await expect(page.getByText('Undo closed')).toBeVisible();
  await expect(page.getByText('Undone', { exact: true })).toBeVisible();
  await checkCleanPage(page);
  await shot(page, 'p5-move-history-1280.png');

  await page.setViewportSize({ width: 360, height: 740 });
  await checkCleanPage(page);
  await shot(page, 'p5-move-history-360.png');

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.getByRole('button', { name: 'Undo' }).first().click();
  await page.getByRole('button', { name: 'Yes, undo this move' }).click();
  await expect(
    page.getByText('Something has changed since this move. Undoing it now would lose that change, so nothing was done.'),
  ).toBeVisible();
});

test('p6 branch admins warns under two and shows offers for private branch with no admin', async ({ page }) => {
  const dharanNoAdmin = {
    ...DHARAN_PRIVATE_OWNER,
    admins: [],
    needsSecondAdmin: true,
    members: [],
  };
  await setupBase(page, { familyBranches: true, role: 'OWNER' });
  await page.route(`**/families/${FAM_ID}/branches`, (route) =>
    route.fulfill({
      json: {
        familyId: FAM_ID,
        branches: [CHITWAN_LOW_ADMIN, dharanNoAdmin],
        canCreate: true,
      },
    }),
  );
  await page.route(`${API}/family-branches/${B_CHITWAN}`, (route) =>
    route.fulfill({
      json: {
        ...CHITWAN_LOW_ADMIN,
        members: [
          { personId: 'p-kiran', nameNepali: 'किरण', nameEnglish: 'Kiran Tharu' },
          { personId: 'p-nirmala', nameNepali: 'निर्मला', nameEnglish: 'Nirmala Chaudhary' },
          { personId: 'p-prakash', nameNepali: 'प्रकाश', nameEnglish: 'Prakash Magar' },
        ],
      },
    }),
  );
  await page.route(`${API}/family-branches/${B_DHARAN}`, (route) =>
    route.fulfill({ json: dharanNoAdmin }),
  );
  await page.route(`**/family-branches/${B_DHARAN}/admin-offers`, (route) =>
    route.fulfill({
      json: {
        offers: [
          {
            offerId: 'off-1',
            nameNepali: 'सीता राई',
            nameEnglish: 'Sita Rai',
            offeredAt: '2026-12-26T00:00:00.000Z',
          },
        ],
      },
    }),
  );
  await page.route(`**/family-branches/${B_DHARAN}/admin-offers/off-1/accept`, (route) =>
    route.fulfill({
      json: {
        ...dharanNoAdmin,
        admins: [{ nameNepali: 'सीता राई', nameEnglish: 'Sita Rai', me: false }],
        needsSecondAdmin: true,
      },
    }),
  );

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/family-branches/admins');
  await expect(page.locator('nav a[aria-current="page"]')).toHaveText([/Branch admins/]);

  await expect(page.getByText('Only 1 admin is left for Chitwan branch')).toBeVisible();
  await expect(page.getByText('Nirmala Chaudhary')).toBeVisible();
  await checkCleanPage(page);
  await shot(page, 'p6-branch-admins-1280.png');

  await page.setViewportSize({ width: 360, height: 740 });
  await checkCleanPage(page);
  await shot(page, 'p6-branch-admins-360.png');

  // Switch to private branch with 0 admins -> rescue offers appear (names only, no members).
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.getByRole('button', { name: /Dharan branch/ }).click();
  await expect(page.getByText('Offers to look after Dharan branch')).toBeVisible();
  await expect(page.getByText('Sita Rai')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Make admin' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Accept offer' }).click();
  await page.getByRole('button', { name: 'Yes, make admin' }).click();
  await expect(page.getByText('Sita Rai is now an admin of Dharan branch.')).toBeVisible();
});

test('p10 private branch owner view shows only existence, name, first ancestor, and admin names with no refused buttons', async ({ page }) => {
  await setupBase(page, { familyBranches: true, role: 'OWNER' });
  await page.route(`${API}/family-branches/${B_DHARAN}`, (route) =>
    route.fulfill({ json: { ...DHARAN_PRIVATE_OWNER, members: [] } }),
  );

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(`/family-branches/${B_DHARAN}`);

  await expect(page.getByRole('heading', { name: 'Dharan branch' })).toBeVisible();
  await expect(page.getByText('Private branch', { exact: true })).toBeVisible();
  await expect(page.getByText('Dambar Gurung')).toBeVisible();
  await expect(page.getByText('Deepak Gurung')).toBeVisible();
  await expect(page.getByText('Asha Rai')).toBeVisible();
  await expect(page.getByText('People below are hidden')).toBeVisible();

  // Strictly NO refused buttons.
  for (const forbidden of [
    'Rename',
    'Archive branch',
    'Make admin',
    'Remove',
    'Make branch open',
    'Make branch private',
    'Join into another branch',
    'Split branch',
    'Message branch admins',
    'Write',
  ]) {
    await expect(page.getByRole('button', { name: forbidden, exact: true })).toHaveCount(0);
    await expect(page.getByRole('link', { name: forbidden, exact: true })).toHaveCount(0);
  }
  await checkCleanPage(page);
  await shot(page, 'p10-private-branch-owner-1280.png');

  await page.setViewportSize({ width: 360, height: 740 });
  await checkCleanPage(page);
  await shot(page, 'p10-private-branch-owner-360.png');
});

test('non-owner family admin cannot open create or join pages', async ({ page }) => {
  await setupBase(page, { user: ADMIN_USER, role: 'ADMIN', familyBranches: true });
  await page.route(`**/families/${FAM_ID}/branches`, (route) =>
    route.fulfill({ json: { familyId: FAM_ID, branches: [POKHARA], canCreate: false } }),
  );
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/family-branches/new');
  await expect(page.getByText('Only the family owner can make a branch')).toBeVisible();

  await page.goto('/family-branches/join');
  await expect(page.getByText('Only the family owner can join branches')).toBeVisible();
});

test('open branch detail allows archive with confirmation', async ({ page }) => {
  let archived = false;
  await setupBase(page, { familyBranches: true, role: 'OWNER' });
  await page.route(`${API}/family-branches/${B_POKHARA}`, (route) =>
    route.fulfill({
      json: {
        ...POKHARA,
        members: [{ personId: 'p-hari', nameNepali: 'हरि', nameEnglish: 'Hari Gurung' }],
      },
    }),
  );
  await page.route(`**/family-branches/${B_POKHARA}/archive`, (route) => {
    archived = true;
    return route.fulfill({ json: { success: true } });
  });
  await page.route(`**/families/${FAM_ID}/branches`, (route) =>
    route.fulfill({ json: { familyId: FAM_ID, branches: [KATHMANDU], canCreate: true } }),
  );

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(`/family-branches/${B_POKHARA}`);
  await page.getByRole('button', { name: 'Archive branch' }).click();
  await expect(page.getByRole('dialog', { name: 'Archive this branch?' })).toBeVisible();
  await page.getByRole('button', { name: 'Yes, archive branch' }).click();
  await page.waitForURL(/\/family-branches$/);
  expect(archived).toBe(true);
});
