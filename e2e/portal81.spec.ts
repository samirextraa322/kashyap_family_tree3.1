import { test, expect, type Page } from '@playwright/test';

// Mocked API: Members, Invitations, Audit, Removal requests and Settings with something in them.
// Shapes follow services/api/src and packages/contracts. Fictional data only.
const id = (n: number) => `00000000-0000-4000-8000-0000000000${String(n).padStart(2, '0')}`;
const user = { id: id(99), phoneNumber: '+9779800000001', roles: ['SUPER_ADMIN'] };
const T = '2026-01-01T06:15:00.000Z';
const LONG_NE = 'श्रीमती काल्पनिक विष्णुप्रसादकुमारी अधिकारी काश्यप उपाध्याय';
const LONG_EN = 'Fictional Bishnuprasadkumari Adhikari Kashyap Upadhyaya';
const API = 'http://127.0.0.1:3000';

const shot = async (page: Page, name: string) => {
  if (!process.env.PORTAL_PICTURES) return;
  await page.screenshot({ path: `${process.env.PORTAL_PICTURES}/${name}.png`, fullPage: true });
};
const WIDTHS = [[360, 800], [1280, 800]] as const;

async function signIn(page: Page) {
  await page.route('**/*', (route) =>
    ['fetch', 'xhr'].includes(route.request().resourceType()) && !route.request().url().includes('_rsc')
      ? route.fulfill({ json: [] })
      : route.fallback(),
  );
  await page.route('**/auth/refresh', (route) => route.fulfill({ json: { accessToken: 'mock-token', user } }));
  await page.route('**/auth/mfa/status', (route) => route.fulfill({ json: { required: false, verified: true } }));
  await page.route('**/genealogy/branches', (route) =>
    route.fulfill({ json: [{ id: id(70), nameEnglish: 'Fictional Kaski branch', nameNepali: 'काल्पनिक कास्की शाखा', code: 'KSK' }] }),
  );
}

// ---------- Members ----------
const member = (n: number, name: string | null, more: object = {}) => ({
  id: id(n), name, email: 'fi***@example.test', phone: n % 2 ? '+977******01' : null, personId: n % 2 ? id(n + 40) : null,
  personName: n % 2 ? name : null, roles: [], lastSeenAt: n % 2 ? T : null, status: 'ACTIVE', ...more,
});
const FIRST = member(1, LONG_EN, {
  roles: [{ role: 'BRANCH_VERIFIER', branchId: id(70), branchName: 'Fictional Kaski branch' }, { role: 'VERIFIED_MEMBER', branchId: null, branchName: null }],
});
const detail = (item: ReturnType<typeof member>, more: object = {}) => ({ ...item, suspensionReason: null, signedInDevices: 2, joinedAt: T, ...more });

async function members(page: Page) {
  const items = [FIRST, member(2, LONG_NE), member(3, null), member(4, 'Fictional Stopped', { status: 'SUSPENDED' })];
  await page.route(/\/admin\/members(\?.*)?$/, (route) => route.fulfill({ json: { items, total: 60, page: 1, pageSize: 25 } }));
  await page.route(/\/admin\/members\/[0-9a-f-]{36}$/, (route) => route.fulfill({ json: detail(FIRST) }));
}

// ---------- Invitations ----------
const invitation = (n: number, name: string, more: object = {}) => ({
  id: id(n), way: 'LINK', status: 'JOINED', relation: 'CHILD', person: { id: id(n + 40), nameNe: null, nameEn: name },
  inviter: { userId: id(3), nameNe: LONG_NE, nameEn: null }, account: { userId: id(4), name: 'Fictional Newcomer', contact: 's***@example.test' },
  createdAt: T, openedAt: T, decidedAt: T, undoneAt: null, canUndo: true, later: [], laterTruncated: false, ...more,
});

