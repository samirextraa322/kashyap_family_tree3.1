import { Type } from '@nestjs/common';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { startedFamilies, StartedFamilies, Who } from './helpers/started-families';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { TestSmsProviderAdapter } from '../src/modules/auth/sms/test-sms-provider.adapter';
import { AnalyticsService } from '../src/modules/analytics/analytics.service';
import { AuditDeliveryService } from '../src/modules/audit/audit-delivery.service';
import { LinkSampleEscalationPollerService } from '../src/modules/genealogy/link-sample-review.service';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { LinkExpiryPollerService } from '../src/modules/genealogy/link.service';
import { RetentionService } from '../src/modules/retention/retention.service';
import { CommunityReelWorkerService } from '../src/modules/community/community-reel-worker.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { BirthdayService } from '../src/modules/calendar/birthday.service';
import { FamilyCodeJoinService } from '../src/modules/family-code-join/family-code-join.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';

/**
 * Switching several families on over data saved with the switch off, then off again. One database, one server,
 * the same people throughout. Every name is made up.
 */
const ENV: Record<string, string> = {
  FAMILY_CODE_JOIN_ENABLED: 'true', FAMILIES_CONNECT_ENABLED: 'true', FAMILY_BRANCHES_ENABLED: 'true',
  RELATIVE_INVITES_ENABLED: 'true', COMMUNITY_POSTS_AUTO_PUBLISH: 'true', AUTH_ACCESS_INVITES_ENFORCED: 'false',
  ACCESS_INVITE_HASH_KEY: 'made-up-hash-key-0123456789abcdef0123', FAMILY_CODE_HASH_KEY: 'made-up-family-code-key-0123456789abc',
};
type Method = 'get' | 'post' | 'put' | 'patch' | 'delete';
type Family = { who: Who; family: string; branch: string };

