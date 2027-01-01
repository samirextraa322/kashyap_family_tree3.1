import { test, expect, type Page } from '@playwright/test';

const id = '00000000-0000-4000-8000-000000000086';
const summary = { id, primaryNameNepali: 'Fictional Archived Person', primaryNameEnglish: 'Fictional Archived Person', gender: 'MALE', livingStatus: 'LIVING', generation: 3, branchId: 'fictional-branch', branchName: 'Fictional Branch', isClaimed: false, version: 2 };
async function setup(page: Page, roles = ['CENTRAL_ADMIN']) {
  const state = { archived: true, writes: 0, failRead: false, reply: 'ok' as 'ok' | 'lost' | 'refused' | 'lost-unsaved' };
  await page.route('**/*', route => ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc') ? route.fulfill({ json: [] }) : route.fallback());
  await page.route('**/auth/refresh', route => route.fulfill({ json: { accessToken: 'mock-token', user: { id: 'fictional-admin', roles } } }));
  await page.route('**/auth/mfa/status', route => route.fulfill({ json: { required: false, verified: true } }));
  await page.route('**/genealogy/search?*', route => {
    const include = new URL(route.request().url()).searchParams.get('includeArchived') === 'true';
    return route.fulfill({ json: { items: include || !state.archived ? [{ ...summary, isArchived: state.archived }] : [], total: include || !state.archived ? 1 : 0 } });
  });
  await page.route(`**/genealogy/people/${id}`, route => state.failRead ? route.abort() : route.fulfill({ json: { ...summary, names: [], isArchived: state.archived, parents: [], spouses: [], children: [] } }));
  await page.route(`**/genealogy/people/${id}/restore`, async route => {
    state.writes++;
    expect(route.request().method()).toBe('POST');
    expect(route.request().postDataJSON()).toEqual({ reason: 'Fictional archive corrected' });
    if (state.reply === 'refused') return route.fulfill({ status: 409, json: { message: 'Merged records cannot be brought back' } });
    if (state.reply !== 'lost-unsaved') state.archived = false;
    return state.reply === 'ok' ? route.fulfill({ json: { success: true } }) : route.abort();
  });
  return state;
}
async function openRestore(page: Page) {
  await page.goto(`/people/${id}`);
  await page.getByRole('button', { name: 'Bring back', exact: true }).click();
  return page.getByRole('dialog');
}
for (const width of [320, 1280]) {
  test.describe(`UNDO-86 at ${width}px`, () => {
    test.use({ viewport: { width, height: 800 } });
    test('UNDO-86-E01 find an Archived entry, review consequences and write a reason before bringing it back', async ({ page }) => {
      const state = await setup(page);
      await page.goto('/people');
      await page.getByLabel('Include archived people').check();
      const profile = page.getByRole('link', { name: 'Open profile', exact: true });
      const desktopProfile = page.locator('#main-content').getByRole('link', { name: 'Profile', exact: true });
      await expect(page.getByText('Archived', { exact: true }).filter({ visible: true }).first()).toBeVisible();
      await (width < 640 ? profile : desktopProfile).click();
      await page.getByRole('button', { name: 'Bring back', exact: true }).click();
      const dialog = page.getByRole('dialog');
      await expect(dialog).toContainText('Bring back Fictional Archived Person?');
      await expect(dialog).toContainText('with the family links they had');
      await expect(dialog).toContainText('Nobody gets a message');
      const confirm = dialog.getByRole('button', { name: 'Bring back', exact: true });
      await expect(confirm).toBeDisabled();
      expect(state.writes).toBe(0);
      await page.getByLabel('Reason for bringing back').fill('Fictional archive corrected');
      // The page is never wider than the screen, not even while it loads again.
      await page.evaluate(() => { const w = window as unknown as { widest: number }; w.widest = 0;
        const look = () => { w.widest = Math.max(w.widest, document.documentElement.scrollWidth - innerWidth); requestAnimationFrame(look); }; look(); });
      await confirm.focus(); await page.keyboard.press('Enter');
      await expect(dialog.getByRole('status')).toHaveText('This person is back.');
      expect(state.writes).toBe(1);
      await dialog.getByRole('button', { name: 'Done', exact: true }).click();
      await expect(page.getByText('Archived', { exact: true })).toHaveCount(0);
      expect(await page.evaluate(() => (window as unknown as { widest: number }).widest)).toBeLessThanOrEqual(0);
    });
    test('UNDO-86-E02 lost successful reply checks without a second write; a failed check stays blocked', async ({ page }) => {
      const state = await setup(page); state.reply = 'lost';
      const dialog = await openRestore(page);
      await page.getByLabel('Reason for bringing back').fill('Fictional archive corrected');
      await dialog.getByRole('button', { name: 'Bring back', exact: true }).click();
      await expect(dialog).toContainText('The reply did not arrive');
      state.failRead = true;
      await dialog.getByRole('button', { name: 'Check record' }).click();
      await expect(dialog).toContainText('We could not read this record');
      expect(state.writes).toBe(1);
      state.failRead = false;
      await dialog.getByRole('button', { name: 'Check record' }).click();
      await expect(dialog.getByRole('status')).toHaveText('Checked: this person is back.');
      expect(state.writes).toBe(1);
    });
    test('UNDO-86-E03 checked unsaved reply permits retry and preserves the reason; refusal stays in the dialog', async ({ page }) => {
      const state = await setup(page); state.reply = 'lost-unsaved';
      const dialog = await openRestore(page);
      await page.getByLabel('Reason for bringing back').fill('Fictional archive corrected');
      await dialog.getByRole('button', { name: 'Bring back', exact: true }).click();
      await dialog.getByRole('button', { name: 'Check record' }).click();
      await expect(dialog).toContainText('still archived');
      expect(state.writes).toBe(1);
      await expect(page.getByLabel('Reason for bringing back')).toHaveValue('Fictional archive corrected');
      state.reply = 'refused';
      await dialog.getByRole('button', { name: 'Bring back', exact: true }).click();
      await expect(dialog).toContainText('Merged records cannot be brought back');
      await expect(page.getByLabel('Reason for bringing back')).toHaveValue('Fictional archive corrected');
      expect(state.writes).toBe(2);
    });
    test('UNDO-86-E04 branch administrators have no restore controls or archived directory option', async ({ page }) => {
      await setup(page, ['BRANCH_ADMIN']);
      await page.goto('/people');
      await expect(page.getByLabel('Include archived people')).toHaveCount(0);
      await page.goto(`/people/${id}`);
      await expect(page.getByText('Archived', { exact: true })).toBeVisible();
      await expect(page.getByRole('button', { name: 'Bring back', exact: true })).toHaveCount(0);
    });
    test('UNDO-86-E05 audit uses a plain restore name and searches its recorded action', async ({ page }) => {
      await setup(page);
      let searched = false;
      await page.route('**/audit?*', route => {
        if (new URL(route.request().url()).searchParams.get('action') === 'GENEALOGY_RESTORE_PERSON') searched = true;
        return route.fulfill({ json: { items: [{ id, createdAt: '2026-01-01T00:00:00Z', action: 'GENEALOGY_RESTORE_PERSON', entityType: 'person', entityId: id, currentRecordHash: 'fictional' }], nextCursor: null } });
      });
      await page.goto('/audit');
      await expect(page.getByText('Person brought back', { exact: true }).filter({ visible: true }).first()).toBeVisible();
      await page.getByLabel('Action', { exact: true }).fill('Person brought back');
      await page.getByLabel('Action', { exact: true }).press('Enter');
      await expect.poll(() => searched).toBe(true);
    });
  });
}
