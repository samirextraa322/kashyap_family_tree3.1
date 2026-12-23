import { randomUUID } from 'node:crypto';
import { expect, test } from '@playwright/test';
import { API, headers, login } from './helpers/auth';

test('reviewer issues a one-time code and can revoke it after reopening the Person', async ({ page }) => {
  await login(page);
  const sessionHeaders = await headers(page);
  const branches = await page.request.get(`${API}/genealogy/branches`, { headers: sessionHeaders });
  expect(branches.ok()).toBeTruthy();
  const branchId = (await branches.json())[0].id;
  const name = `Fictional invitation ${randomUUID()}`;
  const created = await page.request.post(`${API}/genealogy/people`, {
    headers: sessionHeaders,
    data: {
      names: [{ language: 'en', firstName: name, lastName: 'Fixture', fullName: `${name} Fixture`, isPrimary: true }],
      gender: 'UNKNOWN', livingStatus: 'LIVING', generation: 3, branchId,
      allowDuplicateOverride: true, justificationReason: 'Fictional browser test for family invitations',
    },
  });
  expect(created.ok()).toBeTruthy();
  const { id: personId } = await created.json();
  await page.goto(`/people/${personId}`);
  await page.getByRole('tab', { name: 'Invitation' }).click();
  await page.getByRole('button', { name: 'Create invitation' }).click();
  await page.getByLabel('Recipient email').fill('invitation-fixture@example.test');
  await page.getByLabel('Reason', { exact: true }).fill('Fictional account linking check');
  await page.getByRole('button', { name: 'Issue invitation', exact: true }).click();
  await expect(page.getByLabel('Invitation code')).toHaveValue(/^[A-Za-z0-9_-]{43}$/);
  await page.getByRole('button', { name: 'Close invitation panel' }).click();
  await expect(page.getByLabel('Invitation code')).toHaveCount(0);

  await page.reload();
  await page.getByRole('tab', { name: 'Invitation' }).click();
  await page.getByRole('button', { name: 'Pending invitations' }).click();
  await page.getByRole('button', { name: /Manage invitation/ }).click();
  await expect(page.getByLabel('Invitation code')).toHaveCount(0);
  await page.getByLabel('Revocation reason').fill('Fictional code retired');
  await page.getByRole('button', { name: 'Revoke invitation' }).click();
  await expect(page.getByText('Invitation status: revoked.')).toBeVisible();
  await page.getByRole('button', { name: 'Close invitation panel' }).click();
  await page.getByRole('button', { name: 'Pending invitations' }).click();
  await expect(page.getByText('You have no pending invitations for this person.')).toBeVisible();
});
