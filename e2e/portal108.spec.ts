import { test, expect, type Page } from '@playwright/test';

// Mocked API: Profile, Notices and what a renewed sign-in may not take away. Fictional data only.
const id = (n: number) => `00000000-0000-4000-8000-0000000000${String(n).padStart(2, '0')}`;
const user = { id: id(99), phoneNumber: '+9779800000001', roles: ['SUPER_ADMIN'] };
const T = '2026-01-01T06:15:00.000Z';
const branches = [
  { id: id(70), nameEnglish: 'Fictional East branch', nameNepali: 'काल्पनिक पूर्व', code: 'EST' },
  { id: id(71), nameEnglish: 'Fictional West branch', nameNepali: 'काल्पनिक पश्चिम', code: 'WST' },
];

/** `outage` is how many of the next renewals the server does not answer. */
async function signIn(page: Page) {
  const server = { outage: 0, renewals: 0 };
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) =>
    server.outage-- > 0
      ? route.fulfill({ status: 503, json: { message: 'Unavailable' } })
      : route.fulfill({ json: { accessToken: `mock-token-${++server.renewals}`, user } }),
  );
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
  await page.route('**/genealogy/branches', (route) => route.fulfill({ json: branches }));
  return server;
}

/** The sign-in falls due while the server is out of reach, and is renewed when it is back. */
async function renewThroughOutage(page: Page, server: { outage: number; renewals: number }) {
  const before = server.renewals;
  server.outage = 1;
  await page.evaluate(() => {
    localStorage.setItem('kashyap_token_refreshed_at', '0');
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await expect.poll(() => server.renewals, { timeout: 15000 }).toBeGreaterThan(before);
  // Anything the page does in answer to the new sign-in has happened by now.
  await page.waitForTimeout(500);
}

// ---------- Profile ----------
const profileBody = {
  id: user.id, phoneNumber: user.phoneNumber, roles: user.roles,
  person: { primaryNameEnglish: 'Fictional Mina', occupation: 'Farmer' },
  privacySettings: { profileVisibility: 'PRIVATE', contactVisibility: 'PRIVATE', addressVisibility: 'PRIVATE' },
  preferences: { pushEnabled: false, smsEnabled: false, emailEnabled: false, familyEventsEnabled: false, juthoAlertsEnabled: false, communityPostsEnabled: false },
};

async function profile(page: Page) {
  const seen = { down: false, reads: 0, writes: 0 };
  await page.route('http://127.0.0.1:3000/profile/**', (route) => {
    if (route.request().method() !== 'GET') {
      seen.writes++;
      return route.fulfill({ json: {} });
    }
    seen.reads++;
    return seen.down
      ? route.fulfill({ status: 503, json: { message: 'The server is busy. Please try again.' } })
      : route.fulfill({ json: profileBody });
  });
  return seen;
}

test('F8: nothing on Profile can be saved until the account\'s settings have been read', async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 800 });
  await signIn(page);
  const seen = await profile(page);
  seen.down = true;
  await page.goto('/profile');
  await expect(page.getByText('so nothing can be changed yet', { exact: false })).toBeVisible();
  await expect(page.getByRole('button', { name: /^Save/ })).toHaveCount(0);
  await expect(page.getByRole('combobox')).toHaveCount(0);
  await expect(page.getByRole('checkbox')).toHaveCount(0);
  const again = page.getByRole('button', { name: 'Try again' });
  expect((await again.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  seen.down = false;
  await again.click();
  await expect(page.getByLabel('Profile visibility')).toHaveValue('PRIVATE');
  expect(seen.writes).toBe(0);
});

test('F9: a renewal after an outage, or a change of roles, leaves unsaved Profile text alone', async ({ page }) => {
  const server = await signIn(page);
  const seen = await profile(page);
  await page.goto('/profile');
  await page.getByLabel('Occupation').fill('Fictional Teacher');
  const reads = seen.reads;
  await renewThroughOutage(page, server);
  await expect(page.getByLabel('Occupation')).toHaveValue('Fictional Teacher');

  await page.evaluate((next) => {
    const channel = new BroadcastChannel('kashyap_auth_channel');
    channel.postMessage({
      type: 'TOKEN_REFRESHED', accessToken: 'peer-token', user: next, refreshedAt: Date.now(),
      generation: localStorage.getItem('kashyap_chat_outbox_generation'),
    });
    channel.close();
  }, { ...user, roles: ['SUPER_ADMIN', 'VERIFIED_MEMBER'] });
  await expect(page.getByText('Verified Member', { exact: false }).first()).toBeVisible();
  await page.waitForTimeout(500);
  await expect(page.getByLabel('Occupation')).toHaveValue('Fictional Teacher');
  expect(seen.reads).toBe(reads);
});

// ---------- the same on other pages ----------
const setting = {
  key: 'calendar.max_invitees', labelEnglish: 'Most people invited to one event', descriptionEnglish: 'Fictional description.',
  type: 'INTEGER', value: 100, minimum: 1, maximum: 500, version: 1,
};

test('F9: a renewal after an outage keeps an open setting and its reason', async ({ page }) => {
  const server = await signIn(page);
  await page.route(/\/admin\/settings$/, (route) => route.fulfill({ json: [setting] }));
  await page.route(/\/admin\/settings\/[^/]+\/history$/, (route) => route.fulfill({ json: { items: [], nextBefore: null } }));
  await page.goto('/settings');
  await page.getByRole('button', { name: 'Edit' }).click();
  await page.getByLabel('New value').fill('120');
  await renewThroughOutage(page, server);
  await expect(page.getByLabel('New value')).toHaveValue('120');
});

test('F9: a renewal after an outage keeps a ticked policy', async ({ page }) => {
  const server = await signIn(page);
  await page.route('**/me/policies', (route) => route.fulfill({ json: { documents: [{
    id: id(5), kind: 'PRIVACY', version: 1, titleNe: 'काल्पनिक', titleEn: 'Fictional policy', bodyNe: 'काल्पनिक',
    bodyEn: 'Fictional text.', contentHash: 'abc', acceptedAt: null,
  }] } }));
  await page.goto('/policies');
  await page.getByRole('checkbox').check();
  await renewThroughOutage(page, server);
  await expect(page.getByRole('checkbox')).toBeChecked();
});

test('F9: a renewal after an outage keeps the authenticator setup on the screen', async ({ page }) => {
  const server = await signIn(page);
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: true, verified: false, enrolled: false, eligible: true } }));
  await page.route('**/auth/mfa/enroll', (route) => route.fulfill({ json: { secret: 'FICTIONALKEY' } }));
  await page.goto('/mfa?setup=1');
  await page.getByRole('button', { name: 'Set up authenticator' }).click();
  await expect(page.getByText('FICTIONALKEY')).toBeVisible();
  await renewThroughOutage(page, server);
  await expect(page.getByText('FICTIONALKEY')).toBeVisible();
});

