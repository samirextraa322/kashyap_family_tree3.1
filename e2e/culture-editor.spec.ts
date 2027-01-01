import { test, expect, Page, Route } from '@playwright/test';

// Mocked API, made-up people and text only. What each role may really do is proven by the API tests.
const SHOTS = process.env.CULTURE_SHOTS;
const person = (role: string) => ({ id: '00000000-0000-4000-8000-000000000031', phoneNumber: '+9779800000031', roles: [role] });

async function mockApi(page: Page, role: string, signedIn: boolean) {
  const json = (route: Route, body: unknown, status = 200) => route.fulfill({ json: body, status });
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc') ? json(route, []) : route.fallback());
  let session = signedIn;
  const answer = { accessToken: 'mock-token', user: person(role) };
  await page.route('**/auth/refresh', (route) => (session ? json(route, answer) : json(route, { message: 'none' }, 401)));
  await page.route('**/auth/otp/request', (route) => json(route, { otpSessionId: 'mock-session', cooldownSeconds: 60 }));
  await page.route('**/auth/otp/verify', (route) => {
    session = true;
    return json(route, answer);
  });
  await page.route('**/auth/mfa/status', (route) => json(route, { required: false, verified: true }));
}
async function signIn(page: Page) {
  await page.locator('#login-phone').fill('9800000031');
  await page.getByRole('button', { name: 'Send code' }).click();
  await page.locator('#login-otp').fill('123456');
  await page.getByRole('button', { name: 'Verify and sign in' }).click();
}

test('a culture editor who is no admin signs in from the plain address and sees only their own pages', async ({ page }) => {
  await mockApi(page, 'CULTURAL_HISTORIAN', false);
  await page.route('**/cultural/content/**', (route) => route.fulfill({
    json: {
      items: [{
        id: '00000000-0000-4000-8000-000000000041', state: 'DRAFT', sent_back: true, title_nepali: 'बनावटी लेख', title_english: 'Made-up article',
        category: 'STORY', published_revision: null, published_title_nepali: null, published_at: null, family_topic: null, family_gotra: null, family_branch: null,
      }],
      nextPage: null,
    },
  }));
  await page.setViewportSize({ width: 1280, height: 860 });
  await page.goto('/login');
  await signIn(page);
  await expect(page).toHaveURL(/\/cultural$/);
  await expect(page.getByRole('link', { name: 'New story' })).toBeVisible();
  await expect(page.getByText('Sent back with a note')).toBeVisible();
  const menu = page.getByRole('navigation', { name: 'Administration navigation' });
  await expect(menu.getByRole('link', { name: 'Culture stories' })).toBeVisible();
  for (const name of ['Dashboard', 'People', 'Tree', 'Members', 'Community', 'Messages']) {
    await expect(menu.getByRole('link', { name, exact: true })).toHaveCount(0);
  }
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/editor-signed-in.png` });
  await page.goto('/');
  await expect(page).toHaveURL(/\/cultural$/);
});

test('a member without a role is still refused, in plain words', async ({ page }) => {
  await mockApi(page, 'VERIFIED_MEMBER', false);
  await page.goto('/login');
  await signIn(page);
  await expect(page.getByRole('heading', { name: 'Access denied' })).toBeVisible();
  await expect(page.getByText('culture editors')).toBeVisible();
});

test('prepared photos go through the upload one by one; one that fails is named and the rest go on', async ({ page }) => {
  await mockApi(page, 'SUPER_ADMIN', true);
  const all = [['one', 'First article'], ['two', 'Second article'], ['three', 'Third article']].map(([slug, title]) => ({ slug, title }));
  let need = all;
  const attached: Record<string, unknown>[] = [];
  let uploads = 0;
  let broken = true;
  await page.route('**/prepared-articles/**', (route) => {
    const url = route.request().url();
    if (url.endsWith('credits.json')) {
      return route.fulfill({ json: Object.fromEntries(all.map(({ slug }) => [slug, {
        description: 'Made-up picture', descriptionNepali: 'बनावटी तस्बिर', credit: 'Test Photographer, CC0', licenseUrl: 'https://example.test/cc0', source: 'https://example.test/picture',
      }])) });
    }
    return url.includes('two') && broken ? route.fulfill({ status: 404, body: '' }) : route.fulfill({ contentType: 'image/jpeg', body: 'made-up bytes' });
  });
  await page.route('**/cultural/content/**', (route) => {
    const path = new URL(route.request().url()).pathname.replace(/^.*\/cultural\/content/, '');
    if (path === '/documents/prepared') return route.fulfill({ json: { articles: need === all ? 3 : 0, questions: 0, needPicture: need, othersNeedPicture: 0 } });
    if (path === '/pictures') {
      expect(route.request().postDataJSON()).toMatchObject({ mimeType: 'image/jpeg', dataBase64: Buffer.from('made-up bytes').toString('base64') });
      return route.fulfill({ json: { assetId: `asset-${++uploads}` } });
    }
    if (path === '/documents/prepared/picture') {
      attached.push(route.request().postDataJSON());
      return route.fulfill({ json: { id: 'x' } });
    }
    return route.fulfill({ json: { items: [], nextPage: null } });
  });
  await page.goto('/cultural');
  const add = async () => {
    await page.getByRole('button', { name: 'Add prepared articles' }).click();
    await page.getByRole('dialog').getByRole('button', { name: 'Add as drafts' }).click();
  };
  await add();
  await expect(page.getByText('Photos added: 2.')).toBeVisible();
  await expect(page.getByText('No photo was added to: Second article')).toBeVisible();
  expect(attached.map((a) => a.slug)).toEqual(['one', 'three']);
  expect(attached[0]).toEqual({
    slug: 'one', pictureAssetId: 'asset-1', pictureDescription: 'बनावटी तस्बिर / Made-up picture',
    pictureCredit: 'Test Photographer, CC0', pictureSource: 'https://example.test/picture (https://example.test/cc0)',
  });
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/prepared-photos.png` });
  need = [all[1]];
  broken = false;
  await add();
  await expect(page.getByText('Photos added: 1.')).toBeVisible();
  await expect(page.getByText('No photo was added')).toHaveCount(0);
  expect(attached.map((a) => a.slug)).toEqual(['one', 'three', 'two']);
});
