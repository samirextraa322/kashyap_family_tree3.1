import { test, expect, type Page } from '@playwright/test';

const OWNER_USER = {
  id: '00000000-0000-4000-8000-000000000501',
  phoneNumber: '+9779800000501',
  roles: ['BRANCH_ADMIN', 'VERIFIED_MEMBER'],
};

const FAMILY_ADMIN_USER = {
  id: '00000000-0000-4000-8000-000000000502',
  phoneNumber: '+9779800000502',
  roles: ['BRANCH_ADMIN', 'VERIFIED_MEMBER'],
};

const FAM_RESPONSE = (role: 'OWNER' | 'ADMIN') => ({
  families: [
    {
      familyId: '00000000-0000-4000-8000-000000000601',
      nameNepali: 'गुरुङ परिवार',
      nameEnglish: 'Gurung Family',
      originPlace: null,
      role,
      isActive: true,
      personId: '00000000-0000-4000-8000-000000000701',
      memberCount: 2,
      peopleCount: 9,
      createdAt: '2026-12-26T00:00:00.000Z',
    },
  ],
  canStartFamily: false,
});

async function setupMock(
  page: Page,
  user: typeof OWNER_USER,
  familiesHandler: (route: import('@playwright/test').Route) => Promise<void> | void,
) {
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
  await page.route('**/families/mine', familiesHandler);
}

test('login subtitle says Admin portal', async ({ page }) => {
  await page.goto('/login');
  await expect(page.getByText('Admin portal', { exact: true })).toBeVisible();
  await expect(page.getByText('Central Administration Portal')).toHaveCount(0);
});

test('family owner sees family header label, short menu, Open people button, no FAM- code, and phone summary cards at 360px', async ({ page }) => {
  await setupMock(page, OWNER_USER, (route) => route.fulfill({ json: FAM_RESPONSE('OWNER') }));
  await page.route('**/audit/dashboard', (route) => route.fulfill({ json: { persons: 9 } }));
  await page.route('**/audit/attention', (route) =>
    route.fulfill({
      json: {
        generatedAt: '2026-12-27T00:00:00.000Z',
        items: [
          { key: 'claims', count: 2 },
          { key: 'disputes', count: 1 },
          { key: 'messages', count: 1 },
        ],
      },
    }),
  );
  await page.route('**/genealogy/branches', (route) =>
    route.fulfill({
      json: [
        {
          id: 'b-fam',
          nameEnglish: 'Gurung Family',
          nameNepali: 'गुरुङ परिवार',
          code: 'FAM-0123456789abcdef',
        },
      ],
    }),
  );

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/');

  await expect(page.locator('header')).toContainText('Gurung Family · Family owner');
  await expect(page.locator('header')).not.toContainText('Branch Admin');
  await expect(page.getByRole('link', { name: 'Open people' })).toHaveAttribute('href', '/people');
  await expect(page.getByRole('link', { name: 'View all branches' })).toHaveCount(0);
  await expect(page.locator('body')).not.toContainText('FAM-0123456789abcdef');

  const nav = page.getByRole('navigation', { name: 'Administration navigation' });
  for (const hidden of ['Branches', 'Gotra to check', 'Imports', 'Culture stories', 'Security', 'ID lookup', 'Following']) {
    await expect(nav.getByRole('link', { name: hidden, exact: true })).toHaveCount(0);
  }
  for (const visible of ['Dashboard', 'People', 'Claims', 'Messages', 'Profile']) {
    await expect(nav.getByRole('link', { name: new RegExp(`^${visible}`) })).toBeVisible();
  }

  // Account dropdown hides Security and shows family name + Family owner.
  await page.getByRole('button', { name: 'Account menu' }).click();
  const menu = page.getByRole('menu', { name: 'Account actions' });
  await expect(menu).toContainText('Gurung Family');
  await expect(menu).toContainText('Family owner');
  await expect(menu.getByRole('menuitem', { name: 'Security' })).toHaveCount(0);

  // Phone width 360px: summary cards are visible and there is no horizontal overflow.
  await page.setViewportSize({ width: 360, height: 740 });
  await expect(page.locator('[aria-label="Today’s summary"]')).toBeVisible();
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth);
  expect(overflow).toBe(false);
});

test('family admin label reads Family admin', async ({ page }) => {
  await setupMock(page, FAMILY_ADMIN_USER, (route) => route.fulfill({ json: FAM_RESPONSE('ADMIN') }));
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/profile');
  await expect(page.locator('header')).toContainText('Gurung Family · Family admin');
});

test('family owner opening hidden addresses directly sees one plain sentence and a button home', async ({ page }) => {
  await setupMock(page, OWNER_USER, (route) => route.fulfill({ json: FAM_RESPONSE('OWNER') }));
  for (const path of ['/branches', '/gotra', '/imports', '/cultural', '/lookup', '/follows']) {
    await page.goto(path);
    await expect(page.getByText('This page is not available for your account.')).toBeVisible();
    await expect(page.getByRole('link', { name: 'Go to dashboard' })).toHaveAttribute('href', '/');
  }
  await page.goto('/mfa?setup=1');
  await expect(page.getByText('Authenticator setup is only for app-wide administrators.')).toBeVisible();
  await expect(page.getByRole('link', { name: 'Go to dashboard' })).toHaveAttribute('href', '/');

  await page.goto('/how-it-is-going');
  await expect(page.getByText('Only the app owner can view this summary.')).toBeVisible();
  await expect(page.getByRole('link', { name: 'Go to dashboard' })).toHaveAttribute('href', '/');

  // Direct link to one assigned story stays open.
  await page.route('**/cultural/content/documents/story-123', (route) =>
    route.fulfill({ status: 404, json: { message: 'Story not found' } }),
  );
  await page.goto('/cultural/story-123');
  await expect(page.getByText('This page is not available for your account.')).toHaveCount(0);
});

