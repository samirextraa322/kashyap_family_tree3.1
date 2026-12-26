import { test, expect, type Page } from '@playwright/test';

// Mocked API: repairs after the four-person review. Fictional data only.
const user = { id: '00000000-0000-4000-8000-000000000099', phoneNumber: '+9779800000001', roles: ['SUPER_ADMIN'] };
const T = '2026-01-01T00:00:00.000Z';

async function signIn(page: Page) {
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => route.fulfill({ json: { accessToken: 'mock-token', user } }));
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
}

test('reported events and photos are in the menu, and a photo is removed only after a yes', async ({ page }) => {
  await signIn(page);
  const decided: string[] = [];
  const item = (id: string, targetType: string) => ({
    id, targetType, targetId: id, eventId: 'e-1', eventTitle: 'Fictional gathering', reason: `Reason ${id}`,
    status: 'OPEN', reviewNotes: null, createdAt: T, reviewedAt: null,
  });
  await page.route('**/calendar/content-reports?**', (route) =>
    route.fulfill({ json: { items: [item('r-photo', 'EVENT_PHOTO'), item('r-event', 'EVENT')] } }),
  );
  await page.route('**/calendar/content-reports/*/resolve', (route) => {
    decided.push(route.request().url().split('/').at(-2)!);
    return route.fulfill({ json: { id: 'r', status: 'ACTIONED' } });
  });
  await page.goto('/reports');
  await expect(page.getByRole('link', { name: 'Event reports' }).first()).toHaveAttribute('href', '/reports');
  await expect(page.getByText('only closes this report')).toHaveCount(1);
  await page.getByRole('button', { name: 'Remove photo' }).click();
  const question = page.getByRole('dialog', { name: 'Remove this photo?' });
  await expect(question).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(question).toHaveCount(0);
  expect(decided).toEqual([]);
  await page.getByRole('button', { name: 'Remove photo' }).click();
  await page.getByRole('button', { name: 'Yes, remove' }).click();
  await expect(page.getByText('Report handled.')).toBeVisible();
  expect(decided).toEqual(['r-photo']);
});

test('every pair of possible duplicates can be reached', async ({ page }) => {
  await signIn(page);
  const asked: string[] = [];
  const person = (id: string) => ({ id, primaryNameNepali: `काल्पनिक ${id}`, primaryNameEnglish: `Fictional ${id}`, generation: 4 });
  await page.route('**/genealogy/duplicates/**', (route) => {
    const url = new URL(route.request().url());
    if (!url.searchParams.has('page')) return route.fulfill({ status: 404, json: { message: 'none' } });
    const at = url.searchParams.get('page')!;
    asked.push(at);
    const from = at === '1' ? 0 : 15;
    return route.fulfill({
      json: {
        total: 17, page: Number(at), limit: 15,
        items: Array.from({ length: at === '1' ? 15 : 2 }, (_, i) => ({
          id: `d-${from + i}`, status: 'DETECTED', confidenceScore: 0.9, detectionSignals: { nameSimilarity: 1 },
          personAId: `a${from + i}`, personBId: `b${from + i}`, personA: person(`a${from + i}`), personB: person(`b${from + i}`),
          createdAt: T,
        })),
      },
    });
  });
  await page.goto('/duplicates');
  await expect(page.getByText('Pairs to check (17)')).toBeVisible();
  const pages = page.getByRole('navigation', { name: 'Pages of pairs' });
  await expect(pages.getByRole('button', { name: 'Previous' })).toBeDisabled();
  await pages.getByRole('button', { name: 'Next' }).click();
  await expect(pages.getByText('Page 2 of 2')).toBeVisible();
  await expect(pages.getByRole('button', { name: 'Next' })).toBeDisabled();
  expect(asked).toContain('2');
});

test('choosing the filter already chosen while the list loads does not leave it loading for ever', async ({ page }) => {
  await signIn(page);
  let release = () => {};
  const held = new Promise<void>((resolve) => { release = resolve; });
  await page.route('**/genealogy/duplicates/**', async (route) => {
    if (!new URL(route.request().url()).searchParams.has('page')) return route.fulfill({ status: 404, json: { message: 'none' } });
    await held;
    const person = (id: string) => ({ id, primaryNameNepali: 'काल्पनिक', primaryNameEnglish: `Fictional ${id}`, generation: 4 });
    return route.fulfill({
      json: {
        total: 1, page: 1, limit: 15,
        items: [{ id: 'd-1', status: 'DETECTED', confidenceScore: 0.9, detectionSignals: { nameSimilarity: 1 },
          personAId: 'a', personBId: 'b', personA: person('a'), personB: person('b'), createdAt: T }],
      },
    });
  });
  const asked = page.waitForRequest((request) => request.url().includes('/genealogy/duplicates/candidates'));
  await page.goto('/duplicates');
  await asked;
  await page.getByLabel('Filter duplicate status').selectOption('DETECTED');
  release();
  await expect(page.getByText('Pairs to check (1)')).toBeVisible();
});

test('a claim is found by name', async ({ page }) => {
  await signIn(page);
  const claim = (id: string, name: string) => ({
    id, status: 'PENDING_TIER1', claimantName: `Asker ${id}`, createdAt: T, updatedAt: T, version: 1, evidence: [],
    targetPerson: { id: `p-${id}`, primaryNameNepali: name, primaryNameEnglish: `Fictional ${id}` },
  });
  await page.route('**/claims**', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc') && !route.request().url().includes('dispute')
      ? route.fulfill({ json: [claim('one', 'सीता काल्पनिक'), claim('two', 'हरि काल्पनिक')] })
      : route.fallback(),
  );
  await page.goto('/claims');
  await expect(page.getByText('2 waiting · 2 listed')).toBeVisible();
  const search = page.getByRole('searchbox', { name: 'Search by name' });
  await search.fill('  हरि ');
  await expect(page.getByText('1 waiting · 1 listed')).toBeVisible();
  await search.fill('nobody at all');
  await expect(page.getByText('Nobody in this list matches “nobody at all”.')).toBeVisible();
});
