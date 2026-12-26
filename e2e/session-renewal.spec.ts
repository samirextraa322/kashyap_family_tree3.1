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

test('a 503 on refresh keeps the admin on the page, shows a notice, and recovers without reload', async ({ page }) => {
  let down = true;
  let unauthSearches = 0;
  let refreshes = 0;
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill(json([]))
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => {
    refreshes++;
    return down
      ? route.fulfill(json({ message: 'Service Unavailable' }, 503))
      : route.fulfill(json({ accessToken: 'recovered-token', user }));
  });
  await page.route('**/auth/mfa/status', (route) => route.fulfill(json({ required: false, verified: true })));
  await page.route('**/genealogy/search**', (route) => {
    const auth = route.request().headers().authorization ?? '';
    if (!auth) unauthSearches++;
    return route.fulfill(
      auth === 'Bearer recovered-token'
        ? json({
            items: [
              {
                id: '00000000-0000-4000-8000-000000000101',
                primaryNameNepali: 'राम कश्यप',
                primaryNameEnglish: 'Ram Kashyap',
                gender: 'MALE',
                livingStatus: 'LIVING',
                generation: 1,
                branchId: '00000000-0000-4000-8000-000000000201',
              },
            ],
            total: 1,
            page: 1,
            limit: 15,
          })
        : json({ message: 'Unauthorized' }, 401),
    );
  });
  await page.addInitScript((u) => {
    localStorage.setItem('kashyap_admin_user', JSON.stringify(u));
  }, user);

  await page.goto('/people');
  const notice = page.getByRole('status').filter({ hasText: 'Cannot reach the server. Trying again…' });
  await expect(notice).toBeVisible();
  await expect(page).toHaveURL(/\/people$/);
  expect(unauthSearches).toBe(0);

  await page.reload();
  await expect(notice).toBeVisible();
  await expect(page).toHaveURL(/\/people$/);
  expect(unauthSearches).toBe(0);

  down = false;
  await expect(page.getByRole('link', { name: /Ram Kashyap/ })).toBeVisible({ timeout: 15000 });
  await expect(notice).toHaveCount(0);
  await expect(page).toHaveURL(/\/people$/);
  expect(refreshes).toBeGreaterThanOrEqual(3);
  expect(unauthSearches).toBe(0);
});

test('a reconnecting tab recovers immediately when another tab broadcasts a refreshed token', async ({ page }) => {
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill(json([]))
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => route.fulfill(json({ message: 'Service Unavailable' }, 503)));
  await page.route('**/auth/mfa/status', (route) => route.fulfill(json({ required: false, verified: true })));
  await page.route('**/genealogy/search**', (route) =>
    route.fulfill(
      route.request().headers().authorization === 'Bearer peer-token'
        ? json({
            items: [
              {
                id: '00000000-0000-4000-8000-000000000102',
                primaryNameNepali: 'सीता कश्यप',
                primaryNameEnglish: 'Sita Kashyap',
                gender: 'FEMALE',
                livingStatus: 'LIVING',
                generation: 2,
                branchId: '00000000-0000-4000-8000-000000000201',
              },
            ],
            total: 1,
            page: 1,
            limit: 15,
          })
        : json({ message: 'Unauthorized' }, 401),
    ),
  );
  await page.addInitScript((u) => {
    localStorage.setItem('kashyap_admin_user', JSON.stringify(u));
    localStorage.setItem('kashyap_chat_outbox_generation', 'gen-test');
  }, user);

  await page.goto('/people');
  const notice = page.getByRole('status').filter({ hasText: 'Cannot reach the server. Trying again…' });
  await expect(notice).toBeVisible();
  await expect(page).toHaveURL(/\/people$/);

  await page.evaluate((u) => {
    const channel = new BroadcastChannel('kashyap_auth_channel');
    channel.postMessage({
      type: 'TOKEN_REFRESHED',
      accessToken: 'peer-token',
      user: u,
      refreshedAt: Date.now(),
      generation: 'gen-test',
    });
    channel.close();
  }, user);

  await expect(page.getByRole('link', { name: /Sita Kashyap/ })).toBeVisible({ timeout: 5000 });
  await expect(notice).toHaveCount(0);
  await expect(page).toHaveURL(/\/people$/);
});
