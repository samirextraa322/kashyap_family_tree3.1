import { test, expect, Page } from '@playwright/test';

// Mocked API tests for safe duplicate review: stale-response guards, ID consistency,
// conflict resolution fieldResolutions, and mobile layout. All names and IDs are made up.
const ADMIN_USER = {
  id: '00000000-0000-4000-8000-000000000099',
  phoneNumber: '+9779800000001',
  roles: ['SUPER_ADMIN'],
};

const SIGNALS = {
  nameSimilarity: 0.92,
  matchingNames: [],
  birthYearDiff: 0,
  sameBranch: true,
  sharedParentsCount: 1,
  reasons: [],
};

function makeDeferred<T>() {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>((res) => {
    resolve = res;
  });
  return { promise, resolve };
}

function makePerson(id: string, nameEn: string, overrides: Record<string, unknown> = {}) {
  return {
    id,
    primaryNameNepali: nameEn,
    primaryNameEnglish: nameEn,
    gender: 'MALE',
    livingStatus: 'LIVING',
    generation: 3,
    branchId: '00000000-0000-4000-8000-000000000010',
    branchName: 'Fictional Branch',
    isClaimed: false,
    version: 1,
    parents: [],
    spouses: [],
    children: [],
    ...overrides,
  };
}

function makeCandidate(
  id: string,
  personA: ReturnType<typeof makePerson>,
  personB: ReturnType<typeof makePerson>,
  status = 'DETECTED',
) {
  return {
    id,
    personAId: personA.id,
    personBId: personB.id,
    personA,
    personB,
    confidenceScore: 0.92,
    detectionSignals: SIGNALS,
    status,
    createdAt: '2026-01-01T00:00:00.000Z',
  };
}

async function signIn(page: Page) {
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) =>
    route.fulfill({ json: { accessToken: 'mock-token', user: ADMIN_USER } }),
  );
  await page.route('**/auth/mfa/status', (route) =>
    route.fulfill({ json: { required: false, verified: true } }),
  );
}

test('a late first comparison answer never shows or merges the wrong pair', async ({ page }) => {
  await signIn(page);

  const pA1 = makePerson('00000000-0000-4000-8000-000000000101', 'Fictional First One', { version: 2 });
  const pB1 = makePerson('00000000-0000-4000-8000-000000000102', 'Fictional First Two', { version: 2 });
  const pA2 = makePerson('00000000-0000-4000-8000-000000000201', 'Fictional Second One', { version: 5 });
  const pB2 = makePerson('00000000-0000-4000-8000-000000000202', 'Fictional Second Two', { version: 6 });

  const cand1 = makeCandidate('cand-1', pA1, pB1);
  const cand2 = makeCandidate('cand-2', pA2, pB2);

  const firstCompareGate = makeDeferred<void>();
  let firstCompareStarted = false;
  const merges: Array<Record<string, unknown>> = [];

  await page.route('**/genealogy/duplicates/candidates?*', (route) =>
    route.fulfill({ json: { items: [cand1, cand2], total: 2 } }),
  );
  await page.route('**/genealogy/duplicates/compare?*', async (route) => {
    const url = new URL(route.request().url());
    if (url.searchParams.get('candidateId') === 'cand-1') {
      firstCompareStarted = true;
      await firstCompareGate.promise;
      await route.fulfill({
        json: {
          candidateId: 'cand-1',
          personA: pA1,
          personB: pB1,
          confidenceScore: 0.92,
          detectionSignals: SIGNALS,
          fieldDifferences: [],
          sharedRelationships: { parents: [], spouses: [], children: [] },
        },
      });
      return;
    }
    await route.fulfill({
      json: {
        candidateId: 'cand-2',
        personA: pA2,
        personB: pB2,
        confidenceScore: 0.92,
        detectionSignals: SIGNALS,
        fieldDifferences: [],
        sharedRelationships: { parents: [], spouses: [], children: [] },
      },
    });
  });
  await page.route('**/genealogy/duplicates/merge', async (route) => {
    merges.push(route.request().postDataJSON() as Record<string, unknown>);
    await route.fulfill({
      status: 201,
      json: {
        canonicalPersonId: pA2.id,
        mergedPersonId: pB2.id,
        migratedParentLinksCount: 0,
        migratedChildLinksCount: 0,
        migratedSpouseLinksCount: 0,
        migratedClaimsCount: 0,
        migratedRequestsCount: 0,
        executedAt: '2026-01-02T00:00:00.000Z',
      },
    });
  });

  await page.goto('/duplicates');
  await expect.poll(() => firstCompareStarted).toBe(true);

  // Switch to the second pair while the first comparison is still in flight.
  await page.getByRole('button', { name: /Fictional Second One/ }).click();
  const comparisonArea = page.locator('[aria-label="Person comparison"]');
  await expect(comparisonArea).toContainText('Fictional Second One');
  await expect(comparisonArea).toContainText('Fictional Second Two');

  // Release the stale first response and confirm it never replaces the second pair.
  firstCompareGate.resolve();
  await page.waitForTimeout(150);
  await expect(comparisonArea).toContainText('Fictional Second One');
  await expect(comparisonArea).not.toContainText('Fictional First One');

  await page.locator('#merge-justification').fill('Confirmed same fictional person');
  await page.getByRole('button', { name: /^Same person$/ }).click();
  await page.getByRole('button', { name: 'Merge for good' }).click();

  await expect.poll(() => merges.length).toBe(1);
  expect(merges[0]).toMatchObject({
    survivingPersonId: pA2.id,
    mergedPersonId: pB2.id,
    survivingPersonVersion: 5,
    mergedPersonVersion: 6,
  });
});

