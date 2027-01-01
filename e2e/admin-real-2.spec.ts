import { test, expect, Page } from '@playwright/test';

async function signIn(page: Page, role = 'SUPER_ADMIN') {
  const user = { id: '00000000-0000-4000-8000-000000000099', phoneNumber: null, email: 'helper@example.test', roles: [role] };
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => route.fulfill({ json: { accessToken: 'mock-token', user } }));
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
  await page.route('**/families/mine', (route) => route.fulfill({ json: { families: [], canStartFamily: false } }));
  await page.route('**/audit/delivery/recovery*', (route) => route.fulfill({ status: 503, json: { message: 'Unavailable' } }));
  await page.route('**/audit/delivery/pushes*', (route) => route.fulfill({ status: 503, json: { message: 'Unavailable' } }));
  await page.route('**/audit/delivery', (route) => route.fulfill({ status: 503, json: { message: 'Unavailable' } }));
  await page.route('**/calendar/recurrences*', (route) => route.fulfill({ json: { items: [], nextAfter: null } }));
  await page.route('**/calendar/period*', (route) => route.fulfill({ json: { items: [], days: [], nextAfter: null } }));
  await page.route('**/calendar/browse*', (route) => route.fulfill({ json: { items: [], nextCursor: null } }));
  await page.route('**/analytics/how-it-is-going', (route) => route.fulfill({ status: 404, json: { message: 'Not found' } }));
  return user;
}

test('branch verifier can sign in at the normal login page and only sees permitted links', async ({ page }) => {
  let verified = false;
  const verifier = { id: '00000000-0000-4000-8000-000000000077', phoneNumber: '+9779800000001', roles: ['BRANCH_VERIFIER'] };
  await page.route('**/auth/email/request', (route) =>
    route.fulfill({ json: { otpSessionId: 's1', cooldownSeconds: 60 } }),
  );
  await page.route('**/auth/otp/request', (route) =>
    route.fulfill({ json: { otpSessionId: 's1', cooldownSeconds: 60 } }),
  );
  await page.route('**/auth/email/verify', (route) => {
    verified = true;
    return route.fulfill({ json: { accessToken: 'mock-token', user: verifier } });
  });
  await page.route('**/auth/otp/verify', (route) => {
    verified = true;
    return route.fulfill({ json: { accessToken: 'mock-token', user: verifier } });
  });
  await page.route('**/auth/refresh', (route) =>
    verified
      ? route.fulfill({ json: { accessToken: 'mock-token', user: verifier } })
      : route.fulfill({ status: 401, json: { message: 'Unauthorized' } }),
  );
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
  await page.route('**/families/mine', (route) => route.fulfill({ json: { families: [], canStartFamily: false } }));
  await page.route('**/audit/attention', (route) => route.fulfill({ json: { items: [], generatedAt: new Date().toISOString() } }));

  await page.goto('/login');
  const emailInput = page.locator('#login-phone');
  const isEmail = (await emailInput.getAttribute('type')) === 'email';
  await emailInput.fill(isEmail ? 'verifier@example.test' : '9800000001');
  await page.getByRole('button', { name: 'Send code' }).click();
  await page.locator('#login-otp').fill('123456');
  await page.getByRole('button', { name: 'Verify and sign in' }).click();
  await page.waitForURL('**/');
  await expect(page.getByText('Access denied')).toHaveCount(0);
  await expect(page.getByRole('link', { name: 'Claims', exact: true })).toBeVisible();
  await expect(page.getByRole('link', { name: 'Missing details', exact: true })).toBeVisible();
  for (const hidden of ['Members', 'Settings', 'Audit history', 'Media operations', 'Imports']) {
    await expect(page.getByRole('link', { name: hidden, exact: true })).toHaveCount(0);
  }
});

test('signed-out visit to a protected page goes to sign-in with next param', async ({ page }) => {
  await page.route('**/auth/refresh', (route) => route.fulfill({ status: 401, json: { message: 'Unauthorized' } }));
  await page.goto('/settings');
  await page.waitForURL('**/login?next=%2Fsettings');
  await expect(page.getByRole('heading', { name: 'Bansaj' })).toBeVisible();
});

test('IdWithCopy hides raw UUID and shows Copy ID button', async ({ page }) => {
  await signIn(page);
  const rawId = '11111111-2222-4333-8444-555555555555';
  await page.route(/:\d+\/audit\?/, (route) =>
    route.fulfill({
      json: {
        items: [{
          id: rawId,
          createdAt: '2026-01-01T00:00:00.000Z',
          action: 'GENEALOGY_UPDATE_PERSON',
          entityType: 'person',
          entityId: rawId,
          actorName: 'Fictional Super Volunteer',
          actorRole: 'SUPER_ADMIN',
          currentRecordHash: 'abcdef',
        }],
        nextCursor: null,
      },
    }),
  );
  await page.goto('/audit');
  await expect(page.getByText('Fictional Super Volunteer').filter({ visible: true }).first()).toBeVisible();
  await expect(page.locator('#main-content').getByText('Super Admin', { exact: true }).filter({ visible: true }).first()).toBeVisible();
  await expect(page.getByRole('button', { name: 'Copy ID' })).toBeVisible();
  await expect(page.getByText(rawId)).toHaveCount(0);
});

