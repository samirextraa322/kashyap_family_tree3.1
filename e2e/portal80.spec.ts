import { test, expect, type Page } from '@playwright/test';

// Mocked API: the reports and devices pages with something in them. Fictional data only.
const user = { id: '00000000-0000-4000-8000-000000000099', phoneNumber: '+9779800000001', roles: ['SUPER_ADMIN'] };
const T = '2026-01-01T00:00:00.000Z';
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64');
const shot = async (page: Page, name: string) => {
  if (process.env.PORTAL_PICTURES) await page.screenshot({ path: `${process.env.PORTAL_PICTURES}/${name}.png`, fullPage: true });
};

async function signIn(page: Page) {
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => route.fulfill({ json: { accessToken: 'mock-token', user } }));
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
}

async function reports(page: Page) {
  const item = (id: string, targetType: string) => ({
    id, targetType, targetId: `photo-${id}`, eventId: 'e-1', eventTitle: 'Fictional gathering', reason: `Reason ${id}`,
    status: 'OPEN', reviewNotes: null, createdAt: T, reviewedAt: null,
  });
  await page.route('**/calendar/content-reports?**', (route) =>
    route.fulfill({ json: { items: [item('one', 'EVENT_PHOTO'), item('two', 'EVENT')] } }),
  );
}

test('a reported photo can be looked at before deciding, and only when asked for', async ({ page }) => {
  await signIn(page);
  await reports(page);
  const asked: string[] = [];
  await page.route('**/calendar/events/*/photos/*', (route) => {
    asked.push(new URL(route.request().url()).pathname);
    return route.fulfill({ contentType: 'image/png', body: PNG });
  });
  await page.setViewportSize({ width: 360, height: 800 });
  await page.goto('/reports');
  const look = page.getByRole('button', { name: 'Look at the photo' });
  await expect(look).toHaveCount(1);
  expect(asked).toEqual([]);
  await look.click();
  await expect(page.getByAltText('The reported photo')).toBeVisible();
  expect(asked).toEqual(['/calendar/events/e-1/photos/photo-one']);
  await shot(page, 'reports-photo-360');
  await page.getByRole('button', { name: 'Hide photo' }).click();
  await expect(page.getByAltText('The reported photo')).toHaveCount(0);
});

test('a photo this account may not open says so and does not blame the internet', async ({ page }) => {
  await signIn(page);
  await reports(page);
  await page.route('**/calendar/events/*/photos/*', (route) => route.fulfill({ status: 404, json: { message: 'Not found' } }));
  await page.goto('/reports');
  await page.getByRole('button', { name: 'Look at the photo' }).click();
  await expect(page.getByText('Your account cannot open this photo, or it is already gone.')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Remove photo' })).toBeEnabled();
});

test('a decision that failed is not called a list that could not load', async ({ page }) => {
  await signIn(page);
  await reports(page);
  await page.route('**/calendar/content-reports/*/resolve', (route) =>
    route.fulfill({ status: 403, json: { message: 'You sent this report, so someone else has to decide it.' } }),
  );
  await page.goto('/reports');
  await page.getByRole('button', { name: 'Mark handled' }).click();
  await expect(page.getByText('You sent this report, so someone else has to decide it.')).toBeVisible();
  await expect(page.getByText('Could not load reports')).toHaveCount(0);
  await expect(page.getByText('Reason two')).toBeVisible();
  await shot(page, 'reports-not-done-1280');
});

test('older devices join the list, and stay when the next ones cannot be loaded', async ({ page }) => {
  await signIn(page);
  const device = (id: string, isCurrent = false) => ({ id, platform: 'android', label: `Fictional phone ${id}`, createdAt: T, expiresAt: T, isCurrent });
  let broken = false;
  await page.route('**/auth/sessions**', (route) => {
    const cursor = new URL(route.request().url()).searchParams.get('cursor');
    if (!cursor) return route.fulfill({ json: { items: [device('A', true), device('B')], nextCursor: 'c1' } });
    if (broken) return route.fulfill({ status: 500, json: {} });
    broken = true;
    return route.fulfill({ json: { items: [device('B'), device('C')], nextCursor: 'c2' } });
  });
  await page.setViewportSize({ width: 360, height: 800 });
  await page.goto('/devices');
  await expect(page.getByText('This device', { exact: true })).toBeVisible();
  await shot(page, 'devices-360');
  const more = page.getByRole('button', { name: 'Show more devices' });
  await more.click();
  await expect(page.getByText('Fictional phone C')).toBeVisible();
  await expect(page.getByText('Fictional phone B')).toHaveCount(1);
  await more.click();
  await expect(page.getByText('The older devices could not be loaded.')).toBeVisible();
  await expect(page.getByText('This device', { exact: true })).toBeVisible();
  await expect(page.getByText('Fictional phone C')).toBeVisible();
  await page.getByRole('button', { name: 'Sign out device' }).first().click();
  await expect(page.getByRole('dialog', { name: 'Sign out this device?' })).toBeVisible();
  await shot(page, 'devices-sign-out-360');
});