test('a late list response after changing the filter never overwrites the newer list', async ({ page }) => {
  await signIn(page);

  const waitingA = makePerson('00000000-0000-4000-8000-000000000301', 'Fictional Waiting A');
  const waitingB = makePerson('00000000-0000-4000-8000-000000000302', 'Fictional Waiting B');
  const dismissedA = makePerson('00000000-0000-4000-8000-000000000401', 'Fictional Dismissed A');
  const dismissedB = makePerson('00000000-0000-4000-8000-000000000402', 'Fictional Dismissed B');

  const waitingGate = makeDeferred<void>();
  let waitingStarted = false;

  await page.route('**/genealogy/duplicates/candidates?*', async (route) => {
    const status = new URL(route.request().url()).searchParams.get('status');
    if (status === 'DETECTED') {
      waitingStarted = true;
      await waitingGate.promise;
      await route.fulfill({ json: { items: [makeCandidate('cand-wait', waitingA, waitingB, 'DETECTED')], total: 1 } });
      return;
    }
    await route.fulfill({
      json: { items: [makeCandidate('cand-dismiss', dismissedA, dismissedB, 'NOT_A_DUPLICATE')], total: 1 },
    });
  });
  await page.route('**/genealogy/duplicates/compare?*', (route) =>
    route.fulfill({
      json: {
        candidateId: 'cand-dismiss',
        personA: dismissedA,
        personB: dismissedB,
        confidenceScore: 0.9,
        detectionSignals: SIGNALS,
        fieldDifferences: [],
        sharedRelationships: { parents: [], spouses: [], children: [] },
      },
    }),
  );

  await page.goto('/duplicates');
  await expect.poll(() => waitingStarted).toBe(true);

  await page.getByLabel('Filter duplicate status').selectOption('NOT_A_DUPLICATE');
  await expect(page.getByText('Fictional Dismissed A').first()).toBeVisible();

  waitingGate.resolve();
  await page.waitForTimeout(150);
  await expect(page.getByText('Fictional Dismissed A').first()).toBeVisible();
  await expect(page.getByText('Fictional Waiting A')).toHaveCount(0);
});

