import { test, expect, Page } from '@playwright/test';

// Mocked API: the first person of an empty tree, and a place moved to a new account.
const shots = process.env.UI_SNAPSHOT_DIR;
const id = '00000000-0000-4000-8000-000000000001';
const person = '00000000-0000-4000-8000-000000000002';

async function open(page: Page, options: { role: string; empty: boolean; usedBefore?: boolean }) {
  const user = { id: '00000000-0000-4000-8000-000000000099', phoneNumber: '+9779800000001', roles: [options.role] };
  const request = {
    id, type: 'ADD_ME', status: 'PENDING', requesterUserId: '00000000-0000-4000-8000-000000000003',
    baseVersion: 1, version: 1, createdAt: '2026-01-01T00:00:00.000Z', updatedAt: '2026-01-01T00:00:00.000Z',
    proposedChanges: { primaryNameEnglish: 'Fictional Newcomer', birthDateAd: '1980-01-02', fatherName: 'Fictional Father', usedBefore: options.usedBefore },
  };
  const sent: Array<{ path: string; body: unknown }> = [];
  await page.route('**/*', (route) => {
    const r = route.request();
    if (!['fetch', 'xhr'].includes(r.resourceType()) || r.url().includes('_rsc')) return route.fallback();
    const path = new URL(r.url()).pathname;
    if (path.endsWith('/auth/refresh')) return route.fulfill({ json: { accessToken: 'mock-token', user } });
    if (path.endsWith('/auth/mfa/status')) return route.fulfill({ json: { required: false, verified: true } });
    if (path.endsWith('/families/mine')) return route.fulfill({ json: { families: [], canStartFamily: false } });
    if (path.endsWith('/newcomers/empty-tree')) return route.fulfill({ json: { empty: options.empty } });
    if (path.endsWith('/genealogy/branches')) {
      return route.fulfill({ json: [{ id: 'b1', nameEnglish: 'Fictional branch', nameNepali: 'काल्पनिक', code: 'F' }] });
    }
    if (path.endsWith('/genealogy/search')) {
      return route.fulfill({ json: { items: [{ id: person, primaryNameEnglish: 'Fictional Relative', primaryNameNepali: '' }], total: 1 } });
    }
    if (path.endsWith(`/change-requests/${id}`)) return route.fulfill({ json: request });
    if (path.endsWith('/change-requests')) return route.fulfill({ json: [request] });
    if (r.method() === 'POST') {
      sent.push({ path, body: r.postDataJSON() });
      if (path.endsWith('/add')) {
        return route.fulfill({
          status: 409,
          json: {
            errorCode: 'RECORD_HAS_ACCOUNT', message: 'This record already has an account.',
            ...(options.role === 'SUPER_ADMIN' ? { canMove: true, lastSignInAt: '2026-01-01T00:00:00.000Z' } : {}),
          },
        });
      }
    }
    return route.fulfill({ json: [] });
  });
  await page.goto('/change-requests');
  await page.getByRole('button', { name: /Fictional Newcomer/ }).first().click();
  return sent;
}

test('an empty tree: the main admin adds the first person in one step', async ({ page }) => {
  const sent = await open(page, { role: 'SUPER_ADMIN', empty: true });
  await expect(page.getByText('Nobody is in the family tree yet')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Add them here' })).toHaveCount(0);
  if (shots) await page.screenshot({ path: `${shots}/admin-first-person.png`, fullPage: true });
  await page.getByRole('button', { name: 'Add as the first person' }).click();
  await page.getByRole('button', { name: 'Yes, add them' }).click();
  await expect.poll(() => sent.length).toBe(1);
  expect(sent[0].path).toContain(`/newcomers/${id}/add-first`);
  expect(sent[0].body).toEqual({ branchId: 'b1' });
});

test('a branch admin is not offered the first person', async ({ page }) => {
  await open(page, { role: 'BRANCH_ADMIN', empty: true });
  await expect(page.getByRole('button', { name: 'Add them here' })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Add as the first person' })).toHaveCount(0);
});

for (const role of ['SUPER_ADMIN', 'BRANCH_ADMIN']) {
  test(`a record that has an account: ${role}`, async ({ page }) => {
    const sent = await open(page, { role, empty: false, usedBefore: true });
    await expect(page.getByText('They say they used the app before')).toBeVisible();
    await page.locator('#add-me-person').fill('Fictional');
    await page.getByText('Fictional Relative').first().click();
    await page.getByRole('button', { name: 'This record is them' }).click();
    await page.getByRole('button', { name: 'Yes, join them' }).click();
    await expect(page.getByText('This record already has an account.')).toBeVisible();
    const move = page.getByRole('button', { name: 'Same person: move to the new account' });
    if (role !== 'SUPER_ADMIN') {
      await expect(move).toHaveCount(0);
      return;
    }
    if (shots) await page.screenshot({ path: `${shots}/admin-move.png`, fullPage: true });
    await move.click();
    await page.getByRole('dialog').getByRole('textbox').fill('I phoned them on the known number');
    if (shots) await page.screenshot({ path: `${shots}/admin-move-reason.png` });
    await page.getByRole('button', { name: 'Yes, move it' }).click();
    await expect.poll(() => sent.length).toBe(2);
    expect(sent[1].path).toContain('/move-join');
    expect(sent[1].body).toEqual({ personId: person, reason: 'I phoned them on the known number' });
  });
}
