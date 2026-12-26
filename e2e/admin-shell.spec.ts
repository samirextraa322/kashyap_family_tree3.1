import { test, expect } from '@playwright/test';

const DEVANAGARI_RE = /[\u0900-\u097F]/;

const mockUser = {
  id: '00000000-0000-4000-8000-000000000099',
  phoneNumber: '+9779800000001',
  roles: ['SUPER_ADMIN'],
};

const MENU_ROUTES = [
  '/',
  '/people',
  '/members',
  '/removal-requests',
  '/tree',
  '/claims',
  '/change-requests',
  '/duplicates',
  '/branches',
  '/imports',
  '/lookup',
  '/community',
  '/chat',
  '/broadcasts',
  '/calendar',
  '/cultural',
  '/cultural/rule-proposals',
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

async function mockSignedInSession(page: import('@playwright/test').Page) {
  await page.route('**/auth/refresh', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ accessToken: 'mock-token', user: mockUser }),
    }),
  );
  await page.route('**/auth/mfa/status', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ enrolled: true, required: false, verified: true, eligible: true }),
    }),
  );
  await page.route('**/audit/dashboard', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({
        scope: 'GLOBAL',
        generatedAt: '2026-01-01T00:00:00.000Z',
        persons: 12,
        pendingClaims: 2,
        pendingChanges: 1,
        pendingLocations: 0,
      }),
    }),
  );
  await page.route('**/audit/attention', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({
        items: [{ key: 'claims', count: 2 }, { key: 'changes', count: 1 }],
        generatedAt: '2026-01-01T00:00:00.000Z',
      }),
    }),
  );
  await page.route('**/admin/removal-requests**', (route) => route.fulfill({ json: { items: [] } }));
  await page.route('**/admin/members**', (route) => route.fulfill({ json: { items: [], total: 0, page: 1, pageSize: 25 } }));
  await page.route('**/genealogy/branches', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.route('**/genealogy/search**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ items: [], total: 0, page: 1, limit: 15 }),
    }),
  );
  await page.route('**/genealogy/duplicates**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ items: [], total: 0, page: 1, limit: 15 }),
    }),
  );
  await page.route('**/claims**', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.route('**/change-requests**', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.route('**/community/posts**', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.route('**/chat/conversations**', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.route('**/notifications**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify(
        route.request().url().includes('broadcasts')
          ? []
          : route.request().url().includes('follows')
          ? []
          : route.request().url().includes('preferences')
          ? { inAppEnabled: true, workflowEnabled: true, chatEnabled: true, familyEventsEnabled: true }
          : { items: [], unreadCount: 0, nextCursor: null },
      ),
    }),
  );
  await page.route('**/calendar/events**', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.route('**/cultural/**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify(
        route.request().url().includes('rule-proposals') ? { items: [], nextBefore: null } : [],
      ),
    }),
  );
  await page.route('**/map/**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify(route.request().url().includes('households') ? { data: [] } : route.request().url().includes('review-queue') ? [] : null),
    }),
  );
  await page.route('**/audit?**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ items: [], nextCursor: null }),
    }),
  );
  await page.route('**/audit/delivery**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ status: 'DISABLED', recentFailures: [] }),
    }),
  );
  await page.route('**/media-operations/inventories**', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.route('**/policies**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ documents: [] }),
    }),
  );
  await page.route('**/profile/me', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({
        id: mockUser.id,
        phoneNumber: mockUser.phoneNumber,
        roles: mockUser.roles,
        roleAssignments: [],
      }),
    }),
  );
  await page.route('**/auth/sessions**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ items: [], nextCursor: null }),
    }),
  );
  await page.route('**/admin/settings**', (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
  );
  await page.route('**/admin/branches**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ items: [], nextAfter: null }),
    }),
  );
  await page.route('**/admin/genealogy-imports**', (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ items: [], nextAfter: null }),
    }),
  );
  await page.addInitScript((user) => {
    localStorage.removeItem('kashyap_admin_signed_out');
    localStorage.setItem('kashyap_admin_access_token', 'mock-token');
    localStorage.setItem('kashyap_admin_user', JSON.stringify(user));
  }, mockUser);
}

