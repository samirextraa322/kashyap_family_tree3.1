import { test, expect, request as requestFactory, APIRequestContext, APIResponse, Page } from '@playwright/test';
import { randomUUID, randomInt } from 'node:crypto';

const API_BASE = process.env.API_BASE || 'http://127.0.0.1:3000';
const ADMIN_BASE = `http://127.0.0.1:${process.env.ADMIN_PORT || '3002'}`;
const auth = (token: string) => ({ Authorization: `Bearer ${token}` });

async function checkedJson(response: APIResponse) {
  expect(response.ok(), `${response.url()} returned ${response.status()}`).toBeTruthy();
  return response.json();
}

async function loginAdmin(page: Page, phone = '9800000001') {
  await checkedJson(await page.request.post(`${API_BASE}/auth/test-clear-cooldown`, { data: { phoneNumber: phone } }));
  await page.goto(`${ADMIN_BASE}/login`);
  await page.locator('input[type="tel"]').fill(phone);
  await page.getByRole('button', { name: /Send OTP/ }).click();
  await expect(page.getByText('Verification code', { exact: true })).toBeVisible();
  const { otp } = await checkedJson(await page.request.get(`${API_BASE}/auth/test-otp`, { params: { phoneNumber: `+977${phone}` } }));
  expect(otp).toMatch(/^\d{6}$/);
  await page.locator('input[placeholder="6-digit code"]').fill(otp);
  await page.getByRole('button', { name: /Verify and sign in/ }).click();
  await expect(page).toHaveURL(/\/(people|dashboard)?$/);
  await expect(page.getByRole('button', { name: 'Account menu' })).toBeVisible();
}

async function browserToken(page: Page) {
  const token = await page.evaluate(() => localStorage.getItem('kashyap_admin_access_token'));
  expect(token).toBeTruthy();
  return token!;
}

async function memberSession(api: APIRequestContext) {
  const phoneNumber = `984${randomInt(1000000, 9999999)}`;
  const challenge = await checkedJson(await api.post(`${API_BASE}/auth/otp/request`, { data: { phoneNumber } }));
  const { otp } = await checkedJson(await api.get(`${API_BASE}/auth/test-otp`, { params: { phoneNumber } }));
  const session = await checkedJson(await api.post(`${API_BASE}/auth/native/verify`, {
    headers: { Origin: '', Cookie: '' },
    data: { otpSessionId: challenge.otpSessionId, code: otp,
      deviceInfo: { deviceId: randomUUID(), platform: 'android', appVersion: 'acceptance' } },
  }));
  expect(session.accessToken).toBeTruthy();
  return session;
}

async function createFictionalPerson(api: APIRequestContext, adminToken: string) {
  const branches = await checkedJson(await api.get(`${API_BASE}/genealogy/branches`, { headers: auth(adminToken) }));
  const branch = branches.find((item: any) => item.code === 'KASKI');
  expect(branch).toBeTruthy();
  const label = `Fictional M4 ${randomUUID()}`;
  return checkedJson(await api.post(`${API_BASE}/genealogy/people`, {
    headers: auth(adminToken), data: {
      names: [{ language: 'en', firstName: label, lastName: 'Adhikari', fullName: `${label} Adhikari`, isPrimary: true }],
      gender: 'MALE', livingStatus: 'LIVING', generation: 3, branchId: branch.id, birthYearBs: 2040,
      occupation: 'Original fictional occupation', birthPlace: 'Original fictional birthplace',
      // Open to everyone, so that the fictional claimant, who is no relative, can find and claim them.
      profileVisibility: 'PUBLIC',
      justificationReason: 'Isolated browser acceptance fixture; this is a fictional person.', allowDuplicateOverride: true,
    },
  }));
}