test('every material conflict must be chosen and is sent with the exact server key', async ({ page }) => {
  await signIn(page);

  const pA = makePerson('00000000-0000-4000-8000-000000000501', 'Fictional North', {
    generation: 3,
    gender: 'MALE',
    livingStatus: 'LIVING',
    birthYearBs: 2040,
    birthDateBs: '2040-05-01',
    birthPlace: 'Fictional Valley',
    deathYearBs: 2075,
    deathPlace: 'Fictional Town',
    gotra: 'Fictional Gotra A',
    moolGhar: 'Fictional House A',
  });
  const pB = makePerson('00000000-0000-4000-8000-000000000502', 'Fictional South', {
    generation: 4,
    gender: 'FEMALE',
    livingStatus: 'DECEASED',
    birthYearBs: 2042,
    birthPlace: 'Fictional Hill',
    deathYearBs: 2076,
    deathPlace: 'Fictional City',
    gotra: 'Fictional Gotra B',
    moolGhar: 'Fictional House B',
  });
  const merges: Array<Record<string, unknown>> = [];

  await page.route('**/genealogy/duplicates/candidates?*', (route) =>
    route.fulfill({ json: { items: [makeCandidate('cand-conflict', pA, pB)], total: 1 } }),
  );
  await page.route('**/genealogy/duplicates/compare?*', (route) =>
    route.fulfill({
      json: {
        candidateId: 'cand-conflict',
        personA: pA,
        personB: pB,
        confidenceScore: 0.9,
        detectionSignals: SIGNALS,
        fieldDifferences: [],
        sharedRelationships: { parents: [], spouses: [], children: [] },
      },
    }),
  );
  await page.route('**/genealogy/duplicates/merge', async (route) => {
    merges.push(route.request().postDataJSON() as Record<string, unknown>);
    await route.fulfill({
      status: 201,
      json: {
        canonicalPersonId: pA.id,
        mergedPersonId: pB.id,
        migratedParentLinksCount: 0,
        migratedChildLinksCount: 0,
        migratedSpouseLinksCount: 0,
        migratedClaimsCount: 0,
        migratedRequestsCount: 0,
        executedAt: '2026-01-02T00:00:00.000Z',
      },
    });
  });

  await page.goto('/duplicates');
  await page.locator('#merge-justification').fill('Checked with fictional family book');

  const submitBtn = page.getByRole('button', { name: /Same person/ });
  await expect(submitBtn).toBeDisabled();
  await expect(submitBtn).toContainText('choose 9 details');

  const labels = [
    'Generation',
    'Gender',
    'Living status',
    'Birth year (BS)',
    'Birth place',
    'Death year (BS)',
    'Death place',
    'Gotra',
    'Mool ghar',
  ];
  for (const label of labels) {
    const group = page.getByRole('group', { name: new RegExp(`${label.replace(/[()]/g, '\\$&')} — Which is right\\?`) });
    await expect(group.getByRole('radio').nth(0)).not.toBeChecked();
    await expect(group.getByRole('radio').nth(1)).not.toBeChecked();
    await group.getByRole('radio').nth(1).check();
  }

  await expect(submitBtn).toBeEnabled();
  await expect(submitBtn).toHaveText('Same person');

  await submitBtn.click();
  await page.getByRole('button', { name: 'Merge for good' }).click();

  await expect.poll(() => merges.length).toBe(1);
  expect(merges[0].fieldResolutions).toEqual({
    generation: 4,
    gender: 'FEMALE',
    living_status: 'DECEASED',
    birth_year_bs: 2042,
    // The record with the right year has no exact date, so the other record's date goes.
    birth_date_bs: null,
    birth_date_ad: null,
    birth_place: 'Fictional Hill',
    death_year_bs: 2076,
    death_date_bs: null,
    death_date_ad: null,
    death_place: 'Fictional City',
    gotra: 'Fictional Gotra B',
    mool_ghar: 'Fictional House B',
  });
});