async function invitations(page: Page, undo?: (route: import('@playwright/test').Route) => unknown) {
  await page.route(/\/admin\/relative-invitations(\?.*)?$/, (route) => {
    const cursor = new URL(route.request().url()).searchParams.get('cursor');
    return route.fulfill({ json: cursor
      ? { items: [invitation(8, 'Fictional Older Person')], nextCursor: null }
      : {
        items: [
          invitation(5, LONG_EN),
          invitation(6, 'Fictional Waiting', { status: 'WAITING', decidedAt: null, canUndo: false, way: 'QR' }),
          invitation(7, 'Fictional Undone', {
            status: 'UNDONE', undoneAt: T, canUndo: false, account: { userId: id(4), name: null, contact: null },
            later: [{ kind: 'JOIN', person: { id: id(60), nameNe: LONG_NE, nameEn: null }, at: T, standing: true }, { kind: 'ACCESS_INVITE', person: null, at: T, standing: false }],
          }),
        ],
        nextCursor: 'next-1',
      } });
  });
  if (undo) await page.route(/\/admin\/relative-invitations\/[^/]+\/undo$/, undo);
}

// ---------- Removal requests ----------
const removal = (n: number, status: string, more: object = {}) => ({
  id: id(n), status, relationship: 'guardian', requesterName: 'Fictional Guardian', requesterContact: 'fictional.guardian.with.a.very.long.address@example.test',
  subjectDescription: `${LONG_NE}\nA fictional description of the relative, born in a fictional village.`, personId: null,
  firstApproverId: null, firstApprovedAt: null, decidedBy: null, decidedAt: null, decisionReason: null, dueAt: '2026-02-01T00:00:00.000Z', createdAt: T, ...more,
});
const SECOND = () => removal(11, 'first_approved', { personId: id(51), firstApproverId: id(98), firstApprovedAt: T, decisionReason: 'Fictional match' });

async function removals(page: Page, items = [SECOND(), removal(12, 'received', { relationship: 'self', requesterName: LONG_EN }), removal(13, 'declined', { decisionReason: 'Fictional reason' })]) {
  await page.route(/\/admin\/removal-requests$/, (route) => route.fulfill({ json: { items } }));
  await page.route(`**/genealogy/people/${id(51)}`, (route) =>
    route.fulfill({ json: { id: id(51), primaryNameNepali: 'काल्पनिक बालक', primaryNameEnglish: 'Fictional Child', names: [] } }),
  );
}

async function openSecondApproval(page: Page) {
  await page.goto('/removal-requests');
  await page.getByRole('button', { name: /Fictional Guardian.*second approval/ }).click();
}

async function giveReason(page: Page, button: string) {
  const dialog = page.getByRole('dialog');
  await dialog.getByRole('textbox').fill('Fictional reason');
  await dialog.getByRole('button', { name: button }).click();
}

// ---------- Settings ----------
const setting = (key: string, type: string, labelEnglish: string, value: unknown, more: object = {}) => ({
  key, type, labelEnglish, labelNepali: 'काल्पनिक', descriptionEnglish: `Fictional description of ${labelEnglish}.`, descriptionNepali: 'काल्पनिक',
  value, version: 3, updatedAt: T, ...more,
});
const TTL = setting('calendar.preview_ttl_minutes', 'INTEGER', 'Invitation preview stays valid (minutes)', 5, { minimum: 1, maximum: 10 });
const CATALOG = [
  TTL,
  setting('linking.mutualConsentBranches', 'STRING_ARRAY', 'Branches where relatives can link each other', [id(70)]),
  setting('visibility.relatives_generations', 'INTEGER', 'Relatives: how many generations back', 3, { minimum: 1, maximum: 5 }),
  setting('calendar.bsConversionApproved', 'BOOLEAN', 'Bikram Sambat date conversion', false),
];

async function settings(page: Page) {
  await page.route(/\/admin\/settings$/, (route) => route.fulfill({ json: CATALOG }));
  await page.route(/\/admin\/settings\/[^/]+\/history(\?.*)?$/, (route) =>
    route.fulfill({ json: { items: [{ version: 3, oldValue: 4, newValue: 5, actorId: id(98), reason: 'Fictional review of the preview time', changedAt: T }], nextBefore: 3 } }),
  );
}

