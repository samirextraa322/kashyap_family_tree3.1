import { test, expect, Page } from '@playwright/test';

// Mocked API, fictional people: one member's close family sent together.
const shots = process.env.UI_SNAPSHOT_DIR;
const asker = '00000000-0000-4000-8000-000000000003';
const sending = '00000000-0000-4000-8000-000000000004';
const request = (n: number, name: string, familySendingId?: string) => ({
  id: `00000000-0000-4000-8000-00000000001${n}`, type: 'ADD_PARENT', status: 'PENDING', requesterUserId: asker,
  targetPersonId: '00000000-0000-4000-8000-000000000002', familySendingId,
  currentSnapshot: { primaryNameEnglish: 'Fictional Sender' },
  baseVersion: 1, version: 1, createdAt: '2026-01-01T00:00:00.000Z', updatedAt: '2026-01-01T00:00:00.000Z',
  reason: 'Added with close family.', proposedChanges: { primaryNameEnglish: name },
});

async function open(page: Page, approvable: boolean) {
  const user = { id: '00000000-0000-4000-8000-000000000099', phoneNumber: '+9779800000001', roles: ['SUPER_ADMIN'] };
  const rows = [request(1, 'Fictional Father', sending), request(2, 'Unrelated Person'), request(3, 'Fictional Mother', sending)];
  const sent: Array<Record<string, unknown>> = [];
  await page.route('**/*', (route) => {
    const r = route.request();
    if (!['fetch', 'xhr'].includes(r.resourceType()) || r.url().includes('_rsc')) return route.fallback();
    const path = new URL(r.url()).pathname;
    if (path.endsWith('/auth/refresh')) return route.fulfill({ json: { accessToken: 'mock-token', user } });
    if (path.endsWith('/auth/mfa/status')) return route.fulfill({ json: { required: false, verified: true } });
    if (path.endsWith('/change-requests/family-sending/approve')) {
      const body = r.postDataJSON();
      sent.push(body);
      return route.fulfill({ json: {
        approved: approvable && !body.dryRun, approvable,
        requests: body.ids.map((id: string) => ({ id, approvable })),
      } });
    }
    if (path.endsWith('/change-requests')) return route.fulfill({ json: rows });
    return route.fulfill({ json: [] });
  });
  await page.goto('/change-requests');
  await expect(page.getByText('One family sent these together (2)')).toBeVisible();
  return { sent, rows };
}

test('one sending stands together, and all of it can be approved', async ({ page }) => {
  const { sent, rows } = await open(page, true);
  const approve = page.getByRole('button', { name: 'Approve all 2' });
  await expect(approve).toBeVisible();
  if (shots) await page.screenshot({ path: `${shots}/admin-family-group.png`, fullPage: true });
  expect(sent[0]).toMatchObject({ dryRun: true, requesterUserId: asker, sendingId: sending, ids: [rows[0].id, rows[2].id] });
  await approve.click();
  await page.getByRole('button', { name: 'Yes, approve all' }).click();
  await expect(page.getByText('2 requests approved')).toBeVisible();
  expect(sent.filter((body) => !body.dryRun)).toHaveLength(1);
  // Each can still be opened by itself.
  await page.getByRole('button', { name: /Fictional Mother/ }).click();
  await expect(page.getByRole('button', { name: 'Approve and apply' })).toBeVisible();
});

test('no approve all when one of them is not this admin’s to approve', async ({ page }) => {
  await open(page, false);
  await expect(page.getByText('You cannot approve all of these at once. Open each one.')).toBeVisible();
  await expect(page.getByRole('button', { name: /Approve all/ })).toHaveCount(0);
  if (shots) await page.screenshot({ path: `${shots}/admin-family-group-refused.png`, fullPage: true });
});
