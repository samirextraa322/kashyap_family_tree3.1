import { test, expect, type Page } from '@playwright/test';

const A = '11111111-1111-4111-8111-111111111111';
const B = '22222222-2222-4222-8222-222222222222';
const user = { id: '33333333-3333-4333-8333-333333333333', roles: ['BRANCH_ADMIN', 'VERIFIED_MEMBER'] };
const families = [
  { familyId: A, nameEnglish: 'Fictional Cedar', role: 'OWNER', placeRole: 'OWNER', placeVersion: 'a' },
  { familyId: B, nameEnglish: 'Fictional Pine', role: 'ADMIN', placeRole: 'ADMIN', placeVersion: 'b' },
];
async function mock(page: Page, enabled = true, directory = families) {
  await page.route('**/*', route => ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
    ? route.fulfill({ json: [] }) : route.fallback());
  await page.route('**/auth/refresh', route => route.fulfill({ json: { accessToken: 'fictional-token', user } }));
  await page.route('**/auth/mfa/status', route => route.fulfill({ json: { required: false } }));
  await page.route('**/capabilities', route => route.fulfill({ json: { severalFamilies: enabled, familyBranches: false } }));
  await page.route('**/families/mine', route => route.fulfill({ json: { families: directory, canStartFamily: false } }));
}
const choice = (page: Page) => page.getByRole('combobox', { name: 'Family', exact: true }).filter({ visible: true });

test('R15 two families require an explicit choice, then every family request is pinned', async ({ page }) => {
  await mock(page);
  const headers: (string | undefined)[] = [];
  await page.route('**/audit/dashboard', route => { headers.push(route.request().headers()['x-family-id']); return route.fulfill({ json: { persons: 0 } }); });
  await page.goto('/');
  await expect(page.getByText('Choose a family to continue')).toBeVisible();
  expect(headers).toEqual([]);
  await choice(page).selectOption(A);
  await expect(page).toHaveURL(new RegExp(`family=${A}`));
  await expect(choice(page)).toHaveValue(A);
  await expect.poll(() => headers.length).toBeGreaterThan(0);
  expect(headers.every(header => header === A)).toBe(true);
  await choice(page).selectOption(B);
  await expect(choice(page)).toHaveValue(B);
});

test('R15 another tab and session refresh cannot change this page family', async ({ page, context }) => {
  await mock(page);
  await page.goto(`/?family=${A}`);
  await expect(choice(page)).toHaveValue(A);
  const other = await context.newPage();
  await mock(other);
  await other.goto(`/?family=${B}`);
  await expect(choice(other)).toHaveValue(B);
  await page.reload();
  await expect(choice(page)).toHaveValue(A);
  await expect(page).toHaveURL(new RegExp(`family=${A}`));
});

test('R15 late answer from a previous document cannot appear in the new family', async ({ page }) => {
  await mock(page);
  let release: () => void = () => {};
  const delayed = new Promise<void>(resolve => { release = resolve; });
  await page.route('**/audit/dashboard', async route => {
    if (route.request().headers()['x-family-id'] === A) await delayed;
    await route.fulfill({ json: { persons: route.request().headers()['x-family-id'] === A ? 987654 : 0 } }).catch(() => {});
  });
  await page.goto(`/?family=${A}`);
  await choice(page).selectOption(B);
  release();
  await expect(choice(page)).toHaveValue(B);
  await expect(page.getByText('987654', { exact: true })).toHaveCount(0);
});

test('R15 edited form warns before switching families', async ({ page }) => {
  await mock(page);
  await page.goto(`/people?family=${A}`);
  const search = page.getByPlaceholder('Search by name or location (Nepali or English)...');
  await search.fill('Fictional draft');
  let warned = false;
  page.once('dialog', async dialog => { warned = dialog.type() === 'beforeunload'; await dialog.dismiss(); });
  await choice(page).selectOption(B);
  await expect.poll(() => warned).toBe(true);
  await expect(page).toHaveURL(new RegExp(`family=${A}`));
  await expect(search).toHaveValue('Fictional draft');
});

test('R15 unavailable family reveals no names or page data', async ({ page }) => {
  await mock(page, true, [families[0]]);
  await page.goto(`/?family=${B}`);
  await expect(page.getByText('Family not available.', { exact: true })).toBeVisible();
  await expect(page.getByText('Fictional Cedar')).toHaveCount(0);
  await expect(page.getByRole('navigation')).toHaveCount(0);
});

test('R15 switch off keeps the existing portal without a family selector or header', async ({ page }) => {
  await mock(page, false);
  const headers: (string | undefined)[] = [];
  await page.route('**/audit/dashboard', route => { headers.push(route.request().headers()['x-family-id']); return route.fulfill({ json: { persons: 0 } }); });
  await page.goto('/');
  await expect(page.getByRole('navigation').first()).toBeVisible();
  await expect(choice(page)).toHaveCount(0);
  await expect.poll(() => headers.length).toBeGreaterThan(0);
  expect(headers.every(header => !header)).toBe(true);
});

test('R15 selector fits a phone width and one family has no selector', async ({ page }) => {
  await page.setViewportSize({ width: 320, height: 740 });
  await mock(page);
  await page.goto('/');
  await expect(choice(page)).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  await mock(page, true, [families[0]]);
  await page.reload();
  await expect(page).toHaveURL(new RegExp(`family=${A}`));
  await expect(page.getByRole('combobox', { name: 'Family', exact: true })).toHaveCount(0);
});

test('R15 token renewal pins retries and leaves the chosen family unchanged', async ({ page }) => {
  await mock(page);
  const headers: (string | undefined)[] = [];
  await page.route('**/audit/dashboard', route => {
    headers.push(route.request().headers()['x-family-id']);
    return route.fulfill(headers.length === 1 ? { status: 401, json: {} } : { json: { persons: 0 } });
  });
  await page.goto(`/?family=${A}`);
  await expect.poll(() => headers.length).toBeGreaterThanOrEqual(2);
  expect(headers.every(header => header === A)).toBe(true);
  await expect(choice(page)).toHaveValue(A);
});

test('R15 Super Admin system settings have no family', async ({ page }) => {
  await mock(page);
  await page.route('**/auth/refresh', route => route.fulfill({ json: { accessToken: 'fictional-system-token', user: { ...user, roles: ['SUPER_ADMIN'] } } }));
  const headers: (string | undefined)[] = [];
  await page.route('**/admin/settings', route => { headers.push(route.request().headers()['x-family-id']); return route.fulfill({ json: [] }); });
  await page.goto(`/settings?family=${A}`);
  await expect(page).toHaveURL(/\/settings$/);
  await expect(page.getByText('System administration · No family').first()).toBeVisible();
  await expect.poll(() => headers.length).toBeGreaterThan(0);
  expect(headers.every(header => !header)).toBe(true);
});
