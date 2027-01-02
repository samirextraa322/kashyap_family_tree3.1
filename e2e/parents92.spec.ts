import { test, expect, Page } from '@playwright/test';

// PARENTS-92. Mocked API; made-up people only.
const shots = process.env.UI_SNAPSHOT_DIR;
const id = (n: number) => `00000000-0000-4000-8000-0000000000${String(n).padStart(2, '0')}`;

async function open(page: Page, secondName: string | null) {
  const user = { id: id(99), phoneNumber: '+9779800000001', roles: ['BRANCH_ADMIN'] };
  const request = {
    id: id(1), type: 'ADD_CHILD', status: 'PENDING', requesterUserId: id(3), targetPersonId: id(2),
    baseVersion: 1, version: 1, createdAt: '2026-01-01T00:00:00.000Z', updatedAt: '2026-01-01T00:00:00.000Z',
    proposedChanges: { primaryNameEnglish: 'Fictional Child', secondParentPersonId: id(4) },
    currentSnapshot: { primaryNameEnglish: 'Fictional Father' },
  };
  await page.route('**/*', (route) => {
    const r = route.request();
    if (!['fetch', 'xhr'].includes(r.resourceType()) || r.url().includes('_rsc')) return route.fallback();
    const path = new URL(r.url()).pathname;
    if (path.endsWith('/auth/refresh')) return route.fulfill({ json: { accessToken: 'mock-token', user } });
    if (path.endsWith('/auth/mfa/status')) return route.fulfill({ json: { required: false, verified: true } });
    if (path.endsWith('/families/mine')) return route.fulfill({ json: { families: [], canStartFamily: false } });
    if (path.endsWith(`/genealogy/people/${id(4)}`)) {
      return secondName
        ? route.fulfill({ json: { id: id(4), primaryNameEnglish: secondName } })
        : route.fulfill({ status: 404, json: { message: 'Not found' } });
    }
    if (path.endsWith(`/change-requests/${id(1)}`)) return route.fulfill({ json: request });
    if (path.endsWith('/change-requests')) return route.fulfill({ json: [request] });
    return route.fulfill({ json: [] });
  });
  await page.goto('/change-requests');
  await page.getByRole('button', { name: /Fictional/ }).first().click();
}

for (const [label, name, said] of [
  ['both parents in one sentence', 'Fictional Mother', 'Fictional Mother'],
  ['a name that may not be read is said plainly', null, 'another parent you cannot see'],
] as const) {
  test(label, async ({ page }) => {
    await open(page, name);
    await expect(page.getByRole('heading', {
      name: `A family member asks to add Fictional Child as a child of Fictional Father and ${said}.`,
    })).toBeVisible();
    // The other parent's id means nothing to a volunteer.
    await expect(page.getByText(id(4))).toHaveCount(0);
    if (shots) await page.screenshot({ path: `${shots}/portal-${name ? 'both' : 'hidden'}.png`, fullPage: true });
  });
}
