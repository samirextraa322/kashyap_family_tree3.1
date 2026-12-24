import { test, expect, Page } from '@playwright/test';

// Found by using the portal against a real server. The API is mocked here.
async function signIn(page: Page, role = 'SUPER_ADMIN') {
  const user = { id: '00000000-0000-4000-8000-000000000099', phoneNumber: null, roles: [role] };
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => route.fulfill({ json: { accessToken: 'mock-token', user } }));
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
  return user;
}

test('the map opens for an admin who has saved no location', async ({ page }) => {
  await signIn(page);
  await page.route('**/map/households*', (route) => route.fulfill({ json: { success: true, data: [] } }));
  // The server answers "nothing" with an empty body.
  await page.route('**/map/mine', (route) => route.fulfill({ status: 200, body: '' }));
  await page.goto('/map');
  await expect(page.getByText('No locations are shared with you')).toBeVisible();
  await expect(page.getByText('Map request failed')).toHaveCount(0);
});

test('the people list and the members list read plainly', async ({ page }) => {
  await signIn(page);
  await page.route('**/genealogy/branches', (route) =>
    route.fulfill({ json: [{ id: 'b1', code: 'KASKI', nameNepali: 'कास्की शाखा', nameEnglish: 'Kaski Branch' }] }),
  );
  await page.route('**/genealogy/search*', (route) =>
    route.fulfill({
      json: {
        items: [{ id: 'p1', primaryNameNepali: 'काल्पनिक', primaryNameEnglish: 'Fictional Person', gender: 'MALE', livingStatus: 'LIVING', branchId: 'b1', branchName: 'कास्की शाखा' }],
        total: 1, page: 1, pageSize: 20,
      },
    }),
  );
  await page.goto('/people');
  await expect(page.getByRole('cell', { name: 'Kaski Branch' })).toBeVisible();

  await page.route('**/admin/members?*', (route) =>
    route.fulfill({
      json: {
        items: [{ id: 'u1', name: null, email: 'fi***@example.test', phone: null, status: 'ACTIVE', roles: [] }],
        total: 1, page: 1, pageSize: 20,
      },
    }),
  );
  await page.goto('/members');
  await expect(page.getByRole('button', { name: /fi\*\*\*@example\.test/ })).toBeVisible();
  await expect(page.getByText('fi***@example.test')).toHaveCount(1);
});
