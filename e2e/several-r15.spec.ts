import type { PortalFamily } from '../apps/admin/src/lib/portal-family';
import { test, expect, type Page } from '@playwright/test';

const A = '11111111-1111-4111-8111-111111111111';
const B = '22222222-2222-4222-8222-222222222222';
const user = { id: '33333333-3333-4333-8333-333333333333', roles: ['BRANCH_ADMIN', 'VERIFIED_MEMBER'] };
const families = [
  { familyId: A, nameEnglish: 'Fictional Cedar', role: 'OWNER', placeRole: 'OWNER', placeVersion: 'a', rights: {owner:true, admin:false, assignments:[]} },
  { familyId: B, nameEnglish: 'Fictional Pine', role: 'ADMIN', placeRole: 'ADMIN', placeVersion: 'b', rights: {owner:false, admin:true, assignments:[]} },
];
async function mock(page: Page, enabled = true, directory: PortalFamily[] = families) {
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
  await page.route('**/audit/dashboard', route => { const family = route.request().headers()['x-family-id']; if (family) headers.push(family); return route.fulfill({ json: { persons: 0 } }); });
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
  await expect(choice(page)).toHaveValue(A);
  const search = page.getByPlaceholder('Search by name or location (Nepali or English)...');
  await search.click();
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
    const family = route.request().headers()['x-family-id'];
    if (!family) return route.fulfill({json:{persons:0}});
    headers.push(family);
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

test('R15 absent or failed capabilities leaves the legacy shell visible', async ({page}) => {
  await mock(page, false);
  await page.route('**/capabilities', route => route.fulfill({status:503,json:{}}));
  await page.goto('/people');
  await expect(page.getByRole('navigation').first()).toBeVisible();
  await expect(page.getByText('Family not available. Please reload to try again.')).toHaveCount(0);
});

test('R15 a later directory failure keeps the verified tab family', async ({page}) => {
  await mock(page);
  await page.goto(`/?family=${A}`);
  await expect(choice(page)).toHaveValue(A);
  await page.route('**/families/mine', route => route.fulfill({status:503,json:{}}));
  await page.evaluate(() => window.dispatchEvent(new Event('portal-session-renewed')));
  await expect(choice(page)).toHaveValue(A);
  await expect(page.getByRole('navigation').first()).toBeVisible();
});

test('R15 family settings saves name and previews sets replaces removes a private picture', async ({page}) => {
  await mock(page);
  let uploads = 0;
  let removed = false;
  let renamed = false;
  await page.route(`**/families/${A}`, async route => {
    expect(route.request().headers()['x-family-id']).toBe(A);
    renamed = route.request().postDataJSON().nameEnglish === 'Fictional Willow';
    await route.fulfill({json:{}});
  });
  await page.route(`**/families/${A}/picture`, async route => {
    expect(route.request().headers()['x-family-id']).toBe(A);
    if (route.request().method() === 'DELETE') {removed = true; return route.fulfill({json:{removed:true}});}
    expect(route.request().postDataJSON().mimeType).toBe('image/png');
    uploads++;
    await route.fulfill({json:{url:`/families/${A}/picture?assetId=${B}&variant=display`}});
  });
  await page.route(`**/families/${A}/picture?*`, route => route.fulfill({contentType:'image/png',body:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9WQAAAAASUVORK5CYII=','base64')}));
  await page.goto(`/family-settings?family=${A}`);
  await expect(choice(page)).toHaveValue(A);
  await page.getByLabel('Family name', {exact:true}).fill('Fictional Willow');
  await page.getByRole('button',{name:'Save name',exact:true}).click();
  await expect.poll(()=>renamed).toBe(true);
  const file={name:'fictional.png',mimeType:'image/png',buffer:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9WQAAAAASUVORK5CYII=','base64')};
  await page.getByLabel('Choose family picture').setInputFiles(file);
  await expect(page.getByAltText('Family picture preview')).toBeVisible();
  await page.getByRole('button',{name:'Set picture',exact:true}).click();
  await expect.poll(()=>uploads).toBe(1);
  await expect(page.getByRole('button',{name:'Remove picture',exact:true})).toBeEnabled();
  await page.getByLabel('Choose family picture').setInputFiles(file);
  await page.getByRole('button',{name:'Replace picture',exact:true}).click();
  await expect.poll(()=>uploads).toBe(2);
  await expect(page.getByRole('button',{name:'Remove picture',exact:true})).toBeEnabled();
  await page.getByRole('button',{name:'Remove picture',exact:true}).click();
  await page.getByRole('dialog').getByRole('button',{name:'Yes, remove',exact:true}).click();
  await expect.poll(()=>removed).toBe(true);
  await expect(page.getByAltText('Family picture preview')).toHaveCount(0);
});

test('R15 chosen-family menus and direct pages ignore this accounts roles elsewhere', async ({page}) => {
  await mock(page,true,[
    {...families[0],role:'MEMBER',placeRole:'MEMBER',rights:{owner:false,admin:false,assignments:[{role:'BRANCH_VERIFIER',branchId:A}]}},
    {...families[1],role:'MEMBER',placeRole:'MEMBER',rights:{owner:false,admin:false,assignments:[{role:'CULTURAL_HISTORIAN',branchId:B}]}},
  ]);
  await page.goto(`/people?family=${A}`);
  await expect(choice(page)).toHaveValue(A);
  await expect(page.getByRole('link',{name:'Culture stories',exact:true})).toHaveCount(0);
  await choice(page).selectOption(B);
  await expect(choice(page)).toHaveValue(B);
  await expect(page.getByRole('link',{name:'People',exact:true})).toHaveCount(0);
  await expect(page.getByText('This page is not available for your account.',{exact:true})).toBeVisible();
});
