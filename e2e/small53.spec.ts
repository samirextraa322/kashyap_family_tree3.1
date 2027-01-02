import { test, expect, type Page } from '@playwright/test';
import * as fs from 'fs';

const familyId = '00000000-0000-4000-8000-000000000601';
const pictureDir = process.env.SMALL53_PICTURES || '/tmp/small53/after';
const changes = ['MADE_PRIVATE', 'MADE_OPEN'].map((kind, index) => ({
  changeId: `change-${index}`, kind, branchNameEnglish: 'Example branch', branchNameNepali: null,
  otherBranchNameEnglish: null, otherBranchNameNepali: null, peopleCount: null,
  byNameEnglish: 'Mina Example', byNameNepali: null,
  madeAt: '2026-12-20T06:00:00.000Z', undoUntil: '', undoneAt: null, canUndo: false,
}));
async function shot(page: Page, name: string) {
  fs.mkdirSync(pictureDir, { recursive: true });
  await page.screenshot({ path: `${pictureDir}/${name}.png`, fullPage: true });
}
async function setup(page: Page, name?: string, withEmail = true) {
  await page.route('**/*', route => ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
    ? route.fulfill({ json: [] }) : route.fallback());
  await page.route('**/auth/refresh', route => route.fulfill({ json: {
    accessToken: 'fictional-session', user: { id: 'fictional-account', fullName: name,
      phoneNumber: '+9779800000000', email: withEmail ? 'fictional@example.invalid' : undefined, roles: ['BRANCH_ADMIN', 'VERIFIED_MEMBER'] },
  } }));
  await page.route('**/auth/mfa/status', route => route.fulfill({ json: { required: false, enrolled: false } }));
  await page.route('**/capabilities', route => route.fulfill({ json: { familyBranches: true } }));
  await page.route('**/families/mine', route => route.fulfill({ json: { families: [{
    familyId, nameEnglish: 'Example Family', nameNepali: '', role: 'OWNER', isActive: true,
    personId: 'fictional-person', memberCount: 2, peopleCount: 4,
  }], canStartFamily: false } }));
  await page.route('**/branch-changes', route => route.fulfill({ json: { changes } }));
  await page.route('**/branch-ancestors', route => route.fulfill({ json: { ancestors: [
    { personId: 'older', nameEnglish: 'Older Example', nameNepali: '' },
    { personId: 'younger', nameEnglish: 'Younger Example', nameNepali: '' },
  ] } }));
  await page.route('**/branches/preview', route => route.fulfill({ json: { peopleCount: 3, byChild: [] } }));
}

for (const withEmail of [false, true]) {
  test(`NEXT-53 unnamed account uses neutral identity everywhere (${withEmail ? 'email' : 'phone'})`, async ({ page }) => {
    await setup(page, '  ', withEmail);
    await page.goto('/family-branches/history');
    await expect(page.getByRole('heading', { name: /history/i }).first()).toBeVisible();
    const suffix = withEmail ? 'email' : 'phone';
    await shot(page, `header-desktop-${suffix}`);
    await page.setViewportSize({ width: 360, height: 800 });
    await page.getByRole('button', { name: 'Account menu' }).click();
    await shot(page, `header-mobile-${suffix}`);
    const menu = page.getByRole('menu', { name: 'Account actions' });
    await expect(menu).toContainText('Signed-in account');
    await expect(page.locator('header')).not.toContainText('fictional@example.invalid');
    await expect(page.locator('header')).not.toContainText('+9779800000000');
    await page.getByRole('button', { name: 'Account menu' }).click();
    await page.setViewportSize({ width: 1280, height: 900 });
    await expect(page.getByRole('button', { name: 'Account menu' })).toContainText('Signed-in account');
  });
}

test('NEXT-53 profile identity also uses the unnamed-account label', async ({ page }) => {
  await setup(page);
  await page.route('**/profile/me', route => route.fulfill({ json: {
    phoneNumber: '+9779800000000', email: 'fictional@example.invalid', roles: ['BRANCH_ADMIN'],
    // The server always sends both, and the page opens only with them.
    privacySettings: { profileVisibility: 'PRIVATE', contactVisibility: 'PRIVATE', dobVisibility: 'PRIVATE' }, preferences: {},
  } }));
  await page.goto('/profile');
  await expect(page.getByRole('heading', { name: 'Profile and privacy settings' })).toBeVisible();
  await shot(page, 'profile-identity');
  await expect(page.getByRole('heading', { name: 'Signed-in account', exact: true })).toBeVisible();
});

test('NEXT-53 history explains private and open with actor and date', async ({ page }) => {
  await setup(page, 'Nisha Example');
  await page.goto('/family-branches/history');
  await expect(page.getByText('Mina Example').first()).toBeVisible();
  await expect(page.getByRole('button', { name: 'Account menu' })).toContainText('Nisha Example');
  await shot(page, 'portal-privacy-history');
  await expect(page.getByText('Example branch made private', { exact: true })).toBeVisible();
  await expect(page.getByText('Example branch made open', { exact: true })).toBeVisible();
  await expect(page.getByText('Mina Example')).toHaveCount(2);
  await expect(page.getByText(/20 Dec 2026.*11:45.*Nepal time/)).toHaveCount(2);
  await expect(page.getByRole('button', { name: /^Undo/ })).toHaveCount(0);
  await expect(page.getByText('0 days left of 7')).toHaveCount(0);
});

test('NEXT-53 new branch offers ordered suggestions and free choice', async ({ page }) => {
  await setup(page, 'Nisha Example');
  await page.goto('/family-branches/new');
  await expect(page.getByLabel('Search for an ancestor')).toBeVisible();
  await shot(page, 'portal-ancestor-suggestions');
  const older = page.getByRole('button', { name: 'Older Example', exact: true });
  const younger = page.getByRole('button', { name: 'Younger Example', exact: true });
  await expect(older).toBeVisible();
  await expect(younger).toBeVisible();
  expect((await older.boundingBox())!.y).toBeLessThan((await younger.boundingBox())!.y);
  await younger.click();
  await expect(page.getByText('Moving (3)')).toBeVisible();
  await expect(page.getByRole('button', { name: /change/i }).first()).toBeVisible();
});

test('NEXT-53 join uses small local current logo without outside requests', async ({ page, baseURL }) => {
  const localOrigin = new URL(baseURL!).origin;
  const outside: string[] = [];
  page.on('request', request => { if (new URL(request.url()).origin !== localOrigin) outside.push(request.url()); });
  const response = await page.goto('/join/index.html');
  await shot(page, 'join-logo');
  expect(response?.headers()['content-security-policy']).toContain("img-src 'self'");
  const logo = page.locator('main img');
  await expect(logo).toHaveAttribute('src', '/join/bansaj-logo.png');
  expect(await logo.evaluate((img: HTMLImageElement) => img.complete && img.naturalWidth > 0)).toBe(true);
  await expect(page.locator('main svg')).toHaveCount(0);
  expect(fs.statSync('apps/admin/public/join/bansaj-logo.png').size).toBeLessThan(25000);
  expect(outside).toEqual([]);
});