async function changeSetting(page: Page) {
  await page.goto('/settings');
  await page.getByRole('heading', { name: /Invitation preview/ }).locator('xpath=ancestor::div[.//button][1]').getByRole('button', { name: 'Edit' }).click();
  await page.getByLabel('New value').fill('7');
  await page.getByLabel('Change reason').fill('Fictional change for the test');
  await page.getByRole('button', { name: 'Save change' }).click();
}

// ---------- Audit ----------
const row = (n: number, action: string, more: object = {}) => ({
  id: id(n), actorId: id(98), actorRole: 'SUPER_ADMIN', actorName: LONG_EN, action, entityType: 'user_accounts', entityId: id(n + 40),
  prevRecordHash: 'a'.repeat(64), currentRecordHash: 'b'.repeat(64), createdAt: T, ...more,
});

async function audit(page: Page, list?: (route: import('@playwright/test').Route) => unknown) {
  await page.route(/:3000\/audit(\?.*)?$/, list ?? ((route) => route.fulfill({ json: {
    items: [row(1, 'ACCOUNT_SUSPEND'), row(2, 'PERSON_REMOVAL_FIRST_APPROVED', { entityType: 'PERSON_REMOVAL_REQUEST', actorName: LONG_NE }), row(3, 'APPLICATION_SETTING_READ', { actorId: null, actorRole: null, actorName: null })],
    nextCursor: 'older-1',
  } })));
  await page.route(/:3000\/audit\/delivery$/, (route) => route.fulfill({ json: {
    backlog: { pending: 2, due: 1, delayed: 0, failed: 0, exhausted: 1, oldestPendingAgeSeconds: 40, oldestDueAgeSeconds: 12, unresolvedOtpAttempts: 0,
      pushProvider: { acceptanceOnly: true, pendingDispatches: 0, processingDispatches: 0, failedDispatches: 0, heldDispatches: 0, plannedDevices: 0, inFlightDevices: 0, expiredClaims: 0, unknownDevices: 0, rejectedDevices: 0, confirmedDevicesAwaitingReconciliation: 0, oldestHeldDispatchAgeSeconds: 0, oldestUnresolvedDeviceAgeSeconds: 0 } },
    notificationWorker: { scope: 'THIS_API_PROCESS', lifecycle: 'RUNNING', inFlight: false, lastCompletedAt: T, lastFailureAt: null, lastFailureCodes: [] },
    worker: { scope: 'THIS_API_PROCESS', lifecycle: 'RUNNING', inFlight: false, intervalSeconds: 5, batchSize: 20, lastStartedAt: T, lastCompletedAt: T, lastFailureAt: null, lastResult: { processed: 3, failed: 0 } },
    generatedAt: T,
  } }));
  await page.route(/:3000\/audit\/delivery\/recovery$/, (route) => route.fulfill({ json: { exhausted: [{ id: id(80), created_at: T, retry_count: 10 }], requests: [] } }));
  await page.route(/:3000\/audit\/delivery\/pushes$/, (route) => route.fulfill({ json: { items: [{ id: id(81), deliveryStatus: 'RECONCILIATION_REQUIRED', createdAt: T }], nextCursor: null, acceptanceOnly: true } }));
}

// ---------- Pictures ----------
for (const [width, height] of WIDTHS) {
  test(`pictures of the filled pages at ${width}`, async ({ page }) => {
    await page.setViewportSize({ width, height });
    await signIn(page);
    await members(page);
    await invitations(page);
    await removals(page);
    await settings(page);
    await audit(page);

    await page.goto('/members');
    await page.getByRole('button', { name: /Bishnuprasad/ }).click();
    await expect(page.getByText('Signed-in devices')).toBeVisible();
    await shot(page, `members-${width}`);
    await page.getByRole('button', { name: 'Suspend account' }).click();
    await shot(page, `members-suspend-${width}`);

    await page.goto('/invitations');
    await expect(page.getByText('Fictional Waiting')).toBeVisible();
    await shot(page, `invitations-${width}`);
    await page.getByRole('button', { name: 'Undo join' }).click();
    await shot(page, `invitations-undo-${width}`);

    await openSecondApproval(page);
    await expect(page.getByRole('button', { name: 'Approve and remove details' })).toBeEnabled();
    await shot(page, `removals-${width}`);
    await page.getByRole('button', { name: 'Approve and remove details' }).click();
    await shot(page, `removals-grant-${width}`);

    await page.goto('/settings');
    await expect(page.getByRole('heading', { name: 'Bikram Sambat date conversion' })).toBeVisible();
    await shot(page, `settings-${width}`);
    await page.getByRole('button', { name: 'Edit' }).first().click();
    await expect(page.getByText('Fictional review of the preview time')).toBeVisible();
    await shot(page, `settings-edit-${width}`);

    await page.goto('/audit');
    await expect(page.getByRole('button', { name: 'Load older records' })).toBeVisible();
    await shot(page, `audit-${width}`);
  });
}

