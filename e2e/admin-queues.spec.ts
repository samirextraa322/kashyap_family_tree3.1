import { test, expect, Page } from '@playwright/test';
import { toCsv } from '../apps/admin/src/lib/csv';
import { safeNext } from '../apps/admin/src/lib/session';

// Mocked API: the dashboard list, the menu limits, and the two-person removal rule in words.
async function signIn(page: Page, role: string) {
  const user = { id: '00000000-0000-4000-8000-000000000099', phoneNumber: '+9779800000001', roles: [role] };
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => route.fulfill({ json: { accessToken: 'mock-token', user } }));
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
  await page.route('**/families/mine', (route) => route.fulfill({ json: { families: [], canStartFamily: false } }));
  return user;
}

test('exported cells are quoted and cannot run as formulas', () => {
  const csv = toCsv([['Name', 'Note'], ['काल्पनिक "A"', '=1+1'], ['-2', '@x']]);
  expect(csv.startsWith('﻿')).toBe(true);
  expect(csv).toContain('"काल्पनिक ""A""","\'=1+1"');
  expect(csv).toContain('"\'-2","\'@x"');
});

test('a cell that starts with spaces and then a formula is defused', () => {
  expect(toCsv([['  =1+1']])).toContain('"\'  =1+1"');
});

test('the address to return to cannot lead off the portal', () => {
  for (const value of ['/\t/elsewhere.example.test', '/\n/elsewhere.example.test', '//elsewhere.example.test']) {
    expect(safeNext(value)).toBeNull();
  }
  expect(safeNext('/people?page=2')).toBe('/people?page=2');
});

test('the dashboard lists what is waiting and the menu offers only what the role may open', async ({ page }) => {
  await signIn(page, 'BRANCH_VERIFIER');
  await page.route('**/audit/attention', (route) =>
    route.fulfill({ json: { generatedAt: '2026-01-01T00:00:00.000Z', items: [{ key: 'claims', count: 2 }, { key: 'changes', count: 0 }] } }),
  );
  await page.route('**/health/ready', (route) =>
    route.fulfill({ status: 503, json: { status: 'degraded', database: 'up', mediaStorage: 'down' } }),
  );
  await page.goto('/');
  const list = page.locator('section[aria-labelledby="attention-heading"]');
  await expect(list.getByRole('link')).toHaveCount(1);
  await expect(list.getByRole('link')).toContainText('2');
  await expect(page.getByText('Photo and file storage is not working.')).toBeVisible();
  await expect(page.getByRole('link', { name: 'Removal requests' })).toHaveCount(0);
  await expect(page.getByRole('link', { name: 'Members' })).toHaveCount(0);
});

test('the first approver of a removal is told someone else must finish it', async ({ page }) => {
  const user = await signIn(page, 'SUPER_ADMIN');
  await page.route('**/admin/removal-requests', (route) =>
    route.fulfill({
      json: {
        items: [{
          id: '00000000-0000-4000-8000-000000000001', status: 'first_approved', relationship: 'self',
          requesterName: 'Fictional Requester', requesterContact: 'fictional@example.test',
          subjectDescription: 'A fictional description', personId: '00000000-0000-4000-8000-000000000002',
          firstApproverId: user.id, firstApprovedAt: '2026-01-02T00:00:00.000Z', decidedAt: null,
          decisionReason: null, dueAt: '2026-02-01T00:00:00.000Z', createdAt: '2026-01-01T00:00:00.000Z',
        }],
      },
    }),
  );
  await page.goto('/removal-requests');
  await page.getByRole('button', { name: /Fictional Requester/ }).click();
  await expect(page.getByText('A different Super Admin has to finish this.')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Approve and remove details' })).toHaveCount(0);
});
