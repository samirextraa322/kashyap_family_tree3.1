import { test, expect, type Page } from '@playwright/test';
import * as fs from 'fs';
const FAMILY = '00000000-0000-4000-8000-000000000601';
const REQUEST = '00000000-0000-4000-8000-000000000602';
const user = { id: '00000000-0000-4000-8000-000000000501', roles: ['BRANCH_ADMIN', 'VERIFIED_MEMBER'] };
const waiting = {
  id: REQUEST, familyId: FAMILY, familyNameEnglish: 'Example Family', kind: 'ADD_SELF', status: 'WAITING',
  proposedName: 'Mina', relativePersonName: 'Hari', relationToRelative: 'CHILD', issuerFirstName: 'Lila',
  note: 'Please check my place.', reviewState: 'WAITING_FIRST_APPROVAL', firstApprovalPlacement: null,
};
async function setup(page: Page, enabled = true) {
  await page.route('**/*', route => ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc') ? route.fulfill({ json: [] }) : route.fallback());
  await page.route('**/auth/refresh', route => route.fulfill({ json: { accessToken: 'fictional-session', user } }));
  await page.route('**/auth/mfa/status', route => route.fulfill({ json: { required: false, eligible: false, enrolled: false, verified: false } }));
  await page.route('**/families/mine', route => route.fulfill({ json: { families: [{ familyId: FAMILY, nameEnglish: 'Example Family', role: 'OWNER', isActive: true }], canStartFamily: false } }));
  await page.route('**/capabilities', route => route.fulfill({ json: { familyCodeJoin: enabled, familyBranches: true } }));
  await page.route(url => url.pathname === '/claims', route => route.request().resourceType() === 'document' || route.request().headers()['rsc'] === '1' ? route.fallback() : route.fulfill({ json: [] }));
  await page.route('**/claims/to-decide?*', route => route.fulfill({ json: [] }));
  await page.route('**/claims/alone-decisions?*', route => route.fulfill({ json: [{ id: 'decision', accountName: 'Mina', personName: { en: 'Mina' }, decidedByName: 'Lila', decidedAt: '2026-12-25T12:00:00Z', undoUntil: '2027-01-01T12:00:00Z' }] }));
  await page.route('**/claims/alone-decisions/decision/undo', route => route.fulfill({ status: 409, json: { errorCode: 'UNDO_NOT_POSSIBLE' } }));
  await page.route(`**/family-code-join/admin/families/${FAMILY}/requests`, route => route.fulfill({ json: { items: [waiting] } }));
  await page.route(`**/family-code-join/admin/requests/${REQUEST}`, route => route.fulfill({ json: waiting }));
  await page.route(`**/family-code-join/admin/requests/${REQUEST}/decide`, route => route.fulfill({ json: { ...waiting, reviewState: 'ONE_MORE_ADMIN_NEEDED', firstApprovalPlacement: { decision: 'APPROVE' } } }));
  await page.route(`**/family-code-join/admin/requests/${REQUEST}/chat`, route => route.fulfill({ json: { canWrite: true, messages: [{ id: 'message', isMine: false, text: 'Hello, please check my place.' }] } }));
  await page.route('**/families/*/branches', route => route.fulfill({ json: { familyId: FAMILY, canCreate: true, branches: [
    { branchId: 'first', nameEnglish: 'First branch', isPrivate: false, admins: [], peopleCount: 5 },
    { branchId: 'second', nameEnglish: 'Second branch', isPrivate: false, admins: [], peopleCount: 4 },
  ] } }));
}
async function picture(page: Page, name: string, width: number) {
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  if (process.env.PORTAL50_SHOTS) {
    fs.mkdirSync(process.env.PORTAL50_SHOTS, { recursive: true });
    await page.screenshot({ path: `${process.env.PORTAL50_SHOTS}/${name}-${width}.png`, fullPage: true });
  }
}
for (const width of [1280, 390]) {
  test(`PORTAL-50 waiting, undo, person and child review at ${width}px`, async ({ page }) => {
    await setup(page); await page.setViewportSize({ width, height: 900 });
    await page.goto('/claims');
    await expect(page.getByRole('heading', { name: 'Decided by one admin' })).toBeVisible();
    await expect(page.getByText('Can be undone until', { exact: false })).toBeVisible();
    await expect(page.getByRole('link', { name: /Mina.*Hari/ })).toBeVisible();
    await picture(page, 'waiting-and-decisions', width);
    await page.getByRole('button', { name: 'Undo', exact: true }).click();
    await expect(page.getByText('Mina goes back to waiting and can no longer see the family.')).toBeVisible();
    await page.getByRole('button', { name: 'Undo decision', exact: true }).click();
    await expect(page.getByText(/This decision can no longer be undone/)).toBeVisible();
    await page.getByRole('link', { name: /Mina.*Hari/ }).click();
    await expect(page.getByRole('heading', { name: 'Mina', exact: true, level: 1 })).toBeVisible();
    await expect(page.getByText("Used Lila's code")).toBeVisible();
    await picture(page, 'person', width);
    await page.getByRole('button', { name: 'Another place', exact: true }).click();
    await expect(page.getByRole('heading', { name: 'Choose another place' })).toBeVisible();
    await picture(page, 'another-place', width);
    await page.getByRole('button', { name: 'Write to them', exact: true }).click();
    await expect(page.getByText('Hello, please check my place.')).toBeVisible();
    await picture(page, 'write-to-them', width);
    await page.getByRole('button', { name: 'Yes', exact: true }).click();
    await page.getByRole('button', { name: 'Yes, confirm', exact: true }).click();
    await expect(page.getByText('Your yes was saved. One more admin must also say yes.')).toBeVisible();
    await expect(page.getByRole('button', { name: 'Another place', exact: true })).toBeDisabled();
    await picture(page, 'child-second-review', width);
    await page.goto('/family-branches/join');
    await expect(page.getByText(/Two open branches become one open branch/)).toBeVisible();
    await picture(page, 'join-branches', width);
  });
}
test('PORTAL-50 switch off hides waiting list and blocks direct detail without requesting protected data', async ({ page }) => {
  await setup(page, false);
  const protectedCalls: string[] = [];
  page.on('request', request => { if (request.url().includes('/family-code-join/admin/')) protectedCalls.push(request.url()); });
  await page.goto('/claims');
  await expect(page.getByText('Joining with a family code is not available.')).toBeVisible();
  await expect(page.getByRole('heading', { name: 'People asking to join with a family code' })).toHaveCount(0);
  await page.goto(`/claims/family-code/${REQUEST}`);
  await expect(page.getByText('Joining with a family code is not available.')).toBeVisible();
  expect(protectedCalls).toEqual([]);
});
test('PORTAL-50 server alone flag shows immediate confirmation and hides applicant contacts', async ({ page }) => {
  await setup(page);
  const claim = { id: 'claim', status: 'PENDING_TIER1', claimantName: 'Mina', claimantEmail: 'fictional@example.invalid', claimantPhoneNumber: '0000000000', createdAt: '2026-12-25T12:00:00Z', relationshipDescription: 'This is my place.', targetPerson: { id: 'person', primaryNameEnglish: 'Mina Example', primaryNameNepali: '', branchName: 'Example branch' }, evidenceAttachments: [] };
  await page.route(url => url.pathname === '/claims', route => route.request().resourceType() === 'document' || route.request().headers()['rsc'] === '1' ? route.fallback() : route.fulfill({ json: [claim] }));
  await page.route('**/claims/to-decide?*', route => route.fulfill({ json: [{ id: 'claim', alone: true }] }));
  await page.route('**/claims/claim/tier2-review', route => route.fulfill({ json: { ...claim, status: 'APPROVED' } }));
  await page.goto('/claims');
  await page.getByRole('button').filter({ hasText: 'Mina Example' }).click();
  await expect(page.getByText('You are the only one who can confirm in this family, so your yes counts at once. You can undo it for 7 days.')).toBeVisible();
  await expect(page.getByText('fictional@example.invalid')).toHaveCount(0);
  await expect(page.getByText('0000000000')).toHaveCount(0);
  await page.getByRole('button', { name: 'Yes, confirm now', exact: true }).click();
  const decision = page.waitForRequest(request => request.url().endsWith('/claims/claim/tier2-review'));
  await page.getByRole('button', { name: 'Yes, link them', exact: true }).click();
  expect((await decision).postDataJSON()).toMatchObject({ decision: 'APPROVED' });
});
test('PORTAL-50 branch join describes retained family access and chosen admins', async ({ page }) => {
  await setup(page); await page.goto('/family-branches/join');
  await expect(page.getByText('Two open branches become one open branch; nobody loses access to the family. The selected admins will look after the combined branch.')).toBeVisible();
});
test('PORTAL-50 another place, chat and no send the documented bodies', async ({ page }) => {
  await setup(page);
  await page.route('**/genealogy/search?*', route => route.fulfill({ json: { items: [{ id: 'alternate', primaryNameEnglish: 'Mina Example', primaryNameNepali: '', branchName: 'Example branch' }] } }));
  await page.goto(`/claims/family-code/${REQUEST}`);
  await page.getByRole('button', { name: 'Another place', exact: true }).click();
  await page.getByPlaceholder('Search by English name…').fill('Mina');
  await page.getByRole('button', { name: /Mina Example/ }).click();
  await page.getByLabel('Why this place?').fill('They meant this record.');
  await page.getByRole('button', { name: 'Confirm this place', exact: true }).click();
  const another = page.waitForRequest(request => request.url().endsWith(`/${REQUEST}/decide`));
  await page.getByRole('button', { name: 'Yes, confirm', exact: true }).click();
  expect((await another).postDataJSON()).toEqual({ decision: 'OTHER_PLACE', existingPersonId: 'alternate', reason: 'They meant this record.' });
  await page.getByRole('button', { name: 'Refresh request', exact: true }).click();
  await page.getByRole('button', { name: 'Write to them', exact: true }).click();
  await page.getByLabel('Message', { exact: true }).fill('Which relative should we check with?');
  const message = page.waitForRequest(request => request.method() === 'POST' && request.url().endsWith(`/${REQUEST}/chat`));
  await page.getByRole('button', { name: 'Send message', exact: true }).click();
  expect((await message).postDataJSON()).toMatchObject({ text: 'Which relative should we check with?' });
  await page.getByRole('button', { name: 'No', exact: true }).click();
  const no = page.waitForRequest(request => request.url().endsWith(`/${REQUEST}/decide`));
  await page.getByRole('button', { name: 'No, do not add them', exact: true }).click();
  expect((await no).postDataJSON()).toEqual({ decision: 'DECLINE' });
});
for (const [code, message] of [
  ['CHILD_REVIEW_REQUIRED', 'A child needs another eligible person to confirm.'],
  ['SECOND_REVIEWER_MUST_DIFFER', 'You already said yes.'],
  ['CHILD_PLACEMENT_CHANGED', 'The place differs from the first yes.'],
  ['REQUEST_ALREADY_DECIDED', 'Somebody already answered this request.'],
]) {
  test(`PORTAL-50 explains ${code} and requires refresh before retry`, async ({ page }) => {
    await setup(page);
    await page.route(`**/family-code-join/admin/requests/${REQUEST}/decide`, route => route.fulfill({ status: 409, json: { errorCode: code } }));
    await page.goto(`/claims/family-code/${REQUEST}`);
    await page.getByRole('button', { name: 'Yes', exact: true }).click();
    await page.getByRole('button', { name: 'Yes, confirm', exact: true }).click();
    await expect(page.getByText(message, { exact: false })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Yes', exact: true })).toBeDisabled();
    await page.getByRole('button', { name: 'Refresh request', exact: true }).click();
    await expect(page.getByRole('button', { name: 'Yes', exact: true })).toBeEnabled();
  });
}
test('PORTAL-50 second reviewer sees the saved alternate place and sends it unchanged', async ({ page }) => {
  await setup(page);
  const placement = { decision: 'OTHER_PLACE', existingPersonId: 'alternate' };
  await page.route(`**/family-code-join/admin/requests/${REQUEST}`, route => route.fulfill({ json: { ...waiting, reviewState: 'ONE_MORE_ADMIN_NEEDED', firstApprovalPlacement: placement } }));
  await page.route('**/genealogy/people/alternate', route => route.fulfill({ json: { id: 'alternate', primaryNameEnglish: 'Mina Example' } }));
  await page.goto(`/claims/family-code/${REQUEST}`);
  await expect(page.getByText('Mina Example', { exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Yes', exact: true }).click();
  const yes = page.waitForRequest(request => request.url().endsWith(`/${REQUEST}/decide`));
  await page.getByRole('button', { name: 'Yes, confirm', exact: true }).click();
  expect((await yes).postDataJSON()).toEqual(placement);
});