// ---------- Repairs ----------
test('the second approver is shown who will be erased, not who asked', async ({ page }) => {
  await signIn(page);
  await removals(page);
  await openSecondApproval(page);
  await expect(page.getByText('Record to be erased: Fictional Child')).toBeVisible();
  await page.getByRole('button', { name: 'Approve and remove details' }).click();
  await expect(page.getByRole('dialog', { name: 'Remove Fictional Child’s details?' })).toBeVisible();
});

test('nothing can be erased while the chosen name cannot be read', async ({ page }) => {
  await signIn(page);
  await removals(page);
  await page.route(`**/genealogy/people/${id(51)}`, (route) => route.fulfill({ status: 500, json: {} }));
  await openSecondApproval(page);
  await expect(page.getByText('The name of the chosen record could not be loaded, so nothing can be erased yet.')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Approve and remove details' })).toBeDisabled();
  await expect(page.getByRole('button', { name: 'Decline', exact: true })).toBeEnabled();
});

test('a removal with no answer is not called failed, and a refusal is shown beside the buttons', async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 800 });
  await signIn(page);
  await removals(page);
  let lost = true;
  await page.route(/\/admin\/removal-requests\/[^/]+\/grant$/, (route) =>
    lost ? route.abort('connectionfailed') : route.fulfill({ status: 403, json: { errorCode: 'SECOND_APPROVER_REQUIRED', message: 'A different person must grant this request' } }),
  );
  await openSecondApproval(page);
  await page.getByRole('button', { name: 'Approve and remove details' }).click();
  await giveReason(page, 'Remove details for good');
  await expect(page.getByText(/we cannot tell whether this was saved/)).toBeInViewport();
  await shot(page, 'removals-no-answer-360');
  lost = false;
  await page.getByRole('button', { name: 'Approve and remove details' }).click();
  await giveReason(page, 'Remove details for good');
  await expect(page.getByText('A different person must grant this request')).toBeInViewport();
});

test('a removal says what happened and that nobody is sent a message', async ({ page }) => {
  await signIn(page);
  await removals(page);
  await page.route(/\/admin\/removal-requests\/[^/]+\/decline$/, (route) => route.fulfill({ json: SECOND() }));
  await openSecondApproval(page);
  await page.getByRole('button', { name: 'Decline', exact: true }).click();
  await expect(page.getByRole('dialog')).toContainText('The app does not send them a message');
  await giveReason(page, 'Decline request');
  await expect(page.getByText(/^The request from Fictional Guardian was declined\. Nothing was removed\./)).toBeVisible();
});

async function openMember(page: Page) {
  await page.goto('/members');
  await page.getByRole('button', { name: /Bishnuprasad/ }).click();
  await expect(page.getByText('Signed-in devices')).toBeVisible();
}

