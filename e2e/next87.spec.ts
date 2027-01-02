import { test, expect, type Page } from '@playwright/test';

// NEXT-87. Mocked API, made-up names and text only.
const ID = '00000000-0000-4000-8000-000000000087';
const user = { id: ID, phoneNumber: '+9779800000087', roles: ['SUPER_ADMIN'] };
const family = (nameEnglish: string | null) => ({
  familyId: ID, nameEnglish, nameNepali: 'काल्पनिक परिवार', role: 'OWNER', rights: { owner: true, admin: true, assignments: [] },
});

/** `down`: the sign-in cannot be renewed. */
async function signIn(page: Page) {
  const server = { down: false, renewals: 0 };
  await page.route('**/*', (r) => ['fetch', 'xhr'].includes(r.request().resourceType()) && !r.request().url().includes('_rsc')
    ? r.fulfill({ json: [] }) : r.fallback());
  await page.route('**/auth/refresh', (r) => server.down
    ? r.fulfill({ status: 503, json: { message: 'Unavailable' } })
    : r.fulfill({ json: { accessToken: `mock-token-${++server.renewals}`, user } }));
  await page.route('**/auth/mfa/status', (r) => r.fulfill({ json: { required: false, verified: true } }));
  return server;
}

test('a family with only a Nepali name shows an empty name box, and nothing is stored unasked', async ({ page }) => {
  await signIn(page);
  const saved: unknown[] = [];
  await page.route('**/capabilities', (r) => r.fulfill({ json: { severalFamilies: true } }));
  await page.route('**/families/mine', (r) => r.fulfill({ json: { families: [family(null)] } }));
  await page.route(`**/families/${ID}`, (r) => { saved.push(r.request().postDataJSON()); return r.fulfill({ json: {} }); });
  await page.goto(`/family-settings?family=${ID}`);
  const box = page.getByLabel('Family name', { exact: true });
  await expect(box).toHaveAccessibleDescription(/Nepali name: काल्पनिक परिवार/);
  await expect(box).toHaveValue('');
  await page.getByRole('button', { name: 'Save name' }).click();
  await expect(page.getByText('Enter a family name of up to 60 characters.')).toBeVisible();
  expect(saved).toEqual([]);
  await box.fill('Fictional Willow');
  await page.getByRole('button', { name: 'Save name' }).click();
  await expect.poll(() => saved).toEqual([{ nameEnglish: 'Fictional Willow' }]);
});

test('a chat connection that gave up during an outage is opened once more, not twice', async ({ page }) => {
  const server = await signIn(page);
  await page.route('**/chat/conversations', (r) => r.fulfill({ json: [{ id: 'talk-1', type: 'GROUP', title: 'Fictional cousins', unreadCount: 0 }] }));
  const sockets = { opened: 0, refuse: false, close: () => {} };
  await page.routeWebSocket(/\/chat\/socket/, (ws) => {
    sockets.opened++;
    sockets.close = () => void ws.close({ code: 4401 });
    ws.onMessage((raw) => {
      const sent = JSON.parse(String(raw));
      if (sockets.refuse) return void ws.close({ code: 4401 });
      if (sent.type === 'auth') ws.send(JSON.stringify({ type: 'authenticated' }));
      if (sent.type === 'subscribe') ws.send(JSON.stringify({ type: 'snapshot', conversationId: 'talk-1', messages: [], typingUserIds: [] }));
    });
  });
  await page.goto('/chat');
  await page.getByRole('button', { name: /Fictional cousins/ }).click();
  const state = page.getByRole('status').filter({ hasText: /^(Live|Connecting\.\.\.)$/ });
  await expect(state).toHaveText('Live');

  // The server goes: the socket is refused and so is the renewal, until nothing tries any more.
  server.down = true;
  sockets.refuse = true;
  sockets.close();
  await expect(state).toHaveText('Connecting...');
  await page.waitForTimeout(2500);
  const gaveUp = sockets.opened;
  await page.waitForTimeout(2500);
  expect(sockets.opened).toBe(gaveUp);

  server.down = false;
  sockets.refuse = false;
  await page.evaluate(() => window.dispatchEvent(new Event('online')));
  await expect(state).toHaveText('Live');
  await page.waitForTimeout(3000);
  expect(sockets.opened).toBe(gaveUp + 1);
});

test('a branch or district filter leaves the household form as typed', async ({ page }) => {
  await signIn(page);
  const record = { title: 'Fictional home', district: 'Kaski', municipality: 'Pokhara', approx_latitude: 28.2, approx_longitude: 84, visibility: 'PRIVATE', map_consent: false, protected_location: false, version: 1, status: 'DRAFT' };
  const asked: string[] = [];
  await page.route(/\/map\/households(\?.*)?$/, (r) => { asked.push(new URL(r.request().url()).search); return r.fulfill({ json: { data: [] } }); });
  await page.route(/\/map\/mine$/, (r) => r.fulfill({ json: record }));
  await page.route('**/genealogy/branches', (r) => r.fulfill({ json: [{ id: 'east', nameEnglish: 'Fictional East', nameNepali: 'पूर्व' }] }));
  await page.goto('/map');
  await page.getByRole('tab', { name: 'Your locality' }).click();
  await page.getByLabel('Household title').fill('Fictional new name');
  await page.getByRole('tab', { name: /Map and localities/ }).click();
  await page.getByLabel('Branch').selectOption('east');
  await page.getByLabel('District filter').fill('Kas');
  await expect.poll(() => asked.at(-1)).toContain('district=Kas');
  await page.getByRole('tab', { name: 'Your locality' }).click();
  await expect(page.getByLabel('Household title')).toHaveValue('Fictional new name');
});

test('a family gate or family details that could not be read can be tried again', async ({ page }) => {
  await signIn(page);
  await page.setViewportSize({ width: 360, height: 800 });
  const down = { gate: true, details: false };
  let gateReads = 0;
  await page.route('**/capabilities', (r) => r.fulfill({ json: { severalFamilies: true } }));
  // The gate reads first; the page's own read of the same address follows it.
  await page.route('**/families/mine', (r) => {
    if (down.gate || (down.details && ++gateReads > 1)) return r.fulfill({ status: 503, json: {} });
    return r.fulfill({ json: { families: [family('Fictional Willow')] } });
  });
  await page.goto(`/family-settings?family=${ID}`);
  const again = page.getByRole('button', { name: 'Try again' });
  await expect(page.getByText('Family not available.')).toBeVisible();
  expect((await again.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  down.gate = false;
  down.details = true;
  await again.click();
  await expect(page.getByText('could not be read', { exact: false })).toBeVisible();
  down.details = false;
  await again.click();
  await expect(page.getByLabel('Family name', { exact: true })).toHaveValue('Fictional Willow');
});
