import { test, expect, Page, Route } from '@playwright/test';

// Mocked API, made-up names and text only. The two-person rule itself is proven by the API tests.
const WRITER = { id: '00000000-0000-4000-8000-000000000011', phoneNumber: '+9779800000011', roles: ['CULTURAL_HISTORIAN'] };
const CHECKER = { id: '00000000-0000-4000-8000-000000000012', phoneNumber: '+9779800000012', roles: ['SUPER_ADMIN'] };
const STORY_ID = '00000000-0000-4000-8000-000000000020';
const ASSET_ID = '00000000-0000-4000-8000-000000000030';
const PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=',
  'base64',
);
const SHOTS = process.env.CULTURE_SHOTS;

async function mockApi(page: Page) {
  let user = WRITER;
  let story: Record<string, any> | null = null;
  let state = 'DRAFT';
  let version = 1;
  let published: number | null = null;
  const questions = [
    { id: '00000000-0000-4000-8000-000000000041', textNepali: 'बनावटी पहिलो प्रश्न?', textEnglish: 'Made-up first question?', isActive: true },
    { id: '00000000-0000-4000-8000-000000000042', textNepali: 'बनावटी दोस्रो प्रश्न?', textEnglish: null, isActive: false },
  ];
  const json = (route: Route, body: unknown) => route.fulfill({ json: body });
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc') && !route.request().url().startsWith('blob:')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => json(route, { accessToken: 'mock-token', user }));
  await page.route('**/auth/mfa/status', (route) => json(route, { required: false, verified: true }));
  await page.route('**/cultural/content/**', async (route) => {
    const request = route.request();
    const path = new URL(request.url()).pathname.replace(/^.*\/cultural\/content/, '');
    const body = request.method() === 'POST' ? request.postDataJSON() : null;
    const row = () => ({
      id: STORY_ID, state, title_nepali: story!.titleNepali, title_english: story!.titleEnglish, category: story!.category,
      published_revision: published, published_title_nepali: published ? story!.titleNepali : null, published_at: published ? '2026-01-05T06:00:00.000Z' : null,
    });
    if (path === '/questions') return json(route, { items: questions, currentId: questions[0].id });
    if (path === '/pictures') return json(route, { assetId: ASSET_ID });
    if (path === `/documents/${STORY_ID}/picture`) return route.fulfill({ contentType: 'image/png', body: PNG });
    if (path === '/documents' && body) {
      story = body;
      return json(route, { id: STORY_ID, version });
    }
    if (path === '/documents') {
      const tab = new URL(request.url()).searchParams.get('tab');
      const shown = story && (tab === 'published' ? !!published : tab === 'waiting' ? state === 'REVIEW' : state === 'DRAFT');
      return json(route, { items: shown ? [row()] : [], nextPage: null });
    }
    if (path === `/documents/${STORY_ID}/transition`) {
      expect(body.version).toBe(version);
      state = body.action === 'SUBMIT' ? 'REVIEW' : 'PUBLISHED';
      if (body.action === 'APPROVE') published = 1;
      return json(route, { id: STORY_ID, version: ++version });
    }
    if (path === `/documents/${STORY_ID}`) {
      const s = story!;
      const waiting = state === 'REVIEW';
      const own = user === WRITER;
      return json(route, {
        id: STORY_ID, version, publishedRevision: published, sentBackNote: null, chosenChecker: null,
        revision: {
          revision: 1, state, title_nepali: s.titleNepali, title_english: s.titleEnglish || null, content_nepali: s.contentNepali,
          content_english: s.contentEnglish || null, category: s.category, keywords: [], provenance: s.provenance, told_by: s.toldBy || null,
          relied_on: null, picture_asset_id: s.pictureAssetId ?? null, picture_description: s.pictureDescription ?? null, picture_credit: s.pictureCredit ?? null,
        },
        can: {
          edit: !waiting, send: state === 'DRAFT', approve: waiting && !own, sendBack: waiting, takeDown: state === 'PUBLISHED', chooseChecker: waiting && !own,
        },
        cannotApproveReason: waiting && own ? 'You wrote this, so someone else must check it' : null,
      });
    }
    return json(route, {});
  });
  return { signInAs: (next: typeof WRITER) => (user = next) };
}