test('a suspension with no answer is not called failed, and the account is read again', async ({ page }) => {
  await signIn(page);
  await members(page);
  let suspended = false;
  await page.route(/\/admin\/members\/[0-9a-f-]{36}$/, (route) => route.fulfill({ json: detail(FIRST, suspended ? { status: 'SUSPENDED', suspensionReason: 'Fictional reason' } : {}) }));
  await page.route(/\/admin\/members\/[^/]+\/suspend$/, (route) => {
    suspended = true; // The server did it; only the reply is lost.
    return route.abort('connectionfailed');
  });
  await openMember(page);
  await page.getByRole('button', { name: 'Suspend account' }).click();
  await giveReason(page, 'Suspend account');
  await expect(page.getByText(/we cannot tell whether this was done/)).toBeVisible();
  await expect(page.getByRole('button', { name: 'Restore account' })).toBeVisible();
  await expect(page.getByText('That did not work. Please try again.')).toHaveCount(0);
});

test('a role that was given is not called failed when the account cannot be read again', async ({ page }) => {
  await signIn(page);
  await members(page);
  await openMember(page);
  await page.route('**/auth/roles/assign', (route) => route.fulfill({ json: { id: id(77) } }));
  await page.route(/\/admin\/members\/[0-9a-f-]{36}$/, (route) => route.fulfill({ status: 500, json: {} }));
  await page.getByLabel('Add a role').selectOption('COMMUNITY_MODERATOR');
  await page.getByRole('button', { name: 'Give role' }).click();
  await page.getByRole('dialog').getByRole('button', { name: 'Give role' }).click();
  await expect(page.getByText('Role given. The details below are old: open the account again.')).toBeVisible();
});

test('role and suspension questions name the branch and say who is told', async ({ page }) => {
  await signIn(page);
  await members(page);
  await openMember(page);
  await page.getByRole('button', { name: 'Remove' }).first().click();
  const dialog = page.getByRole('dialog');
  await expect(dialog).toContainText('Remove Branch Verifier for Fictional Kaski branch from Fictional Bishnuprasadkumari');
  await expect(dialog).toContainText('The app does not send them a message');
  await dialog.getByRole('button', { name: 'Cancel', exact: true }).click();
  await page.getByLabel('Add a role').selectOption('SUPER_ADMIN');
  await page.getByRole('button', { name: 'Give role' }).click();
  await expect(dialog).toContainText('can see and change everything');
  await dialog.getByRole('button', { name: 'Cancel', exact: true }).click();
  await page.getByRole('button', { name: 'Suspend account' }).click();
  await expect(dialog).toContainText('They may be shown the reason you write here.');
});

test('a refused setting keeps the panel and what was typed, and is not called a loading fault', async ({ page }) => {
  await signIn(page);
  await settings(page);
  await page.route(/\/admin\/settings\/calendar\.preview_ttl_minutes$/, (route) =>
    route.fulfill({ status: 409, json: { statusCode: 409, message: 'Setting changed; reload before editing', error: 'Conflict' } }),
  );
  await page.setViewportSize({ width: 360, height: 800 });
  await changeSetting(page);
  await expect(page.getByText(/Not saved: someone else changed this setting first\./)).toBeVisible();
  await expect(page.getByLabel('Change reason')).toHaveValue('Fictional change for the test');
  await expect(page.getByText('Could not load settings')).toHaveCount(0);
  await shot(page, 'settings-not-saved-360');
  await page.getByRole('button', { name: 'Cancel', exact: true }).click();
  await expect(page.getByText(/Not saved/)).toHaveCount(0);
});

test('a setting with no answer is not called failed', async ({ page }) => {
  await signIn(page);
  await settings(page);
  await page.route(/\/admin\/settings\/calendar\.preview_ttl_minutes$/, (route) => route.abort('connectionfailed'));
  await changeSetting(page);
  await expect(page.getByText(/we cannot tell whether it was saved\. The current value is shown above/)).toBeVisible();
  await expect(page.getByRole('dialog')).toBeVisible();
});

test('a saved setting says it was saved', async ({ page }) => {
  await signIn(page);
  await settings(page);
  await page.route(/\/admin\/settings\/calendar\.preview_ttl_minutes$/, (route) => route.fulfill({ json: { ...TTL, value: 7, version: 4 } }));
  await changeSetting(page);
  await expect(page.getByText('Saved. The change is in the history below.')).toBeVisible();
});