test('F9: a renewal after an outage keeps what is typed on a page that still loads by token', async ({ page }) => {
  const server = await signIn(page);
  await page.goto('/lookup');
  await page.getByLabel('Record ID').fill('fictional-record-id');
  await renewThroughOutage(page, server);
  await expect(page.getByLabel('Record ID')).toHaveValue('fictional-record-id');
});

test('F8: a household record that could not be read cannot be written over', async ({ page }) => {
  await signIn(page);
  let down = true;
  await page.route(/\/map\/households(\?.*)?$/, (route) => route.fulfill({ json: { data: [] } }));
  await page.route(/\/map\/mine$/, (route) =>
    down ? route.fulfill({ status: 503, json: { message: 'The server is busy.' } }) : route.fulfill({ body: '' }),
  );
  await page.goto('/map');
  await page.getByRole('tab', { name: 'Your locality' }).click();
  await expect(page.getByText('so nothing can be changed yet', { exact: false })).toBeVisible();
  await expect(page.getByLabel('Household title')).toHaveCount(0);
  down = false;
  await page.getByRole('tabpanel').getByRole('button', { name: 'Try again' }).click();
  await expect(page.getByLabel('Household title')).toBeVisible();
});

// ---------- Notices ----------
const notice = (n: number, title: string) => ({ id: id(n), title, scope: 'ALL', branchId: null, generation: null, createdAt: T });

async function compose(page: Page) {
  await page.goto('/broadcasts');
  await page.getByRole('button', { name: 'Send a notice' }).click();
  const dialog = page.getByRole('dialog', { name: 'Send a notice' });
  await dialog.getByLabel('Audience').selectOption('BRANCH');
  await dialog.getByLabel('Branch', { exact: true }).selectOption(id(70));
  return dialog;
}

test('F4: a count that arrives for a branch no longer chosen is thrown away', async ({ page }) => {
  await signIn(page);
  let release!: () => void;
  const gate = new Promise<void>((resolve) => { release = resolve; });
  await page.route('**/notifications/broadcasts/preview', async (route) => {
    await gate;
    await route.fulfill({ json: { recipientCount: 7 } });
  });
  const dialog = await compose(page);
  const asked = page.waitForResponse('**/notifications/broadcasts/preview');
  await dialog.getByRole('button', { name: 'Preview recipients' }).click();
  await dialog.getByLabel('Branch', { exact: true }).selectOption(id(71));
  release();
  await (await asked).finished();
  await expect(dialog.getByRole('button', { name: 'Preview recipients' })).toBeEnabled();
  await expect(dialog.getByText('currently eligible recipients')).toHaveCount(0);
  await expect(dialog.getByRole('button', { name: 'Send notice' })).toBeDisabled();
});

