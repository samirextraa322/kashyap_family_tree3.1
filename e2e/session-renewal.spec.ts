import { test, expect, Page } from '@playwright/test';

// Mocked API: these check what the portal does when its 15 minute access token runs out.
const user = { id: '00000000-0000-4000-8000-000000000099', phoneNumber: '+9779800000001', roles: ['SUPER_ADMIN'] };
const json = (body: unknown, status = 200) => ({ status, contentType: 'application/json', body: JSON.stringify(body) });

async function signedIn(page: Page, refresh: (call: number) => { status: number; body: unknown }) {
  const seen = { refreshes: 0, searches: [] as string[] };
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill(json([]))
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => {
    const answer = refresh(++seen.refreshes);
    return route.fulfill(json(answer.body, answer.status));
  });
  await page.route('**/auth/mfa/status', (route) => route.fulfill(json({ required: false, verified: true })));
  await page.route('**/genealogy/search**', (route) => {
    const auth = route.request().headers().authorization ?? '';
    seen.searches.push(auth);
    return route.fulfill(
      auth === 'Bearer expired-token'
        ? json({ message: 'Unauthorized' }, 401)
        : json({ items: [], total: 37, page: 1, limit: 15 }),
    );
  });
  await page.addInitScript((u) => {
    localStorage.setItem('kashyap_admin_access_token', 'expired-token');
    localStorage.setItem('kashyap_admin_user', JSON.stringify(u));
  }, user);
  return seen;
}

test('a 401 renews the session once and sends the request again', async ({ page }) => {
  const seen = await signedIn(page, (call) => ({
    status: 200,
    body: { accessToken: call === 1 ? 'expired-token' : 'fresh-token', user },
  }));
  await page.goto('/people');
  await expect.poll(() => seen.searches.at(-1)).toBe('Bearer fresh-token');
  // One renewal on page load, then exactly one shared by every request that met a 401.
  expect(seen.refreshes).toBe(2);
  await expect(page).toHaveURL(/\/people$/);
});

test('a session that cannot be renewed goes to sign-in and remembers the page', async ({ page }) => {
  const seen = await signedIn(page, (call) =>
    call === 1
      ? { status: 200, body: { accessToken: 'expired-token', user } }
      : { status: 401, body: { message: 'Session ended' } },
  );
  await page.goto('/people');
  await expect(page).toHaveURL(/\/login\?expired=1&next=%2Fpeople$/);
  await expect(page.getByText('Please sign in again.', { exact: false })).toBeVisible();
  expect(seen.refreshes).toBeGreaterThanOrEqual(2);
});
