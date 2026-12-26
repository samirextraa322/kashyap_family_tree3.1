import { test, expect } from '@playwright/test';

const id = (n: number) => `00000000-0000-4000-8000-00000000000${n}`;
const shots = process.env.UI_SNAPSHOT_DIR;

// Mocked API: a Super Admin sees who invited, who confirmed, and can undo a join with a reason.
test('a join can be seen and undone, in plain words', async ({ page }) => {
  const user = { id: id(9), phoneNumber: '+9779800000001', roles: ['SUPER_ADMIN'] };
  const base = {
    way: 'LINK', relation: 'CHILD', person: { id: id(2), nameNe: null, nameEn: 'Sita Fictional' }, inviter: { userId: id(3), nameNe: null, nameEn: 'Hari Fictional' },
    account: { userId: id(4), name: 'Asha Fictional', contact: 's…@e…test' },
    createdAt: '2026-01-01T00:00:00.000Z', openedAt: '2026-01-02T00:00:00.000Z', decidedAt: '2026-01-02T01:00:00.000Z', undoneAt: null,
    later: [],
  };
  let undone = false;
  const sent: unknown[] = [];
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => route.fulfill({ json: { accessToken: 'mock-token', user } }));
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
  await page.route('**/admin/relative-invitations**', (route) => {
    if (route.request().method() === 'POST') {
      sent.push(route.request().postDataJSON());
      undone = true;
      return route.fulfill({ json: { id: id(1), undone: true } });
    }
    return route.fulfill({ json: { nextCursor: null, items: [
      { ...base, id: id(1), status: undone ? 'UNDONE' : 'JOINED', undoneAt: undone ? '2026-01-03T00:00:00.000Z' : null, canUndo: !undone },
      { ...base, id: id(5), status: 'WAITING', decidedAt: null, canUndo: false },
    ] } });
  });
  await page.goto('/invitations');
  await expect(page.getByText(/^Confirmed by Hari Fictional/)).toBeVisible();
  await expect(page.getByText('Waiting for the inviter')).toBeVisible();
  if (shots) await page.screenshot({ path: `${shots}/admin-invitations.png`, fullPage: true });
  await page.getByRole('button', { name: 'Undo join' }).click();
  const dialog = page.getByRole('dialog');
  await dialog.getByLabel('Why?').fill('Fictional wrong person');
  if (shots) await page.screenshot({ path: `${shots}/admin-invitations-undo.png` });
  await dialog.getByRole('button', { name: 'Undo join' }).click();
  await expect(page.getByText('The join for Sita Fictional was undone.')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Undo join' })).toHaveCount(0);
  expect(sent).toEqual([{ reason: 'Fictional wrong person' }]);
});

test('the public join page never sends the link anywhere and needs no sign-in', async ({ page }) => {
  const token = 'A'.repeat(43);
  const asked: string[] = [];
  page.on('request', (request) => asked.push(request.url() + JSON.stringify(request.headers()) + (request.postData() ?? '')));
  const response = await page.goto(`/join#${token}`);
  const headers = response!.headers();
  expect(headers['referrer-policy']).toBe('no-referrer');
  expect(headers['x-robots-tag']).toContain('noindex');
  expect(headers['content-security-policy']).toContain("default-src 'none'");
  expect(headers['set-cookie']).toBeUndefined();
  await expect(page.getByRole('link', { name: 'Open in the app' })).toHaveAttribute('href', `kashyapfamily://join#${token}`);
  await page.getByRole('button', { name: 'नेपाली' }).click();
  await expect(page.getByRole('link', { name: 'एपमा खोल्नुहोस्' })).toBeVisible();
  expect(asked.map((entry) => entry.split('#')[0]).every((entry) => entry.includes('/join'))).toBe(true);
  expect(asked.filter((entry) => entry.replace(`/join#${token}`, '').includes(token))).toEqual([]);

  await page.goto('/join#not-a-link');
  await page.reload();
  await expect(page.getByText('This link is not complete.')).toBeVisible();
  await expect(page.getByRole('link', { name: 'Open in the app' })).toHaveCount(0);
});

test('Android can check that the app may open the links', async ({ request }) => {
  const response = await request.get('/.well-known/assetlinks.json');
  expect(response.headers()['content-type']).toContain('application/json');
  expect((await response.json())[0].target).toEqual({
    namespace: 'android_app', package_name: 'com.jyphra.kashyap.preview',
    sha256_cert_fingerprints: ['30:F0:09:7D:13:B9:A8:C5:6E:62:08:57:31:4A:D6:2C:4C:B9:CA:5F:DD:DF:8D:EA:A4:2D:3A:16:F0:58:B5:64'],
  });
});
