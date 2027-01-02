import { test, expect, type BrowserContext, type Page, type Route } from '@playwright/test';

// PORTAL-109. Mocked API, made-up people and text only.
const ID = '00000000-0000-4000-8000-000000000109';
const json = (route: Route, body: unknown, status = 200) => route.fulfill({ json: body, status });

async function mockApi(context: BrowserContext, role = 'SUPER_ADMIN') {
  const state = { session: true };
  const answer = { accessToken: 'mock-token', user: { id: ID, phoneNumber: '+9779800000109', roles: [role] } };
  await context.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc') ? json(route, []) : route.fallback());
  await context.route('**/auth/refresh', (route) => (state.session ? json(route, answer) : json(route, { message: 'none' }, 401)));
  await context.route('**/auth/logout', (route) => { state.session = false; return json(route, {}); });
  await context.route('**/auth/mfa/status', (route) => json(route, { required: false, verified: true }));
  return state;
}

const drafts = (page: Page) => page.evaluate(() => Object.keys(sessionStorage).filter((key) => key.startsWith('culture-draft:')));
const signOut = async (page: Page) => {
  await page.getByRole('button', { name: 'Account menu' }).click();
  await page.getByRole('menuitem', { name: 'Log out' }).click();
};
async function writeDraft(page: Page) {
  await page.goto('/cultural/new');
  await page.getByLabel('Source').fill('A made-up private interview note');
  await page.getByLabel('Told by').fill('Bina Example');
  await expect.poll(() => drafts(page)).toHaveLength(1);
  await page.evaluate(() => sessionStorage.setItem('another-app:note', 'stays'));
}

test('a chosen sign-out asks once and removes only the portal’s drafts', async ({ page, context }) => {
  await mockApi(context);
  await writeDraft(page);
  await signOut(page);
  const question = page.getByRole('dialog', { name: 'Sign out?' });
  await expect(question).toContainText('Your unsaved story will be deleted');
  await question.getByRole('button', { name: 'Cancel', exact: true }).click();
  expect(await drafts(page)).toHaveLength(1);
  await signOut(page);
  await question.getByRole('button', { name: 'Sign out' }).click();
  await expect(page).toHaveURL(/\/login/);
  expect(await drafts(page)).toEqual([]);
  expect(await page.evaluate(() => sessionStorage.getItem('another-app:note'))).toBe('stays');
});

test('a refused sign-in removes the draft', async ({ page, context }) => {
  const state = await mockApi(context);
  await writeDraft(page);
  state.session = false;
  await page.reload();
  await expect(page).toHaveURL(/\/login/);
  await expect.poll(() => drafts(page)).toEqual([]);
});

test('signing out in another tab asks about this tab’s draft and removes it', async ({ page, context }) => {
  await mockApi(context);
  await writeDraft(page);
  const other = await context.newPage();
  await other.goto('/lookup');
  await signOut(other);
  const question = other.getByRole('dialog', { name: 'Sign out?' });
  await question.getByRole('button', { name: 'Sign out' }).click();
  await expect(page).toHaveURL(/\/login/);
  await expect.poll(() => drafts(page)).toEqual([]);
});

test('a tab that slept through a sign-out and a new sign-in drops the old draft', async ({ page, context }) => {
  await mockApi(context);
  await writeDraft(page);
  await page.evaluate(() => localStorage.setItem('kashyap_chat_outbox_generation', 'a-later-sign-in'));
  await page.reload();
  await expect(page.getByLabel('Told by')).toHaveValue('');
  expect(await drafts(page)).toEqual([]);
});