async function look(page: Page, name: string) {
  // No sideways scrolling at any width.
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/${name}.png`, fullPage: true });
}

for (const [size, viewport] of [['desktop', { width: 1280, height: 860 }], ['phone', { width: 390, height: 844 }]] as const) {
  test(`write, check by another person, publish (${size})`, async ({ page }) => {
    await page.setViewportSize(viewport);
    const api = await mockApi(page);
    await page.goto('/cultural');
    await expect(page.getByText('No drafts')).toBeVisible();
    await expect(page.getByRole('tab', { name: 'Weekly questions' })).toHaveCount(0);
    await page.getByRole('link', { name: 'New story' }).click();

    const form = page.getByRole('form', { name: 'Story' });
    await form.getByRole('button', { name: 'Send for check' }).click();
    await expect(form.getByRole('alert')).toContainText('Write the title in Nepali');
    await form.getByLabel('Title in Nepali').fill('बनावटी परीक्षण कथा');
    await form.getByLabel('Story in Nepali').fill('यो बनावटी परीक्षण पाठ मात्र हो।\nदोस्रो बनावटी हरफ।');
    // The unsaved text survives a reload of this tab.
    await page.reload();
    await expect(form.getByLabel('Title in Nepali')).toHaveValue('बनावटी परीक्षण कथा');
    await form.getByLabel('Title in English').fill('Made-up test story');
    await form.getByLabel('Category').selectOption('STORY');
    await form.getByLabel('Source').fill('Made-up test source');
    await form.getByLabel('Told by').fill('Test Storyteller');
    await page.getByLabel('Picture file').setInputFiles({ name: 'made-up.png', mimeType: 'image/png', buffer: PNG });
    await form.getByLabel('What is in the picture').fill('A made-up square');
    await form.getByLabel('Who took it, or permission').fill('Test Photographer');
    const preview = page.getByRole('region', { name: 'Phone preview' });
    await expect(preview).toContainText('सुनाउने: Test Storyteller');
    await preview.getByRole('button', { name: 'English' }).click();
    await expect(preview.getByRole('heading', { name: 'Made-up test story' })).toBeVisible();
    await expect(preview).toContainText('Where English is empty, readers see the Nepali.');
    await look(page, `${size}-1-writing`);

    await form.getByRole('button', { name: 'Send for check' }).click();
    await expect(page).toHaveURL(new RegExp(`/cultural/${STORY_ID}$`));
    await expect(page.getByText('You wrote this, so someone else must check it')).toBeVisible();
    await expect(page.getByRole('button', { name: 'Approve and publish' })).toBeDisabled();
    await expect(form.getByLabel('Title in Nepali')).toBeDisabled();
    await look(page, `${size}-2-writer-waiting`);

    api.signInAs(CHECKER);
    await page.goto('/cultural');
    await page.getByRole('tab', { name: 'Waiting for check' }).click();
    await look(page, `${size}-3-list`);
    await page.getByRole('link', { name: /बनावटी परीक्षण कथा/ }).click();
    await expect(page.getByRole('img', { name: 'A made-up square' })).toBeVisible();
    await look(page, `${size}-4-checker`);
    await page.getByRole('button', { name: 'Approve and publish' }).click();
    await page.getByRole('dialog').getByRole('button', { name: 'Publish now' }).click();
    await expect(page.getByRole('status')).toContainText('Published');

    await page.goto('/cultural');
    await page.getByRole('tab', { name: 'Published' }).click();
    await expect(page.getByRole('link', { name: /बनावटी परीक्षण कथा/ })).toBeVisible();
    await page.getByRole('tab', { name: 'Weekly questions' }).click();
    await expect(page.getByRole('list', { name: 'Weekly questions' }).getByRole('listitem')).toHaveCount(2);
    await look(page, `${size}-5-questions`);
    await page.getByRole('button', { name: 'Add question' }).click();
    await expect(page.getByRole('dialog').getByLabel('Question in Nepali')).toBeVisible();
    await look(page, `${size}-6-question-dialog`);
  });
}
