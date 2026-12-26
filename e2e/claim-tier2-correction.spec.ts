import { test, expect, request as requestFactory, APIResponse } from '@playwright/test';
import { randomUUID, randomInt } from 'node:crypto';
import { login, headers, API } from './helpers/auth';

async function checked(response: APIResponse) {
  expect(response.ok(), `${response.url()} returned ${response.status()}`).toBeTruthy();
  return response.json();
}

test('tier 2 correction returns to the claimant and resubmission requires independent review again', async ({ page, browser }) => {
  test.setTimeout(120_000);
  const origin = `http://127.0.0.1:${process.env.ADMIN_PORT || '3002'}`;
  const api = await requestFactory.newContext({ extraHTTPHeaders: { Origin: origin } });
  const reviewerContext = await browser.newContext({ baseURL: origin, extraHTTPHeaders: { Origin: origin } });
  try {
    await login(page);
    const adminHeaders = await headers(page);
    const branches = await checked(await api.get(`${API}/genealogy/branches`, { headers: adminHeaders }));
    const branch = branches.find((item: any) => item.code === 'KASKI');
    expect(branch).toBeTruthy();
    const name = `Fictional correction ${randomUUID()}`;
    const person = await checked(await api.post(`${API}/genealogy/people`, {
      headers: adminHeaders, data: {
        names: [{ language: 'en', firstName: name, lastName: 'Adhikari', fullName: `${name} Adhikari`, isPrimary: true }],
        gender: 'MALE', livingStatus: 'LIVING', generation: 3, branchId: branch.id,
        // Open to everyone, so that the fictional claimant, who is no relative, can find and claim them.
        profileVisibility: 'PUBLIC',
        justificationReason: 'Isolated fictional correction acceptance fixture', allowDuplicateOverride: true,
      },
    }));
    const phoneNumber = `984${randomInt(1000000, 9999999)}`;
    const challenge = await checked(await api.post(`${API}/auth/otp/request`, { data: { phoneNumber } }));
    const { otp } = await checked(await api.get(`${API}/auth/test-otp`, { params: { phoneNumber } }));
    const member = await checked(await api.post(`${API}/auth/native/verify`, {
      headers: { Origin: '', Cookie: '' }, data: { otpSessionId: challenge.otpSessionId, code: otp,
        deviceInfo: { deviceId: randomUUID(), platform: 'android', appVersion: 'acceptance' } },
    }));
    const memberHeaders = { Authorization: `Bearer ${member.accessToken}` };
    const claim = await checked(await api.post(`${API}/claims`, {
      headers: memberHeaders, data: { targetPersonId: person.id, relationshipDescription: 'Initial fictional relationship', statementOfTruth: true },
    }));
    const reviewer = await reviewerContext.newPage();
    await login(reviewer, '9800000002');
    await reviewer.goto('/claims');
    await reviewer.getByRole('button').filter({ hasText: person.primaryNameEnglish }).click();
    await reviewer.getByLabel('Reviewer notes', { exact: true }).fill('Independent first-tier fictional review');
    const vouch = reviewer.waitForResponse(r => r.url().endsWith(`/claims/${claim.id}/tier1-review`) && r.request().method() === 'POST');
    await reviewer.getByRole('button', { name: 'Vouch (first review)', exact: true }).click();
    expect((await vouch).ok()).toBeTruthy();
    const pending = await checked(await api.get(`${API}/claims/${claim.id}`, { headers: memberHeaders }));
    expect(pending.status).toBe('PENDING_TIER2');
    await page.goto('/claims');
    await page.getByRole('button').filter({ hasText: person.primaryNameEnglish }).click();
    const notes = 'Please clarify the fictional family relationship before independent review.';
    await page.getByLabel('Reviewer notes', { exact: true }).fill(notes);
    const correction = page.waitForResponse(r => r.url().endsWith(`/claims/${claim.id}/tier2-review`) && r.request().method() === 'POST');
    await page.getByRole('button', { name: 'Request correction', exact: true }).click();
    const correctionResponse = await correction;
    expect(correctionResponse.request().postDataJSON()).toEqual({ decision: 'CORRECTION_REQUESTED', notes });
    expect(correctionResponse.ok()).toBeTruthy();
    await expect(page.getByText('Final approval decision recorded: Correction requested')).toBeVisible();
    const corrected = await checked(await api.get(`${API}/claims/${claim.id}`, { headers: memberHeaders }));
    expect(corrected.status).toBe('CORRECTION_REQUESTED');
    expect(corrected.correctionRequestNotes).toBe(notes);
    expect(corrected.version).toBe(pending.version + 1);
    expect((await checked(await api.get(`${API}/profile/me`, { headers: memberHeaders }))).personId).toBeUndefined();
    await page.getByRole('button').filter({ hasText: person.primaryNameEnglish }).click();
    await expect(page.getByText(notes, { exact: true })).toBeVisible();
    await expect(page.getByText('Times sent again', { exact: true })).toHaveCount(0);
    await expect(page.getByRole('button', { name: /Approve: link and make verified member/ })).toHaveCount(0);
    await expect(page.getByRole('button', { name: /Vouch/ })).toHaveCount(0);
    const resubmitted = await checked(await api.post(`${API}/claims/${claim.id}/resubmit`, {
      headers: memberHeaders, data: { relationshipDescription: 'Corrected fictional relationship', statementOfTruth: true, expectedVersion: corrected.version },
    }));
    expect(resubmitted.status).toBe('PENDING_TIER1');
    expect(resubmitted.resubmissionCount).toBe(1);
    const bypass = await api.post(`${API}/claims/${claim.id}/tier2-review`, {
      headers: await headers(page), data: { decision: 'APPROVED', notes: 'Must not bypass first-tier re-review' },
    });
    expect(bypass.status()).toBe(400);
    const unauthorized = await api.post(`${API}/claims/${claim.id}/tier2-review`, {
      headers: memberHeaders, data: { decision: 'APPROVED', notes: 'Claimant cannot self-approve' },
    });
    expect(unauthorized.status()).toBe(403);
    const final = await checked(await api.get(`${API}/claims/${claim.id}`, { headers: memberHeaders }));
    expect(final.status).toBe('PENDING_TIER1');
    expect(final.version).toBe(resubmitted.version);
    const reload = page.waitForResponse(r => new URL(r.url()).pathname === '/claims' && r.request().method() === 'GET');
    await page.getByRole('button', { name: /^Refresh$/ }).click();
    const reloadedClaims = await checked(await reload);
    const reloadedClaim = reloadedClaims.find((item: any) => item.id === claim.id);
    expect(reloadedClaim.version).toBe(resubmitted.version);
    expect(reloadedClaim.resubmissionCount).toBe(1);
    await page.getByRole('button').filter({ hasText: person.primaryNameEnglish }).click();
    await expect(page.locator('dd').filter({ hasText: /^Corrected fictional relationship$/ })).toBeVisible();
    await expect(page.getByText('Times sent again', { exact: true }).locator('..').locator('dd')).toHaveText('1');
    await expect(page.getByRole('button', { name: /Approve: link and make verified member/ })).toHaveCount(0);
    expect((await checked(await api.get(`${API}/profile/me`, { headers: memberHeaders }))).personId).toBeUndefined();
  } finally {
    await reviewerContext.close();
    await api.dispose();
  }
});