test('login page has no Devanagari, no sidebar/header, and no horizontal scroll at 375px', async ({ page }) => {
  await page.setViewportSize({ width: 375, height: 812 });
  await page.goto('/login');
  await expect(page.locator('#login-heading')).toHaveText('Bansaj');
  await expect(page.locator('html')).toHaveAttribute('lang', 'en');
  await expect(page.getByRole('navigation', { name: 'Administration navigation' })).toHaveCount(0);
  await expect(page.locator('header')).toHaveCount(0);

  const text = await page.locator('body').innerText();
  expect(DEVANAGARI_RE.test(text)).toBe(false);

  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth > window.innerWidth,
  );
  expect(overflow).toBe(false);
});

test('signed-in shell has no Devanagari, marks current page, shows pending counts, and scrolls cleanly on desktop', async ({ page }) => {
  await mockSignedInSession(page);
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/');

  await expect(page.locator('html')).toHaveAttribute('lang', 'en');
  await expect(page.getByRole('heading', { name: 'Home dashboard', exact: true })).toBeVisible();

  const nav = page.getByRole('navigation', { name: 'Administration navigation' });
  await expect(nav).toBeVisible();
  const dashboardLink = nav.getByRole('link', { name: 'Dashboard', exact: true });
  await expect(dashboardLink).toHaveAttribute('aria-current', 'page');

  // Pending counts loaded by dashboard appear beside Claims and Change requests without extra polling
  await expect(nav.getByRole('link', { name: /Claims/ })).toContainText('2');
  await expect(nav.getByRole('link', { name: /Change requests/ })).toContainText('1');

  // Account menu opens and contains Profile, Devices, Log out
  await page.getByRole('button', { name: 'Account menu' }).click();
  const menu = page.getByRole('menu', { name: 'Account actions' });
  await expect(menu).toBeVisible();
  await expect(menu.getByRole('menuitem', { name: 'Profile' })).toBeVisible();
  await expect(menu.getByRole('menuitem', { name: 'Devices' })).toBeVisible();
  await expect(menu.getByRole('menuitem', { name: 'Log out' })).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(menu).toHaveCount(0);

  const shellText = await page.locator('body').innerText();
  expect(DEVANAGARI_RE.test(shellText)).toBe(false);

  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth > window.innerWidth,
  );
  expect(overflow).toBe(false);
});

test('mobile navigation drawer opens and closes by keyboard at 375px with no sideways scroll', async ({ page }) => {
  await mockSignedInSession(page);
  await page.setViewportSize({ width: 375, height: 812 });
  await page.goto('/');

  const overflowClosed = await page.evaluate(
    () => document.documentElement.scrollWidth > window.innerWidth,
  );
  expect(overflowClosed).toBe(false);

  const menuButton = page.getByRole('button', { name: 'Open navigation menu' });
  await expect(menuButton).toBeVisible();
  await expect(menuButton).toHaveAttribute('aria-expanded', 'false');

  await menuButton.focus();
  await menuButton.press('Enter');

  const drawer = page.getByRole('dialog', { name: 'Administration navigation menu' });
  await expect(drawer).toBeVisible();
  await expect(menuButton).toHaveAttribute('aria-expanded', 'true');
  await expect(drawer.getByRole('link', { name: 'Dashboard', exact: true })).toHaveAttribute(
    'aria-current',
    'page',
  );

  await page.keyboard.press('Escape');
  await expect(drawer).toHaveCount(0);
  await expect(menuButton).toBeFocused();
  await expect(menuButton).toHaveAttribute('aria-expanded', 'false');
});

