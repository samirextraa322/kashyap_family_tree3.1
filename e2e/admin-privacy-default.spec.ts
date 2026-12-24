import { test, expect } from '@playwright/test';

// Mocked API: a person added by an administrator must not be published by the portal itself.
const user = { id: '00000000-0000-4000-8000-000000000099', phoneNumber: '+9779800000001', roles: ['SUPER_ADMIN'] };

test('adding a person sends no visibility unless one is chosen, and never PUBLIC', async ({ page }) => {
  const bodies: Record<string, unknown>[] = [];
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => route.fulfill({ json: { accessToken: 'mock-token', user } }));
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
  await page.route('**/genealogy/search**', (route) => route.fulfill({ json: { items: [], total: 0 } }));
  await page.route('**/genealogy/branches', (route) =>
    route.fulfill({ json: [{ id: 'branch-1', nameEnglish: 'Fictional branch', nameNepali: 'काल्पनिक', code: 'F' }] }),
  );
  await page.route('**/genealogy/people', (route) => {
    bodies.push(route.request().postDataJSON());
    return route.fulfill({ status: 201, json: {} });
  });
  await page.goto('/people');
  const add = async (choose?: string) => {
    await page.getByRole('button', { name: 'Add person' }).click();
    await page.getByLabel('First name in Nepali').fill('काल्पनिक');
    await expect(page.getByLabel('Who can see this')).toHaveValue('');
    if (choose) await page.getByLabel('Who can see this').selectOption(choose);
    await page.locator('#add-justification').fill('Fictional family record');
    await page.getByRole('button', { name: 'Save person' }).click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
  };
  await add();
  await add('PRIVATE');
  for (const field of ['dobVisibility', 'phoneVisibility', 'addressVisibility']) {
    expect(bodies[0]).not.toHaveProperty(field);
    expect(bodies[1][field]).toBe('PRIVATE');
  }
  expect(JSON.stringify(bodies)).not.toContain('"PUBLIC"');
});