test('people shown by Show more stay after a join is undone', async ({ page }) => {
  await signIn(page);
  await invitations(page, (route) => route.fulfill({ json: { id: id(5), undone: true } }));
  await page.goto('/invitations');
  await page.getByRole('button', { name: 'Show more' }).click();
  await expect(page.getByText('Fictional Older Person')).toBeVisible();
  await page.getByRole('button', { name: 'Undo join' }).first().click();
  await giveReason(page, 'Undo join');
  await expect(page.getByText(/was undone\./)).toBeVisible();
  await expect(page.getByText('Fictional Older Person')).toBeVisible();
});

test('an undo with no answer is not called failed, and older rows that fail say so by the button', async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 800 });
  await signIn(page);
  await invitations(page, (route) => route.abort('connectionfailed'));
  await page.route(/\/admin\/relative-invitations\?cursor=/, (route) => route.fulfill({ status: 500, json: {} }));
  await page.goto('/invitations');
  await page.getByRole('button', { name: 'Show more' }).click();
  await expect(page.getByText('The older invitations could not be loaded. Press Show more to try again.')).toBeInViewport();
  await page.getByRole('button', { name: 'Undo join' }).click();
  await giveReason(page, 'Undo join');
  await expect(page.getByText(/we cannot tell whether the join was undone/)).toBeInViewport();
});

test('a failed audit check is not called a list that could not load, and a good one looks good', async ({ page }) => {
  await signIn(page);
  await audit(page);
  let broken = true;
  await page.route(/:3000\/audit\/integrity$/, (route) =>
    broken ? route.abort('connectionfailed') : route.fulfill({ json: { status: 'BROKEN', verifiedRecords: 4, legacyRecords: 0, failure: { recordId: id(1), reason: 'DIGEST_MISMATCH' } } }),
  );
  await page.goto('/audit');
  const check = page.getByRole('button', { name: 'Verify audit integrity' });
  await check.click();
  await expect(page.getByText('The check could not be done. There is no connection right now.', { exact: false })).toBeVisible();
  await expect(page.getByText('Could not load audit history')).toHaveCount(0);
  broken = false;
  await check.click();
  await expect(page.getByText('a saved record was changed after it was written', { exact: false })).toBeVisible();
  await expect(page.getByText('DIGEST_MISMATCH')).toHaveCount(0);
  await expect(page.getByText(/The check could not be done/)).toHaveCount(0);
});

test('audit history that could not load is not called empty, and older rows retry from where they stopped', async ({ page }) => {
  await signIn(page);
  let mode: 'down' | 'up' = 'down';
  const asked: (string | null)[] = [];
  await audit(page, (route) => {
    const cursor = new URL(route.request().url()).searchParams.get('cursor');
    asked.push(cursor);
    if (mode === 'down' || cursor) return route.fulfill({ status: 500, json: { statusCode: 500, message: 'Internal server error' } });
    return route.fulfill({ json: { items: [row(1, 'ACCOUNT_SUSPEND')], nextCursor: 'older-1' } });
  });
  await page.goto('/audit');
  await expect(page.getByText('Could not load audit history')).toBeVisible();
  await expect(page.getByText('No audit records match these filters')).toHaveCount(0);
  mode = 'up';
  await page.getByRole('button', { name: 'Try again' }).click();
  await page.getByRole('button', { name: 'Load older records' }).click();
  await expect(page.getByText('Older records could not be loaded')).toBeVisible();
  await page.getByRole('button', { name: 'Try again' }).click();
  await expect.poll(() => asked.filter((cursor) => cursor === 'older-1').length).toBe(2);
});

test('an action can be searched in the words the list shows', async ({ page }) => {
  await signIn(page);
  const asked: (string | null)[] = [];
  await audit(page, (route) => {
    asked.push(new URL(route.request().url()).searchParams.get('action'));
    return route.fulfill({ json: { items: [], nextCursor: null } });
  });
  await page.goto('/audit');
  await page.getByLabel('Action').fill(' Account suspend ');
  await page.getByRole('button', { name: 'Search audit history' }).click();
  await expect.poll(() => asked.at(-1)).toBe('ACCOUNT_SUSPEND');
});