describe('Switching several families on and off over saved data', () => {
  const saved: Record<string, string | undefined> = {};
  let t: StartedFamilies;
  let config: AppConfig;
  let dispatcher: NotificationDispatcherService;
  let A: Family, B: Family, C: Family;
  /** admin2 and member3 are in A; waiting has only asked to join A; pendingC has only asked to join C. */
  let admin2: Who, member3: Who, waiting: Who, late: Who, alone: Who;
  let postA = '', postB = '', eventA = '', eventB = '', groupA = '', directA = '', branchChatA = '';
  let codeA = '', codeB = '', codeC = '';
  let before: Record<string, Record<string, unknown>> = {};

  const switchTo = (on: boolean) => { config.severalFamilies.enabled = on; };
  const http = (who: { token: string }, method: Method, url: string, body?: object, familyId?: string) => {
    let req = request(t.f.app.getHttpServer())[method](url).set('Authorization', `Bearer ${who.token}`);
    if (familyId) req = req.set('x-family-id', familyId);
    return body === undefined ? req : req.send(body);
  };
  const ok = async (who: { token: string }, method: Method, url: string, body?: object, familyId?: string) => {
    const res = await http(who, method, url, body, familyId);
    if (res.status >= 300) throw new Error(`${method} ${url} answered ${res.status}: ${JSON.stringify(res.body)}`);
    return res.body;
  };
  const deliver = async () => { for (let i = 0; i < 4; i++) await dispatcher.processOutboxBatch(50); };

  const SYSTEM_PAGES = ['/auth/me', '/admin/members', '/admin/settings', '/admin/relative-invitations', '/audit', '/audit/delivery'];
  /** Every main page a member's phone opens, for the account's own family. */
  const pages = (who: Who, family: Family): string[] => [
    '/auth/me', '/profile/me', '/families/mine', `/families/${family.family}`, '/community/posts', '/calendar/events',
    '/chat/conversations', '/notifications', '/notifications/follows', '/notifications/broadcasts', '/notifications/preferences',
    `/genealogy/people/${who.personId}`, `/genealogy/people/${who.personId}/tree`, '/genealogy/branches', '/genealogy/search?query=Zal',
    `/families/${family.family}/branches`, '/change-requests', '/change-requests/my-waiting', '/change-requests/to-confirm',
    '/claims/mine', '/genealogy/family-codes/mine', '/family-connections', '/audit/attention', '/map/mine',
    '/elder-answers/home', '/chat/newly-joined', '/me/open-reports',
    `/family-code-join/admin/families/${family.family}/requests`,
    `/community/posts/${family.family === A.family ? postA : postB}`,
    `/community/posts/${family.family === A.family ? postA : postB}/comments`,
    `/calendar/events/${family.family === A.family ? eventA : eventB}`,
    `/calendar/events/${family.family === A.family ? eventA : eventB}/roster`,
  ];
  const ADDED = new Set(['familyId', 'familyName', 'familyNameNepali', 'familyNameEnglish', 'rights', 'severalFamilies', 'places',
    'generatedAt', 'serverTime', 'asOf', 'etag', 'url', 'signedUrl', 'expiresAt', 'canStartFamily', 'cannotStartReason',
    'ownName', 'ownNameNepali', 'ownNameEnglish', 'placeRole', 'placeVersion', 'placeLabel', 'visiblePeopleCount', 'photoUrl', 'waiting', 'waitingPlaces']);
  /**
   * The intended differences, taken out of both sides: a place in a family replaces the bare "registered" role, a
   * family admin gains a family-wide admin line, and a member of one family may now start one of their own.
   */
  const plain = (value: unknown): unknown => Array.isArray(value)
    ? value.filter((v) => v !== 'REGISTERED_USER').map(plain)
      .filter((v) => !['{"role":"REGISTERED_USER"}', '{"role":"BRANCH_ADMIN"}'].includes(JSON.stringify(v)))
      .sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b)))
    : value && typeof value === 'object'
      ? Object.fromEntries(Object.entries(value).filter(([k]) => !ADDED.has(k)).sort(([a], [b]) => a.localeCompare(b)).map(([k, v]) => [k, plain(v)]))
      : value;
  const snapshot = async (who: Who, family: Family) => {
    const out: Record<string, unknown> = {};
    for (const url of pages(who, family)) {
      const res = await http(who, 'get', url);
      out[url] = { status: res.status, body: plain(res.body) };
    }
    return out;
  };
  /** What an account with no place in any family opens. */
  const accountPages = async (who: Who) => {
    const out: Record<string, unknown> = {};
    for (const url of ['/auth/me', '/auth/sessions', '/profile/me', '/families/mine', '/notifications', '/chat/conversations',
      '/community/posts', '/calendar/events', '/family-code-join/me', '/relative-invitations/progress', '/capabilities']) {
      const res = await http(who, 'get', url);
      // A session list carries the time of the last request; the switches in /capabilities are what differ.
      out[url] = { status: res.status, body: url === '/auth/sessions' || url === '/capabilities' ? null : plain(res.body) };
    }
    return out;
  };
  const singles = (): Array<[string, Who, Family]> => [
    ['ownerA', A.who, A], ['adminA', admin2, A], ['memberA', member3, A], ['ownerB', B.who, B], ['ownerC', C.who, C],
  ];
  const snapshotAll = async () => {
    const out: Record<string, Record<string, unknown>> = {};
    for (const [label, who, family] of singles()) out[label] = await snapshot(who, family);
    // The app owner's own account: a place in a family and the whole app's administration. The portal sends
    // these with no family chosen.
    for (const url of SYSTEM_PAGES) {
      const res = await http(C.who, 'get', url);
      (out.ownerC ??= {})[url] = { status: res.status, body: url === '/admin/members' ? plain(res.body) : null };
    }
    out.askingOnly = await accountPages(waiting);
    out.noFamily = await accountPages(alone);
    return out;
  };
  const differences = (a: Record<string, Record<string, unknown>>, b: Record<string, Record<string, unknown>>) => {
    const found: string[] = [];
    for (const who of Object.keys(a)) for (const url of Object.keys(a[who])) {
      const x = JSON.stringify(a[who][url]), y = JSON.stringify(b[who][url]);
      if (x !== y) {
        let i = 0;
        while (x[i] === y[i]) i++;
        found.push(`${who} ${url}\n   before: ${x.slice(Math.max(0, i - 80), i + 220)}\n   after:  ${y.slice(Math.max(0, i - 80), i + 220)}`);
      }
    }
    return found;
  };

  const joinByCode = async (who: Who, code: string, relativePersonId: string, name: string) => {
    await ok(who, 'post', '/family-code-join/preview', { code });
    return ok(who, 'post', '/family-code-join/requests',
      { kind: 'ADD_SELF', relativePersonId, relationToRelative: 'SIBLING', proposedName: name, proposedNameLanguage: 'en' });
  };

  beforeAll(async () => {
    for (const [k, v] of Object.entries(ENV)) { saved[k] = process.env[k]; process.env[k] = v; }
    saved.FAMILY_SEVERAL_ENABLED = process.env.FAMILY_SEVERAL_ENABLED;
    delete process.env.FAMILY_SEVERAL_ENABLED;
    t = await startedFamilies('several_on_115');
    config = t.f.moduleRef.get<AppConfig>(APP_CONFIG);
    dispatcher = t.f.moduleRef.get(NotificationDispatcherService, { strict: false });
    switchTo(false);

    A = await t.start('Anu Zalkul');
    B = await t.start('Bikram Bemrai');
    C = await t.start('Chandra Dorvan');
    await t.db.query("INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, 'SUPER_ADMIN', NULL)", [C.who.userId]);
    admin2 = await t.member(A.branch, 'Asmi Zalkul', '1981-01-01');
    member3 = await t.member(A.branch, 'Arun Zalkul', '1982-01-01');
    const elder = await t.person(A.branch, 'Abu Zalkul', '1950-01-01');
    for (const child of [A.who.personId, admin2.personId, member3.personId]) await t.parent(elder, child);
    await ok(A.who, 'post', `/families/${A.family}/admins`, { personId: admin2.personId });

    // A marriage connection between A and B.
    await t.db.query("UPDATE persons SET gender='FEMALE' WHERE id=$1", [A.who.personId]);
    const married = (a: string, b: string) => t.db.query(
      "INSERT INTO spouse_links (person_id, spouse_id, status, confidence, family_id) SELECT $1, $2, 'CURRENT', 'VERIFIED', family_id FROM persons WHERE id=$1", [a, b]);
    await married(A.who.personId, await t.person(A.branch, 'Bikram Bemrai'));
    await married(B.who.personId, await t.person(B.branch, 'Anu Zalkul', '1980-01-01', 'FEMALE'));
    const asked = await ok(A.who, 'post', '/family-connections', {});
    await ok(B.who, 'post', '/family-connections/answer', { code: asked.code, accept: true });
    await ok(A.who, 'post', `/family-connections/${asked.connectionId}/confirm`, { same: true });

    // A private branch in A, looked after by its head.
    const head = await t.member(A.branch, 'Amar Zalkul', '1955-01-01');
    await t.parent(head.personId, await t.person(A.branch, 'Asha Zalkul', '2000-01-01'));
    const made = await ok(A.who, 'post', `/families/${A.family}/branches`,
      { personId: head.personId, nameEnglish: 'Zal hill branch', adminPersonIds: [head.personId] });
    await ok(head, 'post', `/family-branches/${made.branchId ?? made.id}/privacy`, { private: true });

    // Posts with an answer.
    const post = async (who: Who, title: string) => (await ok(who, 'post', '/community/posts',
      { title, content: `${title} body`, category: 'DISCUSSION', audience: 'EVERYONE', clientPostId: randomUUID() })).id as string;
    postA = await post(A.who, 'Zal news');
    postB = await post(B.who, 'Bem news');
    await ok(member3, 'post', `/community/posts/${postA}/comments`, { content: 'A made-up answer', clientCommentId: randomUUID() });

    // Events with answers.
    const event = async (who: Who, title: string) => (await ok(who, 'post', '/calendar/events', {
      title, eventType: 'GENERAL_EVENT', audienceScope: 'PUBLIC', location: 'Courtyard',
      startsAt: new Date(Date.now() + 5 * 86_400_000).toISOString(), creationKey: randomUUID(),
    })).id as string;
    eventA = await event(A.who, 'Zal dinner');
    eventB = await event(B.who, 'Bem tea');
    await ok(member3, 'post', `/calendar/events/${eventA}/rsvp`, { response: 'GOING' });

    // Chats: a pair, a private group, a branch chat; messages left unread.
    directA = (await ok(A.who, 'post', '/chat/conversations', { type: 'DIRECT', personId: member3.personId })).id;
    groupA = (await ok(A.who, 'post', '/chat/conversations',
      { type: 'GROUP', title: 'Zal cousins', memberPersonIds: [admin2.personId, member3.personId] })).id;
    branchChatA = (await ok(A.who, 'post', '/chat/conversations', { type: 'FAMILY_BRANCH', branchId: A.branch, title: 'Zal house' })).id;
    for (const [id, text] of [[directA, 'pair words'], [groupA, 'group words'], [branchChatA, 'house words']]) {
      await ok(A.who, 'post', `/chat/conversations/${id}/messages`, { content: text, clientMessageId: randomUUID() });
    }
    await ok(member3, 'post', '/notifications/follows', { targetType: 'PERSON', personId: admin2.personId });

    // Family codes, and requests left waiting.
    codeA = (await ok(A.who, 'post', '/genealogy/family-codes')).code;
    codeB = (await ok(B.who, 'post', '/genealogy/family-codes')).code;
    codeC = (await ok(C.who, 'post', '/genealogy/family-codes')).code;
    waiting = await t.newcomer('Wani Zalkul', '1990-01-01');
    await joinByCode(waiting, codeA, A.who.personId, 'Wani Zalkul');
    await ok(member3, 'post', '/change-requests',
      { targetPersonId: member3.personId, type: 'EDIT_PERSON', proposedChanges: { primaryNameEnglish: 'Arun B Zalkul' }, reason: 'A made-up correction' });

    alone = await t.newcomer('Ekla Nobody', '1992-01-01');
    await deliver();
    // Raised after the last round of sending: still under way when the switch is turned.
    late = await t.newcomer('Wira Zalkul', '1991-01-01');
    await joinByCode(late, codeA, A.who.personId, 'Wira Zalkul');
    before = await snapshotAll();
  }, 300000);

  afterAll(async () => {
    await t?.close();
    for (const [k, v] of Object.entries(saved)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; }
  });

  it('can ask the family of every kind of saved notice without a failing query', async () => {
    for (const kind of ['FAMILY', 'FAMILY_BRANCH', 'FAMILY_CODE_JOIN', 'family_code', 'DISTANT_RELATIVE_JOIN', 'UNPLACED_MEMBERSHIP',
      'RELATIVE_INVITATION', 'PERSON_LINK_INVITATION', 'LINK_REQUEST', 'PERSON', 'community_post', 'CLAIM_DISPUTE', 'CHANGE_REQUEST',
      'user_accounts', 'QR_FIRST_EMAIL', 'ANYTHING_ELSE']) {
      expect((await t.db.query('SELECT notice_source_family($1,$2,$2) AS family', [kind, randomUUID()])).rows).toEqual([{ family: null }]);
    }
  });

  it('answers a member of one family the same the moment the switch is on', async () => {
    switchTo(true);
    // Meant to differ: inside a family the Super Admin holds that family's rights and sees that family's branches
    // and waiting work. The whole-app pages, above, answer as before.
    const meant = ['ownerC /profile/me', 'ownerC /genealogy/branches', 'ownerC /audit/attention'];
    expect(differences(before, await snapshotAll()).filter(d => !meant.includes(d.split('\n')[0]))).toEqual([]);
  }, 120000);

  it('sends what was still waiting to be sent when the switch was turned', async () => {
    await deliver();
    const stuck = await t.db.query("SELECT action, status, notification_status FROM audit_outbox WHERE notification_status IN ('FAILED','PROCESSING')");
    expect(stuck.rows).toEqual([]);
    const told = await ok(A.who, 'get', '/notifications');
    expect(told.items.filter((n: { action: string }) => n.action === 'FAMILY_CODE_JOIN_WAITING')).toHaveLength(2);
  }, 60000);

  it('tells both families of a connection made or changed with the switch on', async () => {
    const id = (await ok(A.who, 'get', '/family-connections')).connections[0].connectionId;
    await ok(B.who, 'post', `/family-connections/${id}/object`);
    await deliver();
    const actions = async (who: Who) => (await ok(who, 'get', '/notifications')).items.map((n: { action: string }) => n.action);
    for (const who of [A.who, admin2]) expect(await actions(who)).toContain('FAMILY_CONNECTION_OBJECTED');
    await ok(B.who, 'post', `/family-connections/${id}/withdraw-objection`);
    await deliver();
    expect(await actions(A.who)).toContain('FAMILY_CONNECTION_OBJECTION_WITHDRAWN');
  }, 60000);

  it('decides the requests that were waiting, and joins second families by code, by claim and by invitation', async () => {
    const requests = (await ok(A.who, 'get', `/family-code-join/admin/families/${A.family}/requests`)).items;
    expect(requests).toHaveLength(2);
    for (const r of requests) await ok(A.who, 'post', `/family-code-join/admin/requests/${r.id}/decide`, { decision: 'APPROVE' });

    await t.parent(await t.person(C.branch, 'Buwa Dorvan', '1950-01-01'), C.who.personId);
    // Code: the member of A adds themself to C.
    const added = await joinByCode(member3, codeC, C.who.personId, 'Arun Dorvan');
    await ok(C.who, 'post', `/family-code-join/admin/requests/${added.id}/decide`, { decision: 'APPROVE' });
    // Claim: the owner of C claims the record of them that A holds.
    const record = await t.person(A.branch, 'Chandra Zalkul', '1980-01-01');
    await ok(C.who, 'post', '/family-code-join/preview', { code: codeA });
    const claim = await ok(C.who, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: record });
    await ok(A.who, 'post', `/family-code-join/admin/requests/${claim.id}/decide`, { decision: 'APPROVE' });
    // Invitation: B invites the admin of A, recorded in B as a brother or sister.
    const parent = await t.person(B.branch, 'Baje Bemrai', '1950-01-01');
    const sibling = await t.person(B.branch, 'Asmi Bemrai', '1981-01-01');
    await t.parent(parent, B.who.personId);
    await t.parent(parent, sibling);
    const invite = await ok(B.who, 'post', '/relative-invitations', { personId: sibling });
    const token = (invite.link as string).split('#')[1];
    await ok(admin2, 'post', '/relative-invitations/open', { token });
    await ok(admin2, 'post', '/relative-invitations/answer', { token, isMe: true });
    await ok(B.who, 'post', `/relative-invitations/${invite.id}/confirm`, { isThem: true });
    await deliver();

    for (const [who, both] of [[member3, [A, C]], [C.who, [C, A]], [admin2, [A, B]]] as Array<[Who, Family[]]>) {
      const mine = await ok(who, 'get', '/families/mine');
      expect(mine.families.map((f: { familyId: string }) => f.familyId).sort()).toEqual(both.map((f) => f.family).sort());
    }
  }, 120000);

  it('shows, in each chosen family, only what belongs to it', async () => {
    const dorPost = (await ok(C.who, 'post', '/community/posts',
      { title: 'Dor news', content: 'Dor body', category: 'DISCUSSION', audience: 'EVERYONE', clientPostId: randomUUID() }, C.family)).id;
    const dorEvent = (await ok(C.who, 'post', '/calendar/events', {
      title: 'Dor feast', eventType: 'GENERAL_EVENT', audienceScope: 'PUBLIC', location: 'Yard',
      startsAt: new Date(Date.now() + 6 * 86_400_000).toISOString(), creationKey: randomUUID(),
    }, C.family)).id;
    await deliver();
    const read = async (family: Family) => {
      const out: string[] = [];
      for (const url of ['/profile/me', '/community/posts', '/calendar/events', '/chat/conversations', '/notifications',
        '/notifications/follows', '/genealogy/search?query=Zal', '/genealogy/search?query=Dor', '/genealogy/branches']) {
        const body = await ok(member3, 'get', url, undefined, family.family);
        // A pair chat belongs to the two accounts, not to a family, so it is on both lists.
        out.push(JSON.stringify(url === '/chat/conversations' ? body.filter((c: { type: string }) => c.type !== 'DIRECT') : body));
      }
      return out.join('\n');
    };
    const inA = await read(A), inC = await read(C), inAagain = await read(A);
    expect(inA).toContain(postA);
    expect(inA).toContain(eventA);
    expect(inA).toContain(groupA);
    expect(inA).not.toMatch(new RegExp(`${dorPost}|${dorEvent}|${C.family}|Dorvan`));
    expect(inC).toContain(dorPost);
    expect(inC).toContain(dorEvent);
    expect(inC).not.toMatch(new RegExp(`${postA}|${eventA}|${groupA}|${branchChatA}|${A.family}|Zal hill|Zal cousins|Zal news`));
    // Notices made in the meantime aside, A reads the same after switching there and back.
    expect(inAagain).toEqual(inA);
    const unreadA = (await ok(member3, 'get', '/notifications', undefined, A.family)).unreadCount;
    const unreadC = (await ok(member3, 'get', '/notifications', undefined, C.family)).unreadCount;
    expect(unreadA).toBeGreaterThan(0);
    expect(unreadC).toBeGreaterThan(0);
    // A record of the other family names nothing.
    for (const url of [`/community/posts/${dorPost}`, `/calendar/events/${dorEvent}`, `/genealogy/people/${C.who.personId}`, `/families/${C.family}/picture`]) {
      expect([403, 404]).toContain((await http(member3, 'get', url, undefined, A.family)).status);
    }
    // Pictures.
    const png = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
    const picture = (await ok(C.who, 'post', `/families/${C.family}/picture`, { mimeType: 'image/png', dataBase64: png }, C.family)).assetId;
    await t.f.moduleRef.get(ImageDerivativesService, { strict: false }).processPending(10);
    expect((await http(member3, 'get', `/families/${C.family}/picture?assetId=${picture}`, undefined, C.family)).status).toBe(200);
    expect([403, 404]).toContain((await http(member3, 'get', `/families/${C.family}/picture?assetId=${picture}`, undefined, A.family)).status);
    // Their own data, sign-out and the other account pages work with a private branch in one of the families.
    for (const who of [member3, admin2, A.who, waiting]) {
      for (const url of ['/auth/me', '/auth/sessions', '/profile/export']) await ok(who, 'get', url);
      await ok(who, 'post', '/profile/delete-challenge', {});
    }
    await ok({ token: await t.f.token(member3.userId) }, 'post', '/auth/logout', {});
    const home = JSON.stringify(await ok(member3, 'get', '/me/home'));
    expect(home).toContain(postA);
    expect(home).toContain(dorPost);
  }, 120000);

  it('lets an older app, which names no family, go on for one family and says clearly what is wrong for two', async () => {
    // One family: writing still works.
    await ok(B.who, 'post', '/community/posts',
      { title: 'Bem again', content: 'Bem body two', category: 'DISCUSSION', audience: 'EVERYONE', clientPostId: randomUUID() });
    // Two families: reading shows the first one; writing is refused with words, and nothing is written.
    const posts = await ok(member3, 'get', '/community/posts');
    expect(JSON.stringify(posts)).toContain(postA);
    expect(JSON.stringify(posts)).not.toContain('Dor news');
    const refused = await http(member3, 'post', '/community/posts',
      { title: 'Lost', content: 'Lost words', category: 'DISCUSSION', audience: 'EVERYONE', clientPostId: randomUUID() });
    expect([refused.status, refused.body.errorCode]).toEqual([403, 'FAMILY_NOT_CHOSEN']);
    expect(refused.body.message).toBeTruthy();
    expect((await t.db.query("SELECT 1 FROM community_posts WHERE title='Lost'")).rows).toEqual([]);
    // Signing in pages and the pair chat still work.
    for (const url of ['/auth/me', '/auth/sessions', '/families/mine']) await ok(member3, 'get', url);
    await ok(member3, 'post', `/chat/conversations/${directA}/messages`, { content: 'still here', clientMessageId: randomUUID() });
  }, 60000);

  it('lets a person leave one of their families and keeps the other', async () => {
    await ok(member3, 'post', `/families/${C.family}/leave`, {});
    expect((await http(member3, 'get', '/community/posts', undefined, C.family)).status).toBe(403);
    await ok(member3, 'post', '/community/posts',
      { title: 'Zal after', content: 'Zal words after', category: 'DISCUSSION', audience: 'EVERYONE', clientPostId: randomUUID() });
    const mine = await ok(member3, 'get', '/families/mine');
    expect(mine.families.map((f: { familyId: string }) => f.familyId)).toEqual([A.family]);
    await deliver();
    expect((await t.db.query("SELECT 1 FROM audit_outbox WHERE notification_status='FAILED'")).rows).toEqual([]);
  }, 60000);

  it('lets a signed-out phone join by QR code, and signs people in, with the switch on', async () => {
    const elder = (await t.db.query("SELECT parent_id FROM parent_links WHERE child_id = $1", [A.who.personId])).rows[0].parent_id;
    const sibling = await t.person(A.branch, 'Anil Zalkul', '1984-01-01');
    await t.parent(elder, sibling);
    const code = await ok(A.who, 'post', '/qr-join/codes', { personId: sibling }, A.family);
    const token = (code.link as string).split('#')[1];
    const phone = { token: '' };
    await ok(phone, 'post', '/qr-join/open', { token });
    const asked = await ok(phone, 'post', '/qr-join/ask', { token, ofAge: true });
    await ok(A.who, 'post', `/qr-join/codes/${code.id}/answer`, { matches: true, matchNumber: asked.matchNumber }, A.family);
    const joined = await ok(phone, 'post', '/qr-join/finish', { requestToken: asked.requestToken });
    expect(joined.status).toBe('JOINED');
    const newPhone = { token: joined.session.accessToken as string };
    for (const url of ['/profile/me', '/community/posts', '/calendar/events', '/notifications', '/chat/conversations']) await ok(newPhone, 'get', url);
    const sms = t.f.moduleRef.get(TestSmsProviderAdapter, { strict: false });
    const number = (await t.db.query('SELECT phone_number FROM user_accounts WHERE id = $1', [waiting.userId])).rows[0].phone_number;
    const otp = await ok(phone, 'post', '/auth/otp/request', { phoneNumber: number });
    const session = await ok(phone, 'post', '/auth/otp/verify', { otpSessionId: otp.otpSessionId, code: sms.getLastOtp(number) });
    await ok({ token: session.accessToken }, 'get', '/profile/me', undefined, A.family);
  }, 120000);

  it('sends the reminders that fall due, each in its own family', async () => {
    const newcomer = await t.newcomer('Wesa Dorvan', '1994-01-01');
    const waitingC = await joinByCode(newcomer, codeC, C.who.personId, 'Wesa Dorvan');
    await t.db.query("UPDATE family_code_join_requests SET created_at = now() - interval '8 days' WHERE id = $1", [waitingC.id]);
    await t.f.app.get(FamilyCodeJoinService, { strict: false }).runReminders();
    const told = (await t.db.query("SELECT family_id FROM audit_outbox WHERE entity_id = $1 AND new_value->>'reminderDay' IS NOT NULL", [waitingC.id])).rows;
    expect(told.map((r) => r.family_id)).toEqual([C.family, C.family]);
    const addition = (await ok(member3, 'post', '/change-requests',
      { targetPersonId: member3.personId, type: 'EDIT_PERSON', proposedChanges: { primaryNameEnglish: 'Arun C Zalkul' }, reason: 'Made up again' })).id;
    await t.db.query("UPDATE genealogy_change_requests SET relative_state = 'OPEN', relative_expires_at = now() - interval '1 hour' WHERE id = $1", [addition]);
    await t.f.app.get(FamilyAddService, { strict: false }).tellAdminsOfExpired();
    await deliver();
    expect((await t.db.query("SELECT action, entity_type FROM audit_outbox WHERE status = 'FAILED'")).rows).toEqual([]);
  }, 120000);

  it('runs every timed job with the switch on and a private branch, none of them failing', async () => {
    const job = <T>(type: Type<T>) => t.f.app.get(type, { strict: false }) as unknown as Record<string, (at?: Date) => Promise<unknown>>;
    const later = new Date(Date.now() + 40 * 86400000);
    const calendar = job(CalendarDeliveryService);
    const birthdays = job(BirthdayService);
    const failed: string[] = [];
    const run = async (name: string, work: () => Promise<unknown>) => {
      try { await work(); } catch (error) { failed.push(`${name}: ${(error as Error).message}`); }
    };
    await run('reminders', () => calendar.emitDueReminders(later));
    await run('event day', () => calendar.emitDueEventDayReminders(later));
    await run('answers', () => calendar.emitDueRsvpNotices(later));
    await run('birthdays made', () => birthdays.materializeToday(new Date()));
    await run('birthdays sent', () => birthdays.emitDue(later));
    await run('deletions', () => job(AccountDeletionService).runDue(later));
    await run('link requests', () => job(LinkExpiryPollerService).expireDueRequests());
    await run('samples', () => job(LinkSampleEscalationPollerService).escalateOverdueSamples());
    await run('retention', () => job(RetentionService).tick());
    await run('analytics', () => job(AnalyticsService).purgeExpired());
    await run('audit', () => job(AuditDeliveryService).tick());
    await run('reels', () => job(CommunityReelWorkerService).processPending());
    await run('media', () => job(ProfileService).processMediaDeletionQueue());
    await deliver();
    expect(failed).toEqual([]);
    expect((await t.db.query("SELECT action, entity_type FROM audit_outbox WHERE status = 'FAILED'")).rows).toEqual([]);
  }, 120000);

  it('can be switched off again: everybody still gets in, nothing is gone, and no rights cross', async () => {
    const counts = async () => (await t.db.query(`SELECT
      (SELECT count(*) FROM persons)::int AS persons, (SELECT count(*) FROM family_memberships WHERE status='ACTIVE')::int AS places,
      (SELECT count(*) FROM community_posts)::int AS posts, (SELECT count(*) FROM calendar_events)::int AS events,
      (SELECT count(*) FROM chat_messages)::int AS messages, (SELECT count(*) FROM notification_inbox)::int AS notices`)).rows[0];
    const held = await counts();
    const noticesA = (await ok(A.who, 'get', '/notifications')).items.length;
    switchTo(false);
    expect(await counts()).toEqual(held);
    for (const who of [A.who, B.who, C.who, admin2, member3, waiting, late, alone]) {
      for (const url of ['/auth/me', '/auth/sessions', '/profile/me', '/families/mine', '/notifications']) {
        const res = await http(who, 'get', url);
        expect([url, res.status]).toEqual([url, 200]);
      }
    }
    for (const who of [A.who, B.who, C.who, admin2, member3, waiting, late]) {
      await ok(who, 'get', '/community/posts');
      await ok(who, 'get', '/chat/conversations');
    }
    expect((await ok(A.who, 'get', '/notifications')).items.length).toBeGreaterThanOrEqual(Math.min(noticesA, 20));
    // A person in two families who was admin only in one gains nothing in the other.
    expect((await http(admin2, 'post', `/families/${B.family}/admins`, { personId: B.who.personId })).status).toBeGreaterThanOrEqual(400);
    expect((await http(admin2, 'get', `/family-code-join/admin/families/${B.family}/requests`)).status).toBeGreaterThanOrEqual(400);
    // People with two families sign in for real, and what they do by themselves still saves.
    const sms = t.f.moduleRef.get(TestSmsProviderAdapter, { strict: false });
    const twice = (await t.db.query(`SELECT u.phone_number FROM user_accounts u WHERE u.deleted_at IS NULL
      AND (SELECT count(*) FROM family_memberships m WHERE m.account_id = u.id AND m.status = 'ACTIVE' AND m.person_id IS NOT NULL) > 1`)).rows;
    expect(twice.length).toBeGreaterThan(0);
    const anonymous = { token: '' };
    for (const { phone_number: phoneNumber } of twice) {
      const asked = await ok(anonymous, 'post', '/auth/otp/request', { phoneNumber });
      const session = await ok(anonymous, 'post', '/auth/otp/verify', { otpSessionId: asked.otpSessionId, code: sms.getLastOtp(phoneNumber) });
      const signedIn = { token: session.accessToken as string };
      await ok(signedIn, 'patch', '/profile', { occupation: 'Fictional work' });
      await ok(signedIn, 'post', '/notifications/read-all', {});
      await ok(signedIn, 'post', '/community/posts', { title: 'Made up', content: 'Written while switched off', category: 'DISCUSSION', audience: 'EVERYONE', clientPostId: randomUUID() });
    }
    // What is written while it is off is still there when it is turned on again.
    const groupB = (await ok(B.who, 'post', '/chat/conversations',
      { type: 'GROUP', title: 'Bem cousins', memberPersonIds: [(await t.member(B.branch, 'Bina Bemrai')).personId] })).id;
    const asker = await t.newcomer('Wina Bemrai', '1993-01-01');
    await joinByCode(asker, codeB, B.who.personId, 'Wina Bemrai');
    await deliver();
    const unread = (await ok(B.who, 'get', '/notifications')).unreadCount;
    switchTo(true);
    const chats = await ok(B.who, 'get', '/chat/conversations');
    expect(chats.map((c: { id: string }) => c.id)).toContain(groupB);
    expect((await ok(B.who, 'get', '/notifications')).unreadCount).toBe(unread);
  }, 120000);
});