test('single-sided values are pre-selected and contradictory dates must be chosen', async ({ page }) => {
  await signIn(page);

  const early = makePerson('00000000-0000-4000-8000-000000000601', 'Fictional Early', {
    livingStatus: 'DECEASED',
    deathDateAd: '1950-01-01',
  });
  const late = makePerson('00000000-0000-4000-8000-000000000602', 'Fictional Late', {
    livingStatus: 'DECEASED',
    birthDateAd: '1990-01-01',
    birthPlace: 'Fictional Hamlet',
  });
  const merges: Array<Record<string, unknown>> = [];

  await page.route('**/genealogy/duplicates/candidates?*', (route) =>
    route.fulfill({ json: { items: [makeCandidate('cand-dates', early, late)], total: 1 } }),
  );
  await page.route('**/genealogy/duplicates/compare?*', (route) =>
    route.fulfill({
      json: {
        candidateId: 'cand-dates',
        personA: early,
        personB: late,
        confidenceScore: 0.9,
        detectionSignals: SIGNALS,
        fieldDifferences: [],
        sharedRelationships: { parents: [], spouses: [], children: [] },
      },
    }),
  );
  await page.route('**/genealogy/duplicates/merge', async (route) => {
    merges.push(route.request().postDataJSON() as Record<string, unknown>);
    await route.fulfill({
      status: 201,
      json: {
        canonicalPersonId: early.id,
        mergedPersonId: late.id,
        migratedParentLinksCount: 0,
        migratedChildLinksCount: 0,
        migratedSpouseLinksCount: 0,
        migratedClaimsCount: 0,
        migratedRequestsCount: 0,
        executedAt: '2026-01-02T00:00:00.000Z',
      },
    });
  });

  await page.goto('/duplicates');
  await expect(page.locator('input[name="single-birth_place"]')).toBeChecked();

  await page.locator('#merge-justification').fill('Same fictional person with typo in date');
  const submitBtn = page.getByRole('button', { name: /Same person/ });
  await expect(submitBtn).toBeDisabled();
  await expect(submitBtn).toContainText('choose dates');

  const dateGroup = page.getByRole('group', { name: /Birth and death dates — Which is right\?/ });
  await dateGroup.getByRole('radio').nth(0).check();

  await expect(submitBtn).toBeEnabled();
  await submitBtn.click();
  await page.getByRole('button', { name: 'Merge for good' }).click();

  await expect.poll(() => merges.length).toBe(1);
  expect(merges[0].fieldResolutions).toMatchObject({
    birth_year_bs: null,
    birth_date_bs: null,
    birth_date_ad: null,
    death_date_ad: '1950-01-01',
  });
});

test('a comparison whose ids do not match the selected candidate is refused', async ({ page }) => {
  await signIn(page);

  const pA = makePerson('00000000-0000-4000-8000-000000000701', 'Fictional Expected A');
  const pB = makePerson('00000000-0000-4000-8000-000000000702', 'Fictional Expected B');
  const wrongA = makePerson('00000000-0000-4000-8000-000000000791', 'Fictional Wrong A');
  const wrongB = makePerson('00000000-0000-4000-8000-000000000792', 'Fictional Wrong B');
  let mutations = 0;

  await page.route('**/genealogy/duplicates/candidates?*', (route) =>
    route.fulfill({ json: { items: [makeCandidate('cand-mismatch', pA, pB)], total: 1 } }),
  );
  await page.route('**/genealogy/duplicates/compare?*', (route) =>
    route.fulfill({
      json: {
        candidateId: 'cand-other',
        personA: wrongA,
        personB: wrongB,
        confidenceScore: 0.9,
        detectionSignals: SIGNALS,
        fieldDifferences: [],
        sharedRelationships: { parents: [], spouses: [], children: [] },
      },
    }),
  );
  await page.route('**/genealogy/duplicates/merge', (route) => {
    mutations += 1;
    return route.fulfill({ status: 500, json: { message: 'Should not be called' } });
  });
  await page.route('**/genealogy/duplicates/candidates/*', (route) => {
    if (route.request().method() === 'PATCH') mutations += 1;
    return route.fulfill({ status: 500, json: { message: 'Should not be called' } });
  });

  await page.goto('/duplicates');
  await expect(page.getByText('The server returned details for a different pair. Please refresh and try again.')).toBeVisible();
  await expect(page.getByRole('button', { name: /Same person/ })).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Different people' })).toHaveCount(0);
  expect(mutations).toBe(0);
});

