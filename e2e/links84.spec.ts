import { test, expect, type Page } from '@playwright/test';

const personId = '00000000-0000-4000-8000-000000000001';
const parentId = '00000000-0000-4000-8000-000000000002';
const newId = '00000000-0000-4000-8000-000000000003';
const spouseId = '00000000-0000-4000-8000-000000000004';
const summary = (id: string, name: string) => ({ id, primaryNameNepali: name, primaryNameEnglish: name, gender: 'MALE', livingStatus: 'LIVING', generation: 3 });
const parent = (id = parentId, name = 'Fictional Wrong Parent') => ({ id, personId: id, parentType: 'BIOLOGICAL', person: summary(id, name) });
const record = () => ({ ...summary(personId, 'Fictional Child'), names: [], version: 1, isArchived: false, isClaimed: false, parents: [parent()], children: [], spouses: [{ id: spouseId, spousePersonId: spouseId, status: 'CURRENT', person: summary(spouseId, 'Fictional Spouse') }] });

async function setup(page: Page, roles = ['SUPER_ADMIN']) {
  await page.route('**/*', route => ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc') ? route.fulfill({ json: [] }) : route.fallback());
  await page.route('**/auth/refresh', route => route.fulfill({ json: { accessToken: 'mock-token', user: { id: newId, roles } } }));
  await page.route('**/auth/mfa/status', route => route.fulfill({ json: { required: false, verified: true } }));
  await page.route(`**/genealogy/people/${personId}`, route => route.fulfill({ json: record() }));
  await page.route('**/genealogy/search?*', route => route.fulfill({ json: { items: [summary(newId, 'Fictional Correct Parent')], total: 1 } }));
}
const snap = async (page: Page, name: string) => {
  if (process.env.PORTAL_PICTURES) await page.screenshot({ path: `${process.env.PORTAL_PICTURES}/${name}-${page.viewportSize()!.width}.png` });
};
async function family(page: Page) {
  await page.goto(`/people/${personId}?tab=family`);
  await page.getByRole('button', { name: 'Correct link', exact: true }).first().click();
}
async function replacement(page: Page) {
  await family(page);
  await page.getByLabel('What needs correcting?').selectOption('replace');
  await page.getByLabel('Choose the correct parent first').fill('Fictional');
  await page.getByRole('button', { name: /Fictional Correct Parent/ }).click();
}

for (const width of [320, 1280]) {
  test.describe(`LINKS-84 at ${width}px`, () => {
    test.use({ viewport: { width, height: 800 } });
    test.beforeEach(async ({ page }) => setup(page));

    test('LINKS-84-01 names both people and explains removal before sending', async ({ page }) => {
      let writes = 0;
      await page.route(`**/genealogy/people/${personId}/parents/${parentId}`, route => { writes++; return route.fulfill({ json: { success: true } }); });
      await family(page);
      const dialog = page.getByRole('dialog');
      await expect(dialog).toContainText('Fictional Child and Fictional Wrong Parent');
      await expect(dialog).toContainText('biological parent link');
      await expect(dialog).toContainText('their posts stay');
      expect(writes).toBe(0);
      await page.getByLabel('What needs correcting?').selectOption('remove');
      await dialog.getByRole('button', { name: 'Confirm change' }).focus();
      await page.keyboard.press('Enter');
      await expect(dialog).toContainText('was removed');
      expect(writes).toBe(1);
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
    });

    // The one request that replaces; the two older routes must not be touched by a replacement.
    const replaceRoute = `**/genealogy/people/${personId}/parents/replace`;
    async function twoStepWrites(page: Page) {
      const writes: string[] = [];
      await page.route(`**/genealogy/people/${personId}/parents`, route => { writes.push('add'); return route.fulfill({ json: { success: true } }); });
      await page.route(`**/genealogy/people/${personId}/parents/${parentId}`, route => { writes.push('remove'); return route.fulfill({ json: { success: true } }); });
      return writes;
    }

    test('LINKS-84-02 replaces the wrong parent with one request', async ({ page }) => {
      const other = await twoStepWrites(page);
      const bodies: unknown[] = [];
      await page.route(replaceRoute, route => { bodies.push(route.request().postDataJSON()); return route.fulfill({ json: { success: true } }); });
      await replacement(page);
      await expect(page.getByRole('dialog')).toContainText('Wrong parent');
      await expect(page.getByRole('dialog')).toContainText('Correct parent');
      await expect(page.getByRole('dialog')).toContainText('Both changes are made together');
      await snap(page, 'replace');
      await page.getByRole('button', { name: 'Confirm change' }).click();
      await expect(page.getByRole('status')).toContainText('Fictional Correct Parent is now linked as parent');
      await expect(page.getByRole('button', { name: 'Confirm change' })).toHaveCount(0);
      expect(bodies).toEqual([{ oldParentId: parentId, newParentId: newId, parentType: 'BIOLOGICAL', oldParentType: 'BIOLOGICAL' }]);
      expect(other).toEqual([]);
    });

    test('LINKS-84-12 says that somebody else corrected the link meanwhile', async ({ page }) => {
      await page.route(replaceRoute, route => route.fulfill({ status: 409, json: { errorCode: 'PARENT_LINK_CHANGED', message: 'Server words' } }));
      await replacement(page);
      await page.getByRole('button', { name: 'Confirm change' }).click();
      await expect(page.getByRole('status')).toHaveText('Somebody else corrected this meanwhile. Please look again.');
      await expect(page.getByRole('button', { name: 'Confirm change' })).toHaveCount(0);
      await snap(page, 'changed-meanwhile');
    });

    test('LINKS-84-13 an older server changes nothing and says so', async ({ page }) => {
      const other = await twoStepWrites(page);
      await page.route(replaceRoute, route => route.fulfill({ status: 404, json: { message: `Cannot POST /genealogy/people/${personId}/parents/replace` } }));
      await replacement(page);
      await page.getByRole('button', { name: 'Confirm change' }).click();
      await expect(page.getByRole('status')).toHaveText('The correction could not be made. Nothing was changed.');
      expect(other).toEqual([]);
    });

    test('LINKS-84-11 a refused or impossible choice leaves another one open', async ({ page }) => {
      let tries = 0;
      await page.route(replaceRoute, route => { tries++; return route.fulfill({ status: 400, json: { message: 'This would make a loop in the family tree.' } }); });
      await replacement(page);
      await page.getByRole('button', { name: 'Confirm change' }).click();
      await expect(page.getByRole('status')).toContainText('The change was refused');
      expect(tries).toBe(1);
      await expect(page.getByLabel('What needs correcting?')).toBeEnabled();
      await page.getByLabel('What needs correcting?').selectOption('remove');
      await expect(page.getByRole('button', { name: 'Confirm change' })).toBeEnabled();
    });

    test('LINKS-84-03 a lost reply requires a read before anything is sent again', async ({ page }) => {
      let sent = 0;
      let reads = 0;
      let saved = false;
      await page.route(`**/genealogy/people/${personId}`, route => { reads++; return route.fulfill({ json: { ...record(), parents: saved ? [parent(newId, 'Fictional Correct Parent')] : [parent()] } }); });
      await page.route(replaceRoute, route => { sent++; saved = sent > 1; return route.abort(); });
      await replacement(page);
      await page.getByRole('button', { name: 'Confirm change' }).click();
      await expect(page.getByRole('button', { name: 'Confirm change' })).toHaveCount(0);
      await page.getByRole('button', { name: 'Check record' }).click();
      await expect(page.getByRole('status')).toContainText('nothing was changed');
      await page.getByRole('button', { name: 'Confirm change' }).click();
      await page.getByRole('button', { name: 'Check record' }).click();
      await expect(page.getByRole('status')).toContainText('the requested change is recorded');
      expect(sent).toBe(2);
      expect(reads).toBeGreaterThanOrEqual(3);
    });

    test('LINKS-84-04 records divorce without deleting the spouse link', async ({ page }) => {
      let body: unknown;
      await page.route(`**/genealogy/people/${personId}/spouses`, route => { body = route.request().postDataJSON(); return route.fulfill({ json: { success: true } }); });
      await page.goto(`/people/${personId}?tab=family`);
      await page.getByRole('button', { name: 'Correct link', exact: true }).nth(1).click();
      await page.getByLabel('What needs correcting?').selectOption('status');
      await page.getByLabel('Marriage now').selectOption('DIVORCED');
      await snap(page, 'divorce');
      await expect(page.getByRole('dialog')).toContainText('Children keep their links to both parents');
      await expect(page.getByRole('dialog')).toContainText('no longer lets the two families see each other');
      await page.getByRole('button', { name: 'Confirm change' }).click();
      await expect(page.getByRole('status')).toContainText('recorded as divorced');
      expect(body).toEqual({ spouseId, status: 'DIVORCED' });
    });

    test('LINKS-84-07 failed record check keeps retry blocked', async ({ page }) => {
      await page.route(`**/genealogy/people/${personId}/parents/${parentId}`, route => route.abort());
      await family(page);
      await page.getByLabel('What needs correcting?').selectOption('remove');
      await page.getByRole('button', { name: 'Confirm change' }).click();
      await page.route(`**/genealogy/people/${personId}`, route => route.fulfill({ status: 503, json: { message: 'Unavailable' } }));
      await page.getByRole('button', { name: 'Check record' }).click();
      await expect(page.getByRole('status')).toContainText('We could not check');
      await expect(page.getByRole('button', { name: 'Confirm change' })).toHaveCount(0);
    });

    test('LINKS-84-08 dates keep BS and the recorded AD together', async ({ page }) => {
      await page.route(`**/genealogy/people/${personId}`, route => route.fulfill({ json: { ...record(), birthDateBs: '2000-01-01', birthDateAd: '1943-04-14' } }));
      await page.goto(`/people/${personId}`);
      await expect(page.getByRole('tabpanel')).toContainText('2000-01-01 BS · 1943-04-14 AD');
    });

    test('LINKS-84-09 branch administrator is told who can archive', async ({ page }) => {
      await page.route('**/auth/refresh', route => route.fulfill({ json: { accessToken: 'mock-token', user: { id: newId, roles: ['BRANCH_ADMIN'] } } }));
      await page.route('**/families/mine', route => route.fulfill({ json: { families: [], hasAppRole: true } }));
      await page.goto(`/people/${personId}`);
      await expect(page.getByRole('button', { name: 'Archive', exact: true })).toHaveCount(0);
      await expect(page.getByText('An entry made by mistake can be archived only', { exact: false })).toBeVisible();
    });

    test('LINKS-84-10 a lost details save keeps the form and blocks resending until checked', async ({ page }) => {
      await page.route(`**/genealogy/people/${personId}`, route => route.request().method() === 'PATCH' ? route.abort() : route.fulfill({ json: record() }));
      await page.goto(`/people/${personId}`);
      await page.getByRole('button', { name: 'Edit', exact: true }).click();
      await page.getByLabel('First name in Nepali', { exact: true }).fill('Fictional');
      await page.getByLabel('Why are you making this change?').fill('Fictional correction with evidence');
      await page.getByRole('button', { name: 'Save changes' }).click();
      await expect(page.getByRole('button', { name: 'Save changes' })).toBeDisabled();
      await expect(page.getByLabel('Why are you making this change?')).toHaveValue('Fictional correction with evidence');
      await page.getByRole('button', { name: 'Check saved details' }).click();
      await expect(page.getByRole('button', { name: 'Save changes' })).toBeEnabled();
    });

    test('LINKS-84-05 archive names the person and explains retained records and restore', async ({ page }) => {
      await page.goto(`/people/${personId}`);
      await page.getByRole('button', { name: 'Archive', exact: true }).click();
      const dialog = page.getByRole('dialog');
      await expect(dialog).toContainText('Archive Fictional Child?');
      await expect(dialog).toContainText('family links, posts and account stay');
      await snap(page, 'archive');
      await expect(dialog).toContainText('You can bring them back later');
    });

    test('LINKS-84-06 lost archive reply must be checked before retry', async ({ page }) => {
      let writes = 0;
      await page.route(`**/genealogy/people/${personId}/archive`, route => { writes++; return route.abort(); });
      await page.goto(`/people/${personId}`);
      await page.getByRole('button', { name: 'Archive', exact: true }).click();
      await page.getByLabel('Reason for archiving').fill('Fictional entry made by mistake');
      const submit = page.getByRole('dialog').getByRole('button', { name: 'Archive', exact: true });
      await submit.click();
      await expect(submit).toBeDisabled();
      await page.getByRole('button', { name: 'Check record' }).click();
      await expect(submit).toBeEnabled();
      expect(writes).toBe(1);
    });
  });
}