test('each follow is named, told apart, and older ones can be reached and ended', async ({ page, context }) => {
  await mockApi(context);
  const follow = (n: number, extra: object) => ({
    id: `follow-${n}`, targetType: 'PERSON', branchId: null, generation: null, relationshipGroup: null,
    createdAt: `2026-0${n}-05T06:00:00.000Z`, active: true, personName: null, personId: null, ...extra,
  });
  const ended: string[] = [];
  await context.route('**/notifications/follows**', (route) => {
    const url = new URL(route.request().url());
    if (route.request().method() === 'DELETE') { ended.push(url.pathname.split('/').pop()!); return json(route, { removed: true }); }
    return url.searchParams.get('cursor')
      ? json(route, { items: [follow(1, { personId: 'p-old', personName: { nepali: 'पुरानो', english: 'Oldest Fictional' } })], nextCursor: null })
      : json(route, { items: [
        follow(4, { personId: 'p-arun', personName: { nepali: 'अरुण', english: 'Arun Fictional' } }),
        follow(3, { active: false }),
        follow(2, { active: false }),
      ], nextCursor: 'next' });
  });
  await page.setViewportSize({ width: 360, height: 800 });
  await page.goto('/follows');
  const rows = page.getByRole('listitem').filter({ has: page.getByRole('button', { name: 'Unfollow' }) });
  await expect(rows).toHaveCount(3);
  await expect(page.getByRole('link', { name: 'Arun Fictional' })).toHaveAttribute('href', /\/people\/p-arun/);
  const unseen = rows.filter({ hasText: 'A person you cannot see' });
  await expect(unseen).toHaveCount(2);
  await expect(unseen.first()).toContainText('Mar 2026');
  await expect(unseen.last()).toContainText('Feb 2026');
  await page.getByRole('button', { name: 'Show older follows' }).click();
  await expect(rows).toHaveCount(4);
  const oldest = rows.filter({ hasText: 'Oldest Fictional' });
  for (const target of [oldest.getByRole('link'), oldest.getByRole('button'), unseen.first().getByRole('button')]) {
    expect((await target.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  }
  await oldest.getByRole('button', { name: 'Unfollow' }).click();
  await expect(rows).toHaveCount(3);
  expect(ended).toEqual(['follow-1']);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
});

test('a saved branch change is said to be saved; a refused one keeps what was typed', async ({ page, context }) => {
  await mockApi(context);
  const branch = { id: 'branch-1', code: 'EAST', nameNepali: 'पूर्व', nameEnglish: 'East', description: null, moolGhar: null, kuldevata: null, version: 1 };
  let saved = false, refuse = true;
  await context.route('**/admin/branches**', (route) => {
    const path = new URL(route.request().url()).pathname;
    if (route.request().method() === 'PATCH') {
      if (refuse) return json(route, { message: 'A made-up refusal' }, 400);
      saved = true;
      return json(route, { ...branch, ...route.request().postDataJSON(), version: 2 });
    }
    if (saved) return json(route, { message: 'unavailable' }, 503);
    if (path.endsWith('/history')) return json(route, { items: [], nextBefore: null });
    if (path.endsWith('/generations')) return json(route, []);
    return json(route, { items: [branch], nextAfter: null });
  });
  await page.goto('/branches');
  await page.getByRole('button', { name: /Manage branch/ }).click();
  await page.getByLabel('English name').fill('East relatives');
  await page.getByLabel('Change reason').fill('A made-up reason for the change');
  await page.getByRole('button', { name: 'Save changes' }).click();
  await expect(page.getByText('A made-up refusal')).toBeVisible();
  await expect(page.getByLabel('English name')).toHaveValue('East relatives');
  await expect(page.getByLabel('Change reason')).toHaveValue('A made-up reason for the change');
  refuse = false;
  await page.getByRole('button', { name: 'Save changes' }).click();
  await expect(page.getByText('Saved. The lists could not be read again.', { exact: false })).toBeVisible();
  await expect(page.getByLabel('English name')).toHaveValue('East relatives');
  await expect(page.getByText('unavailable')).toHaveCount(0);
});

test('a saved weekly question closes its form even when the list cannot be read again', async ({ page, context }) => {
  await mockApi(context);
  let saved = false;
  await context.route('**/cultural/content/**', (route) => {
    if (route.request().method() === 'POST') { saved = true; return json(route, {}); }
    if (!route.request().url().includes('/questions')) return json(route, { items: [], nextPage: null });
    return saved ? json(route, { message: 'unavailable' }, 503) : json(route, { items: [], currentId: null });
  });
  await page.goto('/cultural');
  await page.getByRole('tab', { name: 'Weekly questions' }).click();
  await page.getByRole('button', { name: 'Add question' }).click();
  await page.getByLabel('Question in Nepali').fill('बनावटी प्रश्न?');
  await page.getByRole('button', { name: 'Save question' }).click();
  await expect(page.getByText('Saved. The list could not be read again.', { exact: false })).toBeVisible();
  await expect(page.getByRole('dialog')).toHaveCount(0);
});

test('a saved story is said to be saved when it cannot be read again', async ({ page, context }) => {
  await mockApi(context);
  const detail = {
    id: 'story-1', family: null, version: 1, publishedRevision: null, sentBackNote: null, chosenChecker: null, cannotApproveReason: null,
    can: { edit: true, send: true, approve: false, sendBack: false, takeDown: false, chooseChecker: false },
    revision: { revision: 1, state: 'DRAFT', title_nepali: 'बनावटी', title_english: 'Made-up', content_nepali: 'कथा', content_english: null,
      category: 'STORY', keywords: [], provenance: 'A made-up book', told_by: null, relied_on: null, picture_asset_id: null,
      picture_description: null, picture_credit: null },
  };
  let saved = false;
  await context.route('**/cultural/content/documents/story-1**', (route) => {
    if (route.request().method() === 'POST') { saved = true; return json(route, { id: 'story-1', version: 2 }); }
    return saved ? json(route, { message: 'unavailable' }, 503) : json(route, detail);
  });
  await page.goto('/cultural/story-1');
  await page.getByLabel('Told by').fill('Bina Example');
  await page.getByRole('button', { name: 'Save draft' }).click();
  await expect(page.getByText('Saved. The page could not be read again.', { exact: false })).toBeVisible();
  await expect(page.getByLabel('Told by')).toHaveValue('Bina Example');
  expect(await drafts(page)).toEqual([]);
});

test('a field’s help is the control’s description', async ({ page, context }) => {
  await mockApi(context);
  await page.goto('/lookup');
  await expect(page.getByLabel('Record ID')).toHaveAccessibleDescription(/36-character ID/);
});