test('Calendar page opens with events and hides annual reminders behind a button', async ({ page }) => {
  await signIn(page);
  await page.route('**/calendar/events*', (route) =>
    route.fulfill({
      json: [{
        id: 'e1',
        title: 'Fictional Gathering',
        eventType: 'GENERAL_EVENT',
        audienceScope: 'COMMUNITY',
        lifecycleState: 'ACTIVE',
        version: 1,
        startsAt: '2026-05-01T04:00:00.000Z',
      }],
    }),
  );
  await page.route('**/calendar/recurrences*', (route) => route.fulfill({ json: { items: [], nextAfter: null } }));
  await page.goto('/calendar');
  await expect(page.getByText('Fictional Gathering')).toBeVisible();
  await expect(page.getByRole('region', { name: 'Annual recurring reminders' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Annual reminders' }).click();
  await expect(page.getByRole('region', { name: 'Annual recurring reminders' })).toBeVisible();
});

test('Not joined yet shows invite date, status and Send again link', async ({ page }) => {
  await signIn(page);
  await page.route(/:\d+\/admin\/not-joined$/, (route) =>
    route.fulfill({
      json: {
        total: 2,
        items: [
          { id: 'p1', name: 'Invited Relative', generation: 2, branchName: 'Kaski Branch', lastInvitedAt: '2026-01-02T00:00:00.000Z', lastInvitedStatus: 'PENDING', inviteCount: 2 },
          { id: 'p2', name: 'Fresh Relative', generation: 3, branchName: 'Kaski Branch', lastInvitedAt: null, lastInvitedStatus: null, inviteCount: 0 },
        ],
      },
    }),
  );
  await page.goto('/not-joined');
  await expect(page.getByText('Invited — waiting')).toBeVisible();
  await expect(page.getByText(/Last invited.*\(2 times\)/)).toBeVisible();
  await expect(page.getByRole('link', { name: 'Send again' })).toHaveAttribute('href', '/people/p1?tab=invitation');
  await expect(page.getByRole('link', { name: 'Invite', exact: true })).toHaveAttribute('href', '/people/p2?tab=invitation');
});

test('Missing details page shows counts, badges and links to people', async ({ page }) => {
  await signIn(page);
  await page.route(/:\d+\/admin\/missing-details(\?.*)?$/, (route) =>
    route.fulfill({
      json: {
        total: 1,
        counts: { birth: 1, photo: 1, parents: 0 },
        branches: [{ id: 'b1', name: 'Kaski Branch' }],
        items: [{ id: 'p9', name: 'Missing Info Person', generation: 2, branchId: 'b1', branchName: 'Kaski Branch', missing: ['birth', 'photo'] }],
      },
    }),
  );
  await page.goto('/missing-details');
  await expect(page.getByRole('button', { name: 'No birth date (1)' })).toBeVisible();
  await expect(page.getByRole('link', { name: /Missing Info Person/ })).toHaveAttribute('href', '/people/p9');
  await expect(page.getByText('No birth date', { exact: true })).toBeVisible();
  await expect(page.getByText('No photo', { exact: true })).toBeVisible();
});

test('Duplicate suggestions explain why and place weak matches last', async ({ page }) => {
  await signIn(page);
  await page.route('**/genealogy/duplicates/candidates?*', (route) =>
    route.fulfill({
      json: {
        total: 2,
        items: [
          {
            id: 'd-weak',
            personAId: 'a1', personBId: 'b1',
            personA: { id: 'a1', primaryNameNepali: 'कमजोर क' },
            personB: { id: 'b1', primaryNameNepali: 'कमजोर ख' },
            confidenceScore: 0.55,
            status: 'DETECTED',
            detectionSignals: { nameSimilarity: 0.09, sharedParentsCount: 0, sameBranch: true, reasons: [] },
          },
          {
            id: 'd-strong',
            personAId: 'a2', personBId: 'b2',
            personA: { id: 'a2', primaryNameNepali: 'बलियो क' },
            personB: { id: 'b2', primaryNameNepali: 'बलियो ख' },
            confidenceScore: 0.92,
            status: 'DETECTED',
            detectionSignals: { nameSimilarity: 0.95, sharedParentsCount: 2, birthYearDiff: 0, sameBranch: true, reasons: [] },
          },
        ],
      },
    }),
  );
  await page.route('**/genealogy/duplicates/compare?*', (route) =>
    route.fulfill({
      json: {
        personA: { id: 'a2', primaryNameNepali: 'बलियो क', version: 1, parents: [], spouses: [], children: [] },
        personB: { id: 'b2', primaryNameNepali: 'बलियो ख', version: 1, parents: [], spouses: [], children: [] },
      },
    }),
  );
  await page.goto('/duplicates');
  await expect(page.getByText('Weak matches (1)')).toBeVisible();
  await expect(page.getByText('Same name · Same parents · Same birth year · Same branch').filter({ visible: true }).first()).toBeVisible();
  const queueButtons = page.locator('button[aria-current]');
  await expect(queueButtons.first()).toContainText('बलियो क');
});