test('F5: a notice being sent cannot be changed; a refusal keeps it; a lost answer does not send it twice', async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 800 });
  await signIn(page);
  await page.route('**/notifications/broadcasts/preview', (route) => route.fulfill({ json: { recipientCount: 3 } }));
  const sent: { requestId: string; body: string }[] = [];
  let answer: 'refuse' | 'lose' | 'accept' = 'refuse';
  let release!: () => void;
  const gate = new Promise<void>((resolve) => { release = resolve; });
  await page.route(/\/notifications\/broadcasts$/, async (route) => {
    if (route.request().method() !== 'POST') return route.fulfill({ json: [] });
    sent.push(route.request().postDataJSON());
    if (sent.length === 1) await gate;
    if (answer === 'refuse') return route.fulfill({ status: 403, json: { message: 'Broadcast authority for this audience is required' } });
    if (answer === 'lose') return route.abort();
    return route.fulfill({ json: { id: id(8), recipientCount: 3, alreadySent: false } });
  });
  const dialog = await compose(page);
  await dialog.getByLabel('Title').fill('Fictional picnic');
  await dialog.getByLabel('Notice', { exact: false }).last().fill('Meet at the hall.');
  await dialog.getByRole('button', { name: 'Preview recipients' }).click();
  const send = dialog.getByRole('button', { name: 'Send notice' });
  await send.click();
  await expect.poll(() => sent.length).toBe(1);
  await expect(dialog.locator('#notice-title')).toBeDisabled();
  await expect(dialog.locator('#notice-body')).toBeDisabled();
  await expect(dialog.locator('#notice-audience')).toBeDisabled();
  await expect(dialog.locator('#notice-branch')).toBeDisabled();
  release();
  await expect(dialog.getByText('Not sent: Broadcast authority', { exact: false })).toBeVisible();
  await expect(dialog.locator('#notice-body')).toHaveValue('Meet at the hall.');

  answer = 'lose';
  await send.click();
  await expect(dialog.getByText('we cannot tell whether the notice went out', { exact: false })).toBeVisible();
  await expect(dialog.locator('#notice-body')).toHaveValue('Meet at the hall.');
  // Changed and changed back is the same notice: the same number.
  await dialog.locator('#notice-body').fill('Meet at the hall. Bring water.');
  await expect(dialog.getByText('We do not know whether your earlier notice went out', { exact: false })).toBeVisible();
  await dialog.locator('#notice-body').fill('Meet at the hall.');
  await expect(dialog.getByText('We do not know whether your earlier notice went out', { exact: false })).toHaveCount(0);
  await send.click();
  await expect.poll(() => sent.length).toBe(3);
  expect(sent[2].requestId).toBe(sent[1].requestId);

  // A different notice goes only after the sender has been told, and says yes.
  await expect(send).toBeEnabled();
  await dialog.locator('#notice-body').fill('Meet at the school.');
  await send.click();
  const question = page.getByRole('dialog', { name: 'Send a changed notice?' });
  await expect(question).toBeVisible();
  expect(sent).toHaveLength(3);
  answer = 'accept';
  await question.getByRole('button', { name: 'Send this one too' }).click();
  await expect(page.getByText('Notice recorded for 3 members', { exact: false })).toBeVisible();
  expect(sent[3].requestId).not.toBe(sent[1].requestId);
});

test('F7: older notices can be loaded, and the one being read stays open', async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 800 });
  await signIn(page);
  const newest = Array.from({ length: 50 }, (_, i) => notice(i + 1, `Fictional notice ${i + 1}`));
  const asked: string[] = [];
  await page.route(/\/notifications\/broadcasts(\?.*)?$/, (route) => {
    const before = new URL(route.request().url()).searchParams.get('before');
    if (before) asked.push(before);
    return route.fulfill({ json: before ? [notice(60, 'Fictional hall arrangements')] : newest });
  });
  await page.route(/\/notifications\/broadcasts\/[0-9a-f-]{36}$/, (route) =>
    route.fulfill({ json: { ...notice(1, 'Fictional notice 1'), body: 'Fictional full text.' } }),
  );
  await page.goto('/broadcasts');
  await expect(page.getByText('newest 50 shown', { exact: false })).toBeVisible();
  await page.getByRole('button', { name: /^Fictional notice 1 All/ }).click();
  const older = page.getByRole('button', { name: 'Load older notices' });
  expect((await older.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await older.click();
  await expect(page.getByRole('button', { name: 'Fictional hall arrangements' })).toBeVisible();
  await expect(older).toHaveCount(0);
  await expect(page.getByText('Sent and received (51)')).toBeVisible();
  await expect(page.getByText('Fictional full text.')).toBeVisible();
  expect(asked).toEqual([id(50)]);
});
