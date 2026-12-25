import { test, expect, Page, Route } from '@playwright/test';

// Mocked API, made-up names and text only. Who may check and read is proven by the API tests.
const CHECKER = { id: '00000000-0000-4000-8000-000000000012', phoneNumber: '+9779800000012', roles: ['SUPER_ADMIN'] };
const TEXT_ID = '00000000-0000-4000-8000-000000000021';
const SHOTS = process.env.CULTURE_SHOTS;

async function mockApi(page: Page) {
  const calls: string[] = [];
  const json = (route: Route, body: unknown) => route.fulfill({ json: body });
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => json(route, { accessToken: 'mock-token', user: CHECKER }));
  await page.route('**/auth/mfa/status', (route) => json(route, { required: false, verified: true }));
  const topics = (written: string, waiting: string) =>
    ['KULDEVTA', 'VILLAGE', 'PRAVAR', 'CUSTOMS', 'SURNAME'].map((topic) => ({
      topic, written: topic === written ? 2 : 0, waiting: topic === waiting ? 1 : 0,
    }));
  await page.route('**/our-roots/coverage', (route) => json(route, {
    gotras: [{ name: 'Example gotra', people: 31, topics: topics('VILLAGE', 'KULDEVTA') }],
    branches: [{ name: 'Upper house', people: 1, topics: topics('', '') }],
    peopleWithoutGotra: 12,
  }));
  await page.route('**/cultural/content/**', (route) => {
    const request = route.request();
    const url = new URL(request.url());
    const path = url.pathname.replace(/^.*\/cultural\/content/, '');
    calls.push(`${request.method()} ${path}`);
    if (path === '/documents/prepared') return json(route, { articles: 9, questions: 5 });
    if (path === '/documents') {
      return json(route, {
        items: url.searchParams.get('tab') === 'waiting'
          ? [{
            id: TEXT_ID, state: 'REVIEW', title_nepali: 'कुलदेवता', title_english: 'Kuldevta', category: 'FAMILY_KULDEVTA', published_revision: null,
            published_title_nepali: null, published_at: null, family_topic: 'KULDEVTA', family_gotra: 'Example gotra', family_branch: null,
          }]
          : [],
        nextPage: null,
      });
    }
    if (path === `/documents/${TEXT_ID}`) {
      return json(route, {
        id: TEXT_ID, version: 1, publishedRevision: null, sentBackNote: null, chosenChecker: null,
        family: { topic: 'KULDEVTA', gotra: 'Example gotra', branch: null },
        revision: {
          revision: 1, state: 'REVIEW', title_nepali: 'कुलदेवता', title_english: 'Kuldevta', content_nepali: 'बनावटी परीक्षण पाठ।', content_english: null,
          category: 'FAMILY_KULDEVTA', keywords: [], provenance: 'Written in the app by a family member', told_by: 'Test Storyteller', relied_on: null,
          picture_asset_id: null, picture_description: null, picture_credit: null,
        },
        can: { edit: false, send: false, approve: true, sendBack: true, takeDown: false, chooseChecker: true },
        cannotApproveReason: null,
      });
    }
    return json(route, {});
  });
  return calls;
}

async function look(page: Page, name: string) {
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/${name}.png`, fullPage: true });
}

for (const [size, viewport] of [['desktop', { width: 1280, height: 860 }], ['phone', { width: 390, height: 844 }]] as const) {
  test(`family texts to check, empty topics and prepared articles (${size})`, async ({ page }) => {
    await page.setViewportSize(viewport);
    const calls = await mockApi(page);
    await page.goto('/cultural');

    await page.getByRole('tab', { name: 'Family topics' }).click();
    await expect(page.getByRole('heading', { name: 'Example gotra' })).toBeVisible();
    await expect(page.getByText('2 written')).toBeVisible();
    await expect(page.getByText('1 to check')).toBeVisible();
    await expect(page.getByText('Empty', { exact: true })).toHaveCount(8);
    await expect(page.getByText('12 people in the tree have no confirmed gotra.')).toBeVisible();
    await look(page, `${size}-topics`);

    await page.getByRole('button', { name: 'Add prepared articles' }).click();
    expect(calls).not.toContain('POST /documents/prepared');
    await page.getByRole('dialog').getByRole('button', { name: 'Add as drafts' }).click();
    await expect(page.getByText('Added as drafts: 9 articles.')).toBeVisible();

    await page.getByRole('tab', { name: 'Waiting for check' }).click();
    await expect(page.getByText('For the gotra Example gotra')).toBeVisible();
    await expect(page.getByText('FAMILY_KULDEVTA')).toHaveCount(0);
    await look(page, `${size}-waiting`);
    await page.getByRole('link', { name: /Kuldevta/ }).click();
    await expect(page.getByText('Told by: Test Storyteller')).toBeVisible();
    await expect(page.getByText('nothing about ritual impurity')).toBeVisible();
    await look(page, `${size}-check`);
    await page.getByRole('button', { name: 'Approve and publish' }).click();
    await expect(page.getByRole('dialog')).toContainText('Only these people will read it');
  });
}
