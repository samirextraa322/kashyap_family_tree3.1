import { test, expect, type Page, type Request } from '@playwright/test';
import { mkdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

// Run with the family config's server/use settings and a manager-supplied testMatch
// override: its checked-in allowlist does not include this file. No live API calls.
const pictures = process.env.PORTAL_PICTURES;
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const FAMILY = id(6300);
const PERSON = id(6301);
const BRANCH = id(6310);
const REQUEST = id(6320);
const owner = { id: id(6390), roles: ['BRANCH_ADMIN', 'VERIFIED_MEMBER'] };
// Metadata uses the actual run time; life dates, BS dates and Tithi stay unknown.
const now = new Date().toISOString();
const names = ['Suman Adhikari', 'Mina Adhikari', 'Hari Adhikari', 'Lila Adhikari', 'Kiran Adhikari', 'Nirmala Adhikari'];
const people = names.map((name, i) => ({
  id: id(6301 + i), primaryNameEnglish: name, primaryNameNepali: '',
  firstNameEnglish: name.split(' ')[0], lastNameEnglish: 'Adhikari',
  gender: 'UNKNOWN', livingStatus: 'LIVING', generation: null,
  birthDateBs: null, deathDateBs: null, birthPlace: null, gotra: null,
  confidence: 'unverified', branchId: i < 3 ? BRANCH : id(6311),
  branchName: i < 3 ? 'Riverside branch' : 'Hilltop branch',
  branchNameEnglish: i < 3 ? 'Riverside branch' : 'Hilltop branch',
  parents: [], spouses: [], children: [], createdAt: now, updatedAt: now,
}));
const branchPeople = people.map(p => ({ personId: p.id, nameEnglish: p.primaryNameEnglish, nameNepali: '', hasAccount: true }));
const branches = ['Riverside branch', 'Hilltop branch'].map((name, i) => ({
  branchId: id(6310 + i), familyId: FAMILY, nameEnglish: name, nameNepali: '',
  isPrivate: false, firstAncestor: branchPeople[i * 3], peopleCount: 3,
  admins: [{ ...branchPeople[i * 3], me: i === 0 }, { ...branchPeople[i * 3 + 1], me: false }],
  isMember: true, isAdmin: true, canManage: true, canOfferToLookAfter: false,
  needsSecondAdmin: false, version: 1, members: branchPeople.slice(i * 3, i * 3 + 3),
}));
const family = {
  familyId: FAMILY, id: FAMILY, nameEnglish: 'Adhikari Example Family', nameNepali: '',
  role: 'OWNER', rights: { owner: true, admin: false, assignments: [{ role: 'BRANCH_ADMIN', branchId: BRANCH }] }, isActive: true, personId: PERSON, peopleCount: 6, memberCount: 3,
  pictureUrl: null, codeSharing: 'ADMINS', canEditCodeSharing: true, createdAt: now,
};
const waiting = names.slice(1, 4).map((name, i) => ({
  id: id(6320 + i), familyId: FAMILY, familyNameEnglish: family.nameEnglish,
  kind: 'ADD_SELF', status: 'WAITING', proposedName: name,
  relativePersonName: 'Suman Adhikari', relationToRelative: 'CHILD', issuerFirstName: 'Suman',
  note: 'Please check my place in the family.', reviewState: 'WAITING_FIRST_APPROVAL',
  firstApprovalPlacement: null, createdAt: now,
}));
const changes = people.slice(1, 4).map((p, i) => ({
  id: id(6330 + i), requesterUserId: id(6391 + i), type: 'EDIT_PERSON', status: 'PENDING',
  targetPersonId: p.id, currentSnapshot: p, proposedChanges: { birthPlace: 'Example Riverside' },
  reason: 'Please check the recorded birthplace.', version: 1, createdAt: now,
  visualDiff: { fields: [{ field: 'birthPlace', before: null, after: 'Example Riverside' }] },
}));
const claims = people.slice(4).map((p, i) => ({
  id: id(6340 + i), status: 'PENDING_TIER1', claimantName: p.primaryNameEnglish,
  claimantUserId: id(6394 + i), createdAt: now, relationshipDescription: 'This is my place in the family.',
  targetPerson: p, evidenceAttachments: [],
}));
const post = {
  id: id(6350), title: 'Family record checking afternoon',
  content: 'Please bring corrections to names and places for our next family discussion.',
  category: 'DISCUSSION', authorName: 'Mina Adhikari', authorUserId: id(6391),
  moderationStatus: 'APPROVED', version: 1, createdAt: now, likesCount: 2,
  commentsCount: 0, reportsCount: 1, isLiked: false, canModerate: true,
  canDelete: false, canEdit: false, canAppeal: false, canViewReports: true, canViewRevisions: true,
};
const events = ['Family records discussion', 'Riverside family gathering', 'Hilltop planning meeting'].map((title, i) => ({
  id: id(6360 + i), title, description: 'Time and date have not been confirmed.',
  eventType: 'OTHER', audienceScope: 'FAMILY', lifecycleState: 'SCHEDULED',
  startsAt: null, solarDate: null, tithiYearBs: null, tithiMonthBs: null,
  tithiPaksha: null, tithiNumber: null, createdAt: now,
}));
const history = [{
  changeId: id(6370), kind: 'CREATE', branchId: BRANCH, branchNameEnglish: 'Riverside branch',
  peopleCount: 3, byNameEnglish: 'Suman Adhikari', madeAt: now,
  undoUntil: now, undoneAt: null, canUndo: false,
}];

async function setup(page: Page, unanswered: Set<string>, login: boolean) {
  const answers: Record<string, unknown> = {
    '/auth/refresh': { accessToken: 'fictional-tour-session', user: owner },
    '/auth/me': owner,
    '/auth/mfa/status': { required: false, eligible: false, enrolled: false, verified: false },
    '/capabilities': { familyBranches: true, familyCodeJoin: true, severalFamilies: true },
    '/families/mine': { families: [family], canStartFamily: false },
    [`/families/${FAMILY}`]: family,
    [`/families/${FAMILY}/branches`]: { familyId: FAMILY, branches, canCreate: true },
    [`/families/${FAMILY}/branch-ancestors`]: { ancestors: branchPeople },
    [`/families/${FAMILY}/branch-changes`]: { changes: history },
    '/genealogy/branches': branches.map(b => ({ id: b.branchId, nameEnglish: b.nameEnglish, nameNepali: '', code: '' })),
    '/genealogy/search': { items: people, total: 6, page: 1, limit: 20, totalPages: 1 },
    '/genealogy/duplicates/candidates': { items: [], total: 0 },
    '/change-requests': changes,
    '/claims': claims,
    '/claims/to-decide': claims.map(c => ({ id: c.id, alone: false })),
    '/claims/alone-decisions': [],
    [`/family-code-join/admin/families/${FAMILY}/requests`]: { items: waiting },
    [`/family-code-join/admin/requests/${REQUEST}`]: waiting[0],
    '/audit/attention': { generatedAt: now, items: [
      { key: 'claims', count: 2 }, { key: 'changes', count: 3 }, { key: 'duplicates', count: 0 },
    ] },
    '/health/ready': { status: 'ok', database: 'up', mediaStorage: 'up' },
    '/community/posts': [post],
    '/community/comment-cases': { items: [], nextBefore: null },
    '/calendar/events': events,
    '/calendar/browse': { items: events, nextBefore: null },
    '/calendar/content-reports': { items: [] },
    '/calendar/recurrences': { items: [], nextBefore: null },
    '/notifications': { items: [{ id: id(6380), category: 'WORKFLOW', message: 'Three family changes need checking.', destination: '/change-requests', createdAt: now, readAt: null }], unreadCount: 1, nextCursor: null },
    '/notifications/preferences': { inAppEnabled: true, workflowEnabled: true, chatEnabled: true, familyEventsEnabled: true, postAnswersEnabled: true },
    '/auth/sessions': { items: [{ id: id(6381), platform: 'WEB', label: 'Fictional desktop browser', expiresAt: now, createdAt: now, lastUsedAt: now, isCurrent: true }], nextCursor: null },
    '/admin/not-joined': { items: people.slice(3).map(p => ({ id: p.id, name: p.primaryNameEnglish, branchName: p.branchName, generation: null, inviteCount: 0, lastInvitedAt: null })), total: 3 },
    '/admin/missing-details': { items: people.map(p => ({ id: p.id, name: p.primaryNameEnglish, branchName: p.branchName, generation: null, missing: ['birth', 'photo'] })), total: 6, counts: { birth: 6, photo: 6, parents: 6 }, branches: branches.map(b => ({ id: b.branchId, nameEnglish: b.nameEnglish })) },
    '/admin/settings': [{ key: 'family_invitation_limit', labelEnglish: 'Family invitation limit', descriptionEnglish: 'Maximum invitations per request.', type: 'NUMBER', value: 10, canEdit: false }],
    '/audit': { items: [], nextCursor: null },
    '/audit/integrity': { status: 'ok' },
  };
  for (const b of branches) answers[`/family-branches/${b.branchId}`] = b;
  for (const p of people) {
    answers[`/genealogy/people/${p.id}`] = { ...p, names: [
      { language: 'en', firstName: p.firstNameEnglish, lastName: p.lastNameEnglish, fullName: p.primaryNameEnglish, isPrimary: true },
    ], parents: [], children: [], spouses: [], siblings: [] };
    answers[`/person-invitations/person/${p.id}`] = [];
  }
  if (login) await page.addInitScript(() => localStorage.setItem('kashyap_admin_signed_out', '1'));
  // Like the existing portal specs, keep documents, static assets and Next RSC
  // requests real. Unknown API calls are recorded and answered locally, never sent.
  await page.route('**/*', async route => {
    const request = route.request();
    const url = new URL(request.url());
    if (!['fetch', 'xhr'].includes(request.resourceType()) || url.searchParams.has('_rsc') || request.headers()['rsc'] === '1') {
      await route.fallback();
      return;
    }
    let answer: unknown = answers[url.pathname];
    if (url.pathname === '/calendar/period') {
      answer = { period: { source: 'AD', view: url.searchParams.get('view') ?? 'MONTH', date: url.searchParams.get('date') ?? now.slice(0, 10), daysInMonth: 0, previousDate: null, nextDate: null }, days: [], undatedCount: 3, items: events, nextBefore: null };
    }
    if (answer === undefined) {
      unanswered.add(`${request.method()} ${url.origin}${url.pathname}${url.search}`);
      await route.fulfill({ status: 501, json: { message: 'No fictional tour answer for this address.' } });
      return;
    }
    await route.fulfill({ json: answer });
  });
}

type Stop = { name: string; url: string; content: string };
const stops: Stop[] = [
  { name: 'home', url: '/', content: 'What needs you today' },
  { name: 'people', url: '/people', content: 'Suman Adhikari' },
  { name: 'people-detail', url: `/people/${PERSON}`, content: 'Suman Adhikari' },
  { name: 'change-requests', url: '/change-requests', content: 'Please check the recorded birthplace.' },
  { name: 'claims', url: '/claims', content: 'Kiran Adhikari' },
  { name: 'claims-family-code-detail', url: `/claims/family-code/${REQUEST}`, content: 'Mina Adhikari' },
  { name: 'family-branches', url: '/family-branches', content: 'Riverside branch' },
  { name: 'family-branches-detail', url: `/family-branches/${BRANCH}`, content: 'Suman Adhikari' },
  { name: 'family-branches-new', url: '/family-branches/new', content: 'Make a branch from an ancestor' },
  { name: 'family-branches-admins', url: '/family-branches/admins', content: 'Mina Adhikari' },
  { name: 'family-branches-history', url: '/family-branches/history', content: 'Created Riverside branch' },
  { name: 'family-settings', url: '/family-settings', content: 'Family settings' },
  { name: 'members', url: '/members', content: 'This page is not available for your account.' },
  { name: 'invitations', url: '/invitations', content: 'This page is not available for your account.' },
  { name: 'not-joined', url: '/not-joined', content: 'Lila Adhikari' },
  { name: 'missing-details', url: '/missing-details', content: '6 people with missing details' },
  { name: 'duplicates', url: '/duplicates', content: 'No pairs to check right now' },
  { name: 'removal-requests', url: '/removal-requests', content: 'This page is not available for your account.' },
  { name: 'reports', url: '/reports', content: 'No reports here' },
  { name: 'community', url: '/community', content: post.title },
  { name: 'calendar', url: '/calendar', content: events[0].title },
  { name: 'notifications', url: '/notifications', content: 'Three family changes need checking.' },
  { name: 'tree', url: '/tree', content: 'Search for a person to view their tree' },
  { name: 'settings', url: '/settings', content: 'This page is not available for your account.' },
  { name: 'devices', url: '/devices', content: 'Fictional desktop browser' },
  { name: 'audit', url: '/audit', content: 'This page is not available for your account.' },
  { name: 'login', url: '/login', content: 'Admin portal' },
];

async function inspect(page: Page, width: number) {
  return page.evaluate(viewportWidth => {
    const visible = (element: Element): element is HTMLElement => {
      if (!(element instanceof HTMLElement) || element.closest('[inert], [aria-hidden="true"]')) return false;
      const rect = element.getBoundingClientRect();
      const style = getComputedStyle(element);
      return rect.width > 0 && rect.height > 0 && style.visibility !== 'hidden' && style.display !== 'none';
    };
    const clean = (value: string | null | undefined) => (value ?? '').replace(/\s+/g, ' ').trim();
    // DOM name audit: explicit ARIA names, labels, native button values, image
    // alternatives and visible contents. This is a tour diagnostic, not axe.
    const name = (element: HTMLElement): string => {
      const labelled = element.getAttribute('aria-labelledby');
      if (labelled) return clean(labelled.split(/\s+/).map(key => document.getElementById(key)?.textContent ?? '').join(' '));
      if (element.hasAttribute('aria-label')) return clean(element.getAttribute('aria-label'));
      if (element instanceof HTMLInputElement || element instanceof HTMLSelectElement || element instanceof HTMLTextAreaElement) {
        const labels = clean(Array.from(element.labels ?? []).map(label => label.textContent).join(' '));
        if (labels) return labels;
        if (element instanceof HTMLInputElement && ['button', 'submit', 'reset'].includes(element.type)) return clean(element.value || (element.type === 'submit' ? 'Submit' : element.type === 'reset' ? 'Reset' : ''));
        return clean(element.title || ('placeholder' in element ? element.placeholder : ''));
      }
      return clean(element.innerText || Array.from(element.querySelectorAll('img[alt]')).map(img => img.getAttribute('alt')).join(' ') || element.title);
    };
    const describe = (element: HTMLElement) => {
      const rect = element.getBoundingClientRect();
      return { tag: element.tagName.toLowerCase(), id: element.id || null, role: element.getAttribute('role'), text: name(element), width: rect.width, height: rect.height, left: rect.left, right: rect.right };
    };
    const elements = Array.from(document.body.querySelectorAll('*')).filter(visible);
    const widest = elements.reduce<HTMLElement | null>((best, element) => !best || element.getBoundingClientRect().width > best.getBoundingClientRect().width ? element : best, null);
    const controls = elements.filter(element => element.matches('button, a[href], input:not([type="hidden"]), select, textarea, [role="button"], [role="link"], [role="textbox"], [role="combobox"], [role="checkbox"], [role="radio"], summary, [tabindex="0"]'));
    return {
      scrollWidth: document.documentElement.scrollWidth, innerWidth: window.innerWidth,
      pageWiderThanScreen: document.documentElement.scrollWidth > window.innerWidth,
      widestElement: widest ? describe(widest) : null,
      overflowingElements: elements.filter(element => element.getBoundingClientRect().right > window.innerWidth || element.getBoundingClientRect().left < 0).map(describe),
      pressablesUnder44: viewportWidth === 360 ? controls.filter(element => element.getBoundingClientRect().height < 44).map(describe) : [],
      unnamedControls: controls.filter(element => !name(element)).map(describe),
    };
  }, width);
}

// Each page/viewport owns a fresh context; no serial suite or shared login state.
for (const stop of stops) {
  for (const width of [360, 1280]) {
    test(`PORTAL-63 ${stop.url} at ${width}px`, async ({ page }) => {
      test.skip(!pictures, 'PORTAL_PICTURES is required to save the tour.');
      test.setTimeout(60_000);
      if (!pictures) return;
      const consoleErrors: string[] = [];
      const unanswered = new Set<string>();
      const pending = new Set<Request>();
      page.on('console', message => { if (message.type() === 'error') consoleErrors.push(message.text()); });
      page.on('pageerror', error => consoleErrors.push(error.message));
      const apiRequest = (request: Request) => ['xhr', 'fetch'].includes(request.resourceType()) && !new URL(request.url()).searchParams.has('_rsc') && request.headers()['rsc'] !== '1';
      page.on('request', request => { if (apiRequest(request)) pending.add(request); });
      page.on('requestfinished', request => pending.delete(request));
      page.on('requestfailed', request => {
        if (apiRequest(request)) unanswered.add(`${request.method()} ${request.url()} (${request.failure()?.errorText ?? 'failed'})`);
        pending.delete(request);
      });
      await page.setViewportSize({ width, height: width === 360 ? 800 : 720 });
      await setup(page, unanswered, stop.name === 'login');
      await mkdir(pictures, { recursive: true });
      let readinessError: string | null = null;
      try {
        await page.goto(stop.url, { timeout: 15_000 });
        await expect(page.getByText(stop.content, { exact: false }).filter({ visible: true }).first()).toBeVisible();
        await expect(page.locator('[aria-busy="true"]:visible, [aria-label^="Loading"]:visible, div[aria-hidden="true"][class*="bg-[#EDE8DF]"]:visible')).toHaveCount(0);
        if (stop.name === 'family-settings') await expect(page.getByLabel('Family name', { exact: true })).toHaveValue(family.nameEnglish);
        await expect.poll(() => pending.size).toBe(0);
        await page.evaluate(async () => { await document.fonts.ready; });
        await expect(page).toHaveURL(new RegExp(`${stop.url.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?:\\?.*)?$`));
      } catch (error: unknown) {
        readinessError = error instanceof Error ? error.message : String(error);
      }
      // Preserve evidence even when this page never becomes ready. Never treat a
      // loading/error screenshot as successful real-content coverage.
      try {
        await page.screenshot({ path: join(pictures, `${stop.name}-${width}.png`), fullPage: true, timeout: 10_000 });
      } finally {
        const diagnostics = await inspect(page, width);
        await writeFile(join(pictures, `${stop.name}-${width}.json`), JSON.stringify({
          page: stop.url, actualUrl: page.url(), width, height: width === 360 ? 800 : 720,
          ready: readinessError === null, readinessError, ...diagnostics, consoleErrors,
          unansweredApiAddresses: Array.from(new Set([...unanswered, ...Array.from(pending, request => `${request.method()} ${request.url()} (pending)`)])),
        }, null, 2));
      }
      expect(readinessError, 'Real page content must finish loading; see the saved diagnostics.').toBeNull();
    });
  }
}
