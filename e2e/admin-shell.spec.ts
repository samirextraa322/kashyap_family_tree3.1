import { test, expect } from '@playwright/test';

const DEVANAGARI_RE = /[\u0900-\u097F]/;

const mockUser = {
  id: '00000000-0000-4000-8000-000000000099',
  phoneNumber: '+9779800000001',
  roles: ['SUPER_ADMIN'],
};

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
  await page.addInitScript((user) => {
    localStorage.removeItem('kashyap_admin_signed_out');
    localStorage.setItem('kashyap_admin_access_token', 'mock-token');
    localStorage.setItem('kashyap_admin_user', JSON.stringify(user));
  }, mockUser);
}

test('login page has no Devanagari, no sidebar/header, and no horizontal scroll at 375px', async ({ page }) => {
  await page.setViewportSize({ width: 375, height: 812 });
  await page.goto('/login');
  await expect(page.locator('#login-heading')).toHaveText('Nepali Bansawali');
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

test('signed-in shell has no Devanagari, marks current page, and scrolls cleanly on desktop', async ({ page }) => {
  await mockSignedInSession(page);
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('/');

  await expect(page.locator('html')).toHaveAttribute('lang', 'en');
  await expect(page.getByRole('heading', { name: 'Executive Dashboard', exact: true })).toBeVisible();

  const nav = page.getByRole('navigation', { name: 'Administration navigation' });
  await expect(nav).toBeVisible();
  const dashboardLink = nav.getByRole('link', { name: 'Dashboard', exact: true });
  await expect(dashboardLink).toHaveAttribute('aria-current', 'page');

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
