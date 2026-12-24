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

test('the people list names the branch in English', async ({ page }) => {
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
});

test('a member with no name shows the email once', async ({ page }) => {
  await signIn(page);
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

test('verifying a marriage says who will see whom, and can be backed out', async ({ page }) => {
  await signIn(page);
  let verified = 0;
  await page.route('**/admin/marriages/waiting', (route) =>
    route.fulfill({
      json: {
        items: [{
          people: [{ id: 'a', name: 'Fictional One', generation: 3 }, { id: 'b', name: 'Fictional Two', generation: 3 }],
          status: 'CURRENT', marriageDateBs: null, addedAt: '2026-01-01T00:00:00.000Z', disputed: false,
        }],
        total: 1,
      },
    }),
  );
  await page.route('**/admin/marriages/a/b/verify', (route) => {
    verified += 1;
    return route.fulfill({ json: {} });
  });
  await page.goto('/marriages');
  await page.getByRole('button', { name: 'Verify the marriage of Fictional One and Fictional Two' }).click();
  await expect(page.getByRole('dialog')).toContainText('will see each other');
  await page.getByRole('button', { name: 'Cancel', exact: true }).click();
  expect(verified).toBe(0);
  await page.getByRole('button', { name: 'Verify the marriage of Fictional One and Fictional Two' }).click();
  await page.getByRole('button', { name: 'Yes, verify' }).click();
  await expect(page.getByText('The marriage of Fictional One and Fictional Two is verified.')).toBeVisible();
  expect(verified).toBe(1);
});

test('rejecting a claim asks first and names the person', async ({ page }) => {
  await signIn(page);
  let decisions = 0;
  await page.route(/:\d+\/claims\?/, (route) =>
    route.request().resourceType() === 'document'
      ? route.fallback()
      : route.fulfill({
          json: [{
            id: 'c1', status: 'PENDING_TIER1', claimantName: 'Fictional Asker', resubmissionCount: 0, version: 1,
            createdAt: '2026-01-01T00:00:00.000Z', evidenceAttachments: [], relationshipDescription: 'Made up',
            targetPerson: { id: 'p1', primaryNameNepali: 'काल्पनिक', primaryNameEnglish: 'Fictional Record' },
          }],
        }),
  );
  await page.route('**/claims/c1/tier1-review', (route) => {
    decisions += 1;
    return route.fulfill({ json: {} });
  });
  await page.goto('/claims');
  await page.getByRole('button', { name: /Fictional Asker/ }).click();
  await page.getByRole('button', { name: 'Reject', exact: true }).click();
  await expect(page.getByRole('dialog')).toContainText('Fictional Record');
  await page.getByRole('button', { name: 'Cancel', exact: true }).click();
  expect(decisions).toBe(0);
});

test('a branch admin is not offered pages that would refuse them', async ({ page }) => {
  await signIn(page, 'BRANCH_ADMIN');
  await page.goto('/audit');
  await expect(page.getByText('Only a Super Admin or Central Admin can see the audit history.')).toBeVisible();
  for (const name of ['Audit history', 'Media operations', 'Settings']) {
    await expect(page.getByRole('link', { name, exact: true })).toHaveCount(0);
  }
});

test('claims that need an answer come first and are counted', async ({ page }) => {
  await signIn(page);
  const claim = (id: string, status: string, name: string) => ({
    id, status, claimantName: name, resubmissionCount: 0, version: 1, createdAt: '2026-01-01T00:00:00.000Z',
    evidenceAttachments: [], targetPerson: { id, primaryNameNepali: 'काल्पनिक', primaryNameEnglish: name },
  });
  await page.route(/:\d+\/claims\?/, (route) =>
    route.fulfill({ json: [claim('c1', 'APPROVED', 'Done Person'), claim('c2', 'PENDING_TIER1', 'Waiting Person')] }),
  );
  await page.goto('/claims');
  await expect(page.getByText('1 waiting · 2 listed')).toBeVisible();
  await expect(page.getByRole('button', { name: /Asked by/ }).first()).toContainText('Waiting Person');
});