test.describe('Milestone 4: real API/browser governed workflow acceptance', () => {
  test.setTimeout(120_000);
  test.beforeEach(async ({ page }) => { await loginAdmin(page); });

  test('1. Claim submission, evidence download, two distinct reviewers and persisted ownership', async ({ page, browser }) => {
    const api = await requestFactory.newContext({ extraHTTPHeaders: { Origin: `http://127.0.0.1:${process.env.ADMIN_PORT || '3002'}` } });
    const tier1Context = await browser.newContext({ extraHTTPHeaders: { Origin: `http://127.0.0.1:${process.env.ADMIN_PORT || '3002'}` } });
    try {
      const adminToken = await browserToken(page);
      const member = await memberSession(api);
      const person = await createFictionalPerson(api, adminToken);
      const image = await checkedJson(await api.post(`${API_BASE}/profile/photo`, {
        headers: auth(member.accessToken), data: { mimeType: 'image/png',
          dataBase64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6SAAAAABJRU5ErkJggg==' },
      }));
      const claim = await checkedJson(await api.post(`${API_BASE}/claims`, {
        headers: auth(member.accessToken), data: { targetPersonId: person.id,
          relationshipDescription: 'Fictional browser acceptance claim', statementOfTruth: true,
          evidenceAttachments: [{ mediaAssetId: image.assetId, documentType: 'family_photo', description: 'Fictional PNG fixture' }] },
      }));
      expect(claim.status).toBe('PENDING_TIER1');
      const reviewer = await tier1Context.newPage();
      await loginAdmin(reviewer, '9800000002');
      await reviewer.goto(`${ADMIN_BASE}/claims`);
      await reviewer.getByRole('button').filter({ hasText: person.primaryNameEnglish }).click();
      const download = reviewer.waitForEvent('download');
      await reviewer.getByRole('button', { name: /Download evidence/ }).click();
      expect((await download).suggestedFilename()).toContain(image.assetId);
      await reviewer.locator('textarea').fill('Independent branch reviewer verified this fictional fixture.');
      const tier1Response = reviewer.waitForResponse(r => r.url().endsWith(`/claims/${claim.id}/tier1-review`) && r.request().method() === 'POST');
      await reviewer.getByRole('button', { name: /Vouch/ }).click();
      expect((await tier1Response).ok()).toBeTruthy();
      await expect(reviewer.getByText('First review recorded: Vouched')).toBeVisible();
      const tier1 = await checkedJson(await api.get(`${API_BASE}/claims/${claim.id}`, { headers: auth(member.accessToken) }));
      expect(tier1.status).toBe('PENDING_TIER2');
      await page.goto('/claims');
      await page.getByRole('button').filter({ hasText: person.primaryNameEnglish }).click();
      await page.locator('textarea').fill('Independent final approval of fictional acceptance record.');
      const tier2Response = page.waitForResponse(r => r.url().endsWith(`/claims/${claim.id}/tier2-review`) && r.request().method() === 'POST');
      await page.getByRole('button', { name: 'Approve: link and make verified member', exact: true }).click();
      await page.getByRole('button', { name: 'Yes, link them' }).click();
      expect((await tier2Response).ok()).toBeTruthy();
      await expect(page.getByText('Final approval decision recorded: Approved')).toBeVisible();
      const finalClaim = await checkedJson(await api.get(`${API_BASE}/claims/${claim.id}`, { headers: auth(member.accessToken) }));
      expect(finalClaim.status).toBe('APPROVED');
      expect(finalClaim.tier1ReviewedBy).not.toBe(finalClaim.tier2ReviewedBy);
      expect(finalClaim.tier1ReviewedBy).toBeTruthy();
      expect(finalClaim.tier2ReviewedBy).toBeTruthy();
      const profile = await checkedJson(await api.get(`${API_BASE}/profile/me`, { headers: auth(member.accessToken) }));
      expect(profile.personId).toBe(person.id);
      const persisted = await checkedJson(await api.get(`${API_BASE}/genealogy/people/${person.id}`, { headers: auth(await browserToken(page)) }));
      expect(persisted.isClaimed).toBe(true);
      expect(persisted.claimedByUserId).toBe(member.user.id);
    } finally { await tier1Context.close(); await api.dispose(); }
  });

  test('2. Change approval applies the submitted fields and advances the person version', async ({ page }) => {
    const api = await requestFactory.newContext({ extraHTTPHeaders: { Origin: `http://127.0.0.1:${process.env.ADMIN_PORT || '3002'}` } });
    let release!:()=>void;const gate=new Promise<void>(resolve=>{release=resolve;});
    const listRoute=(url:URL)=>url.pathname==='/change-requests';
    try {
      const adminToken = await browserToken(page);
      const member = await memberSession(api);
      const person = await createFictionalPerson(api, adminToken);
      const evidence = await checkedJson(await api.post(`${API_BASE}/me/claim-evidence`, {
        headers: auth(member.accessToken), data: {
          mimeType: 'image/png',
          dataBase64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6SAAAAABJRU5ErkJggg==',
          documentType: 'family_photo', evidenceNoticeAccepted: true,
        },
      }));
      const occupation = `Verified occupation ${randomUUID()}`;
      const request = await checkedJson(await api.post(`${API_BASE}/change-requests`, {
        headers: auth(member.accessToken), data: { targetPersonId: person.id, type: 'EDIT_PERSON',
          proposedChanges: { occupation, birthPlace: 'Updated fictional birthplace' }, reason: `Fictional correction ${person.id}`, evidenceAssetIds: [evidence.mediaAssetId] },
      }));
      expect(request.status).toBe('PENDING');
      await page.goto('/change-requests');
      await page.getByRole('button').filter({ hasText: person.primaryNameEnglish }).click();
      await expect(page.getByText(occupation, { exact: true })).toBeVisible();
      await expect(page.getByText('Original fictional occupation', { exact: true })).toBeVisible();
      const evidenceDownload = page.waitForEvent('download');
      await page.getByRole('button', { name: /Download evidence/ }).click();
      expect((await evidenceDownload).suggestedFilename()).toBe(`request-evidence-${evidence.mediaAssetId}.png`);
      await page.locator('textarea').fill('Reviewed both changed fields against fictional acceptance fixture.');
      let entered!:()=>void;const staleList=new Promise<void>(resolve=>{entered=resolve;});let held=false;
      await page.route(listRoute,async route=>{
        if(route.request().method()!=='GET'||held){await route.continue();return;}
        held=true;entered();await gate;await route.fulfill({status:401,json:{message:'Fictional delayed expired list response'}});
      });
      await page.evaluate(async()=>{localStorage.setItem('kashyap_token_refreshed_at','0');await (window as any).__kashyap_refreshSession();});await staleList;
      const delayed=page.waitForResponse(r=>new URL(r.url()).pathname==='/change-requests'&&r.status()===401);
      const approval = page.waitForResponse(r => r.url().endsWith(`/change-requests/${request.id}/review`) && r.request().method() === 'POST');
      await page.getByRole('button', { name: /Yes, approve/ }).click();
      await page.locator('[role="dialog"], [role="alertdialog"]').getByRole('button', { name: 'Yes, approve', exact: true }).last().click();
      expect((await approval).ok()).toBeTruthy();
      await expect(page.getByText('Change request approved successfully')).toBeVisible();
      release();await (await delayed).finished();await page.evaluate(()=>new Promise<void>(resolve=>requestAnimationFrame(()=>requestAnimationFrame(()=>resolve()))));
      await expect(page.getByText('Change request approved successfully')).toBeVisible();await expect(page.getByText('Fictional delayed expired list response')).toHaveCount(0);
      const persisted = await checkedJson(await api.get(`${API_BASE}/genealogy/people/${person.id}`, { headers: auth(await browserToken(page)) }));
      expect(persisted.occupation).toBe(occupation);
      expect(persisted.birthPlace).toBe('Updated fictional birthplace');
      expect(persisted.version).toBe(person.version + 1);
      const reviewed = await checkedJson(await api.get(`${API_BASE}/change-requests/${request.id}`, { headers: auth(member.accessToken) }));
      expect(reviewed.status).toBe('APPROVED');
    } finally {release();await page.unroute(listRoute);await api.dispose(); }
  });

  test('3. Calendar creation and non-host RSVP persist after reload', async ({ page, browser }) => {
    const context = await browser.newContext({ extraHTTPHeaders: { Origin: `http://127.0.0.1:${process.env.ADMIN_PORT || '3002'}` } });
    try {
      const title = `Fictional gathering ${randomUUID()}`;
      await page.goto('/calendar');
      await page.getByRole('button', { name: /Create event/i }).click();
      await page.locator('input[placeholder*="e.g. Kul Puja BS 2083"]').fill(title);
      await page.locator('input[placeholder*="2083-08-15"]').fill('2083-08-15');
      const creation = page.waitForResponse(r => r.url().endsWith('/calendar/events') && r.request().method() === 'POST');
      await page.getByRole('button', { name: /^Save$/ }).click();
      const createdResponse = await creation;
      expect(createdResponse.ok()).toBeTruthy();
      const created = await createdResponse.json();
      await expect(page.getByRole('article', { name: title })).toBeVisible();
      const attendee = await context.newPage();
      await loginAdmin(attendee, '9800000002');
      await attendee.goto(`${ADMIN_BASE}/calendar`);
      const card = attendee.getByRole('article', { name: title });
      const response = attendee.waitForResponse(r => r.url().endsWith(`/calendar/events/${created.id}/rsvp`) && r.request().method() === 'POST');
      await card.getByRole('button', { name: 'Going', exact: true }).click();
      expect((await response).ok()).toBeTruthy();
      await expect(card.getByRole('button', { name: 'Going', exact: true })).toHaveAttribute('aria-pressed', 'true');
      const previousToken = await browserToken(attendee);
      await attendee.reload();
      await expect(attendee.getByRole('article', { name: title }).getByRole('button', { name: 'Going', exact: true })).toHaveAttribute('aria-pressed', 'true');
      // Rendering restored rows can precede bootstrap refresh completion. Join the
      // application's refresh promise rather than racing a cached access token.
      const token = await attendee.evaluate(async () => (window as any).__kashyap_refreshSession());
      expect(token).toBeTruthy();
      expect(token).not.toBe(previousToken);
      const revoked = await attendee.request.get(`${API_BASE}/calendar/events/${created.id}`, { headers: auth(previousToken) });
      expect(revoked.status()).toBe(401);
      const persisted = await checkedJson(await attendee.request.get(`${API_BASE}/calendar/events/${created.id}`, { headers: auth(token) }));
      expect(persisted.myRsvp).toBe('GOING');
    } finally { await context.close(); }
  });

  test('4. Profile save reloads the database-backed address', async ({ page }) => {
    await page.goto('/profile');
    const address = `Fictional address ${randomUUID()}`;
    const input = page.locator('#profile-address');
    await expect(input).toBeVisible();
    await input.fill(address);
    await page.getByRole('button', { name: 'Save profile', exact: true }).click();
    await expect(page.getByText('Profile details saved successfully.')).toBeVisible();
    await page.reload();
    await expect(input).toHaveValue(address);
    const token = await browserToken(page);
    const profile = await checkedJson(await page.request.get(`${API_BASE}/profile/me`, { headers: auth(token) }));
    expect(profile.person.currentAddress).toBe(address);
    expect(profile.personId).toBeTruthy();
  });

  test('5. Admin broadcast previews, sends and reads an auditable notice through the live portal', async ({ page }) => {
    const title = `Fictional official notice ${randomUUID()}`;
    const body = `Fictional community gathering ${randomUUID()}`;
    await page.goto('/broadcasts');
    await expect(page.getByRole('heading', { name: 'Notices', exact: true })).toBeVisible();
    await page.getByRole('button', { name: 'Send a notice', exact: true }).click();
    const compose = page.getByRole('dialog', { name: 'Send a notice', exact: true });
    await compose.getByRole('combobox', { name: 'Audience' }).selectOption('ALL');
    await compose.getByRole('textbox', { name: 'Title' }).fill(title);
    await compose.getByRole('textbox', { name: 'Notice' }).fill(body);
    await compose.getByRole('button', { name: 'Preview recipients' }).click();
    await expect(compose.getByText(/currently eligible recipients/)).toBeVisible();
    const response = page.waitForResponse(r => r.url().endsWith('/notifications/broadcasts') && r.request().method() === 'POST');
    await compose.getByRole('button', { name: 'Send notice' }).click();
    const created = await checkedJson(await response);
    expect(created.recipientCount).toBeGreaterThan(0);
    await expect(page.getByText(/Delivery is queued/)).toBeVisible();
    await page.getByRole('button', { name: new RegExp(title) }).click();
    await expect(page.getByText(body, { exact: true })).toBeVisible();
    const token = await browserToken(page);
    const detail = await checkedJson(await page.request.get(`${API_BASE}/notifications/broadcasts/${created.id}`, { headers: auth(token) }));
    expect(detail.body).toBe(body);
    expect((await page.request.get(`${API_BASE}/notifications/broadcasts/${created.id}`)).status()).toBe(401);
  });

  test('6. Defined notice audience reaches only the explicitly selected member', async ({ page, browser }) => {
    const memberContext = await browser.newContext({ extraHTTPHeaders: { Origin: `http://127.0.0.1:${process.env.ADMIN_PORT || '3002'}` } });
    try {
      const recipient = await memberContext.newPage();
      await loginAdmin(recipient, '9800000002');
      const token = await browserToken(recipient);
      const member = await checkedJson(await recipient.request.get(`${API_BASE}/profile/me`, { headers: auth(token) }));
      const title = `Fictional selected notice ${randomUUID()}`;
      const body = `Fictional selected content ${randomUUID()}`;
      await page.goto('/broadcasts');
      await page.getByRole('button', { name: 'Send a notice', exact: true }).click();
      const compose = page.getByRole('dialog', { name: 'Send a notice', exact: true });
      await compose.getByRole('combobox', { name: 'Audience' }).selectOption('DEFINED');
      await compose.getByRole('combobox', { name: 'Branch' }).selectOption('');
      await compose.getByRole('textbox', { name: 'Phone ending' }).fill('0002');
      const eligibleResponse = page.waitForResponse(r => new URL(r.url()).pathname === '/notifications/broadcasts/eligible-members' && r.request().method() === 'GET');
      await compose.getByRole('button', { name: 'Find members' }).click();
      const eligible = await checkedJson(await eligibleResponse);
      const match = eligible.find((entry: { id: string; label: string }) => entry.id === member.id);
      expect(match).toBeTruthy();
      const matches = compose.getByRole('list', { name: 'Matching members' });
      const chosen = matches.getByRole('button', { name: `Add ${match.label}`, exact: true });
      await expect(chosen).toBeVisible();
      await chosen.click();
      await expect(compose.getByRole('list', { name: 'Selected members' }).getByRole('listitem')).toHaveCount(1);
      await compose.getByRole('textbox', { name: 'Title' }).fill(title);
      await compose.getByRole('textbox', { name: 'Notice' }).fill(body);
      await compose.getByRole('button', { name: 'Preview recipients' }).click();
      await expect(compose.getByText('1 currently eligible recipients')).toBeVisible();
      const response = page.waitForResponse(r => r.url().endsWith('/notifications/broadcasts') && r.request().method() === 'POST');
      await compose.getByRole('button', { name: 'Send notice' }).click();
      const broadcastResponse = await response;
      expect(broadcastResponse.request().postDataJSON().targetUserIds).toEqual([member.id]);
      const created = await checkedJson(broadcastResponse);
      expect(created.recipientCount).toBe(1);
      const detail = await checkedJson(await recipient.request.get(`${API_BASE}/notifications/broadcasts/${created.id}`, { headers: auth(token) }));
      expect(detail.body).toBe(body);
      const listing = await checkedJson(await recipient.request.get(`${API_BASE}/notifications/broadcasts`, { headers: auth(token) }));
      expect(listing.some((item:any)=>item.id===created.id)).toBe(true);
    } finally { await memberContext.close(); }
  });
});