test('current menu item is scrolled into view and menu groups collapse and persist', async ({ page }) => {
  await mockSignedInSession(page);
  await page.setViewportSize({ width: 1280, height: 520 });
  await page.goto('/settings');

  const nav = page.getByRole('navigation', { name: 'Administration navigation' });
  const settingsLink = nav.getByRole('link', { name: 'Settings', exact: true });
  await expect(settingsLink).toHaveAttribute('aria-current', 'page');
  await expect(settingsLink).toBeInViewport();

  const familyGroupBtn = nav.getByRole('button', { name: /Family records/i });
  await expect(familyGroupBtn).toHaveAttribute('aria-expanded', 'true');
  await familyGroupBtn.click();
  await expect(familyGroupBtn).toHaveAttribute('aria-expanded', 'false');

  await page.reload();
  await expect(nav.getByRole('button', { name: /Family records/i })).toHaveAttribute(
    'aria-expanded',
    'false',
  );
});

test('side panel moves focus in, closes on Escape when clean, and warns before discarding typed text', async ({ page }) => {
  await mockSignedInSession(page);
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/community');

  const newPostBtn = page.getByRole('button', { name: 'New post' });
  await newPostBtn.click();
  const dialog = page.getByRole('dialog', { name: 'New post' });
  await expect(dialog).toBeVisible();

  // Focus moved inside dialog
  const focusedInside = await dialog.evaluate((el) => el.contains(document.activeElement));
  expect(focusedInside).toBe(true);

  // Clean panel closes on Escape and returns focus
  await page.keyboard.press('Escape');
  await expect(dialog).toHaveCount(0);
  await expect(newPostBtn).toBeFocused();

  // Dirty panel warns before discarding typed text
  await newPostBtn.click();
  await expect(dialog).toBeVisible();
  await dialog.getByLabel('Title').fill('Unsaved draft title');
  await page.keyboard.press('Escape');
  const discardWarning = dialog.getByRole('alertdialog', { name: 'Discard unsaved changes?' });
  await expect(discardWarning).toBeVisible();

  await discardWarning.getByRole('button', { name: 'Keep editing' }).click();
  await expect(dialog).toBeVisible();
  await expect(dialog.getByLabel('Title')).toHaveValue('Unsaved draft title');

  await page.keyboard.press('Escape');
  await discardWarning.getByRole('button', { name: 'Discard changes' }).click();
  await expect(dialog).toHaveCount(0);
});

test('every route in the sidebar has no sideways scroll at 375px', async ({ page }) => {
  await mockSignedInSession(page);
  await page.setViewportSize({ width: 375, height: 812 });

  for (const route of MENU_ROUTES) {
    await page.goto(route);
    await page.waitForLoadState('domcontentloaded');
    const overflow = await page.evaluate(
      () => document.documentElement.scrollWidth > window.innerWidth,
    );
    expect(overflow, `Horizontal overflow detected on ${route}`).toBe(false);
    await page.waitForTimeout(500);
    await expect(page.getByText('Application error'), `${route} crashed`).toHaveCount(0);
  }
});

test('typing in a side panel keeps the cursor in the field', async ({ page }) => {
  await mockSignedInSession(page);
  await page.route((url) => url.pathname.startsWith('/admin/branches'), (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ items: [], nextAfter: null }) }),
  );
  await page.goto('/branches');
  await page.getByRole('button', { name: /New branch/ }).click();
  const panel = page.getByRole('dialog', { name: 'New branch' });
  const code = panel.getByLabel('Branch code', { exact: true });
  await code.click();
  await page.keyboard.type('KASKI_TEST', { delay: 40 });
  await expect(code).toHaveValue('KASKI_TEST');
  await expect(code).toBeFocused();
  await panel.getByLabel('Change reason', { exact: true }).click();
  await page.keyboard.type('Unsaved words', { delay: 40 });
  await page.keyboard.press('Escape');
  await expect(page.getByText('Discard unsaved changes?')).toBeVisible();
});