test('loading and failing /families/mine never flashes forbidden links or unlocks disputes/reports', async ({ page }) => {
  let release!: () => void;
  const held = new Promise<void>((resolve) => {
    release = resolve;
  });
  await setupMock(page, OWNER_USER, async (route) => {
    await held;
    await route.fulfill({ status: 500, json: { message: 'down' } });
  });
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/chat');

  const nav = page.getByRole('navigation', { name: 'Administration navigation' });
  await expect(nav.getByRole('link', { name: 'People' })).toBeVisible();
  for (const hidden of ['Branches', 'Gotra to check', 'Imports', 'Culture stories', 'Security', 'ID lookup', 'Following']) {
    await expect(nav.getByRole('link', { name: hidden, exact: true })).toHaveCount(0);
  }
  await expect(page.getByRole('tab', { name: 'Reports' })).toHaveCount(0);

  release();
  await page.waitForTimeout(200);
  for (const hidden of ['Branches', 'Gotra to check', 'Imports', 'Culture stories', 'Security', 'ID lookup', 'Following']) {
    await expect(nav.getByRole('link', { name: hidden, exact: true })).toHaveCount(0);
  }
  await expect(page.getByRole('tab', { name: 'Reports' })).toHaveCount(0);
});

test('family owner can see claim disputes, chat reports, and cannot see Archive button', async ({ page }) => {
  await setupMock(page, OWNER_USER, (route) => route.fulfill({ json: FAM_RESPONSE('OWNER') }));
  await page.route('**/claims?**', (route) =>
    route.fulfill({
      json: [
        {
          id: 'claim-1',
          status: 'DISPUTED',
          claimantName: 'Fictional Asker',
          resubmissionCount: 0,
          version: 1,
          createdAt: '2026-12-26T00:00:00.000Z',
          evidenceAttachments: [],
          targetPerson: { id: 'p-1', primaryNameNepali: 'काल्पनिक', primaryNameEnglish: 'Fictional Person' },
        },
      ],
    }),
  );
  await page.route('**/claims/claim-1/disputes', (route) => route.fulfill({ json: [] }));
  await page.goto('/claims');
  await page.getByRole('button', { name: /Fictional Asker/ }).click();
  await expect(page.getByRole('region', { name: 'Claim disputes' })).toBeVisible();

  await page.route('**/chat/reports', (route) => route.fulfill({ json: [] }));
  await page.goto('/chat');
  await page.getByRole('tab', { name: 'Reports' }).click();
  await expect(page.getByRole('button', { name: 'Review message reports' })).toBeVisible();

  await page.route('**/genealogy/people/p-1', (route) =>
    route.fulfill({
      json: {
        id: 'p-1',
        primaryNameNepali: 'काल्पनिक',
        primaryNameEnglish: 'Fictional Person',
        gender: 'MALE',
        livingStatus: 'LIVING',
        generation: 1,
        branchId: 'b-1',
        branchName: 'Gurung Family',
        version: 1,
        names: [],
        parents: [],
        spouses: [],
        children: [],
      },
    }),
  );
  await page.goto('/people/p-1');
  await expect(page.getByRole('button', { name: 'Archive' })).toHaveCount(0);
});

test('old Branch Admin sees unchanged menu, Branch Admin header, View all branches, and no Download template on /imports', async ({ page }) => {
  await setupMock(page, OWNER_USER, (route) =>
    route.fulfill({ json: { families: [], canStartFamily: false } }),
  );
  await page.route('**/audit/attention', (route) =>
    route.fulfill({ json: { generatedAt: '2026-12-27T00:00:00.000Z', items: [] } }),
  );
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/');

  await expect(page.locator('header')).toContainText('Branch Admin');
  await expect(page.locator('header')).not.toContainText('Family owner');
  await expect(page.getByRole('link', { name: 'View all branches' })).toHaveAttribute('href', '/branches');
  const nav = page.getByRole('navigation', { name: 'Administration navigation' });
  for (const visible of ['Branches', 'Gotra to check', 'Imports', 'Culture stories', 'Security', 'ID lookup', 'Following']) {
    await expect(nav.getByRole('link', { name: visible, exact: true })).toBeVisible();
  }

  await page.goto('/imports');
  await expect(page.getByRole('button', { name: 'Download template' })).toHaveCount(0);
});

test('switching signed-in account clears previous family name and role', async ({ page }) => {
  let active = OWNER_USER;
  let familiesBody: unknown = FAM_RESPONSE('OWNER');
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) =>
    route.fulfill({ json: { accessToken: `token-${active.id}`, user: active } }),
  );
  await page.route('**/auth/mfa/status', (route) =>
    route.fulfill({ json: { required: false, eligible: false, enrolled: false, verified: false } }),
  );
  await page.route('**/families/mine', (route) => route.fulfill({ json: familiesBody }));

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/profile');
  await expect(page.locator('header')).toContainText('Gurung Family · Family owner');

  // Switch to an old Branch Admin account in the same browser context and reload.
  active = FAMILY_ADMIN_USER;
  familiesBody = { families: [], canStartFamily: false };
  await page.goto('/profile');
  await expect(page.locator('header')).toContainText('Branch Admin');
  await expect(page.locator('header')).not.toContainText('Gurung Family');
  await expect(page.locator('header')).not.toContainText('Family owner');
});