test('while a merge runs no other pair can be chosen', async ({ page }) => {
  await signIn(page);

  const pA1 = makePerson('00000000-0000-4000-8000-000000000801', 'Fictional Lock One');
  const pB1 = makePerson('00000000-0000-4000-8000-000000000802', 'Fictional Lock Two');
  const pA2 = makePerson('00000000-0000-4000-8000-000000000803', 'Fictional Other One');
  const pB2 = makePerson('00000000-0000-4000-8000-000000000804', 'Fictional Other Two');

  const mergeGate = makeDeferred<void>();
  let mergeStarted = false;

  await page.route('**/genealogy/duplicates/candidates?*', (route) =>
    route.fulfill({ json: { items: [makeCandidate('cand-l1', pA1, pB1), makeCandidate('cand-l2', pA2, pB2)], total: 2 } }),
  );
  await page.route('**/genealogy/duplicates/compare?*', (route) =>
    route.fulfill({
      json: {
        candidateId: 'cand-l1',
        personA: pA1,
        personB: pB1,
        confidenceScore: 0.9,
        detectionSignals: SIGNALS,
        fieldDifferences: [],
        sharedRelationships: { parents: [], spouses: [], children: [] },
      },
    }),
  );
  await page.route('**/genealogy/duplicates/merge', async (route) => {
    mergeStarted = true;
    await mergeGate.promise;
    await route.fulfill({
      status: 201,
      json: {
        canonicalPersonId: pA1.id,
        mergedPersonId: pB1.id,
        migratedParentLinksCount: 0,
        migratedChildLinksCount: 0,
        migratedSpouseLinksCount: 0,
        migratedClaimsCount: 0,
        migratedRequestsCount: 0,
        executedAt: '2026-01-02T00:00:00.000Z',
      },
    });
  });

  await page.goto('/duplicates');
  await page.locator('#merge-justification').fill('Confirmed fictional merge lock test');
  await page.getByRole('button', { name: /^Same person$/ }).click();
  await page.getByRole('button', { name: 'Merge for good' }).click();

  await expect.poll(() => mergeStarted).toBe(true);
  await expect(page.getByRole('button', { name: /Fictional Other One/ })).toBeDisabled();
  await expect(page.getByLabel('Filter duplicate status')).toBeDisabled();
  await expect(page.getByRole('button', { name: 'Refresh' })).toBeDisabled();

  mergeGate.resolve();
  await expect(page.getByText('Records merged successfully.')).toBeVisible();
});

test('conflict choices fit cleanly on a 360px phone screen', async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 740 });
  await signIn(page);

  const pA = makePerson('00000000-0000-4000-8000-000000000901', 'Fictional Phone One', {
    birthPlace: 'Fictional East Settlement',
    moolGhar: 'Fictional Ancestral Courtyard One',
  });
  const pB = makePerson('00000000-0000-4000-8000-000000000902', 'Fictional Phone Two', {
    birthPlace: 'Fictional West Settlement',
    moolGhar: 'Fictional Ancestral Courtyard Two',
  });

  await page.route('**/genealogy/duplicates/candidates?*', (route) =>
    route.fulfill({ json: { items: [makeCandidate('cand-phone', pA, pB)], total: 1 } }),
  );
  await page.route('**/genealogy/duplicates/compare?*', (route) =>
    route.fulfill({
      json: {
        candidateId: 'cand-phone',
        personA: pA,
        personB: pB,
        confidenceScore: 0.9,
        detectionSignals: SIGNALS,
        fieldDifferences: [],
        sharedRelationships: { parents: [], spouses: [], children: [] },
      },
    }),
  );

  await page.goto('/duplicates');
  await expect(page.getByRole('group', { name: /Birth place — Which is right\?/ })).toBeVisible();
  const scrollWidth = await page.evaluate(() => document.documentElement.scrollWidth);
  expect(scrollWidth).toBeLessThanOrEqual(360);
});
