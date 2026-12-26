import { ThrottlerStorage } from '@nestjs/throttler';
import { randomUUID } from 'crypto';
import { Reader, twoFamilies, TwoFamilies } from './helpers/two-families';

/**
 * What an unconnected second family can see of the first (docs/20-Many-Families-Plan.md). Step 1 gives every record
 * a family; step 2 builds the walls. Until then each known hole stands in one of the lists below, so that:
 *  - a new leak fails this test: close it, do not add it to a list;
 *  - a leak that is fixed fails it too: take its line off the list.
 *
 * An entry says what was answered: the status, then the status for an id or name that does not exist where that
 * differs ("403/404" tells that the thing exists), then what of family A stood in the answer.
 */
const KNOWN_READ_LEAKS: Record<string, string> = {
  // Posts for "everyone": words, comments and pictures.
  '/community/posts': 'ZalPostEveryone ZalPostPicture an account of family A',
  '/community/posts/:id': '200/404 403/404 ZalPostEveryone ZalPostPicture an account of family A',
  '/community/posts/:id/comments': '200/404 403/404 ZalComment ZalPostEveryone an account of family A',
  '/community/posts/:id/comments/browse': '200/404 403/404 ZalComment ZalPostEveryone an account of family A',
  '/community/posts/:id/media/:assetId': '200/404 a picture',
  '/community/posts/:id/reactions': '200/404 403/404',
  // Events for everyone: what, when, where, by whom, and pictures.
  '/calendar': 'ZalEventEveryone ZalEventPublic ZalPlace an account of family A',
  '/calendar/browse': 'ZalEventEveryone ZalEventPublic ZalPlace an account of family A',
  '/calendar/events': 'ZalEventEveryone ZalEventPublic ZalPlace an account of family A',
  '/calendar/period': 'ZalEventEveryone ZalEventPublic ZalPlace an account of family A',
  '/calendar/events/:id': '200/404 ZalEventEveryone ZalEventPublic ZalPlace an account of family A',
  '/calendar/events/:id/photos': '200/404 ZalAsha ZalEventPicture',
  '/calendar/events/:id/photos/:photoId': '200/404 a picture',
  // Notices to all, and to a generation without a branch.
  '/notifications/broadcasts': 'ZalNoticeAll ZalNoticeGeneration',
  '/notifications/broadcasts/:id': '200/404 ZalNoticeAll ZalNoticeGeneration',
  // Every branch with its village and kuldevata.
  '/genealogy/branches': 'ZalBranch ZalBranchNe ZalShrine ZalVillage',
  // People who chose "public".
  '/genealogy/search': 'ZalBranch ZalBranchNe ZalOpen ZalOpenThree ZalOpenTwo',
  '/genealogy/people/:id': '200/404 ZalBranch ZalBranchNe ZalGotra ZalOpen ZalWork',
  '/genealogy/people/:id/tree': '200/404 ZalOpen',
  '/genealogy/people/:id/memorial': '404 in other words',
  '/life/shraddha/people/:personId': '200/404',
  '/calendar/invitees': 'ZalOpen ZalOpenThree ZalOpenTwo an account of family A',
  '/map/households': 'ZalBranch ZalDistrict ZalHome ZalTown',
  '/map/clusters': 'ZalBranch ZalDistrict',
  // Articles, stories and the weekly question are one list for the whole app (docs/20 says which stay shared).
  '/cultural/articles': 'ZalOldArticle',
  '/cultural/content/published': 'ZalArticle',
  '/cultural/content/stories': 'ZalArticle',
  '/cultural/content/questions/this-week': 'ZalQuestion',
  // Only that something with this id exists.
  '/change-requests/:id': '403/404',
  '/claims/:id': '403/404',
  '/community/posts/:id/comment-reports': '403/404',
  '/community/posts/:id/moderation-history': '403/404',
  '/community/posts/:id/reports': '403/404',
  '/community/posts/:id/revisions': '403/404',
  '/person-invitations/person/:personId': '403/404',
};
/** On top of those, for the admin of family B's only branch. */
const KNOWN_READ_LEAKS_TO_OWNER: Record<string, string> = {
  // The whole duplicate queue with names, also of people who are hidden from everybody else.
  '/genealogy/duplicates/candidates': 'ZalBranch ZalBranchNe ZalDuplicate ZalFather ZalGrandfather',
};
/** For an account that family B has let in and that is not joined to a person yet. */
const KNOWN_READ_LEAKS_TO_NEWCOMER: Record<string, string> = {
  // Events for the public.
  '/calendar': 'ZalEventPublic ZalPlace an account of family A',
  '/calendar/browse': 'ZalEventPublic ZalPlace an account of family A',
  '/calendar/events': 'ZalEventPublic ZalPlace an account of family A',
  '/calendar/events/:id': '200/404 ZalEventPublic ZalPlace an account of family A',
  '/calendar/events/:id/photos': '200/404',
  '/calendar/period': 'ZalEventPublic ZalPlace an account of family A',
  // The groups on the map, without the homes.
  '/map/households': 'ZalBranch ZalDistrict',
  // The same as for a member.
  ...Object.fromEntries([
    '/change-requests/:id',
    '/claims/:id',
    '/cultural/articles',
    '/cultural/content/published',
    '/cultural/content/questions/this-week',
    '/cultural/content/stories',
    '/genealogy/people/:id',
    '/genealogy/people/:id/memorial',
    '/genealogy/people/:id/tree',
    '/genealogy/search',
    '/life/shraddha/people/:personId',
    '/map/clusters',
    '/person-invitations/person/:personId',
  ].map((route) => [route, KNOWN_READ_LEAKS[route]])),
};
/** Without signing in. */
const KNOWN_PUBLIC_LEAKS: Record<string, string> = {};
/** What a request about something of family A does or tells, for the member and the owner of family B alike. */
const KNOWN_ANSWER_LEAKS: Record<string, string> = {
  // Whether family A has somebody of this name, or has invited this number.
  'a memorial for somebody named like one of A': '409/201',
  'an access invite for a number A has invited': '409/201',
  // Public people, found by a name.
  'who is like a public member of A': 'ZalBranch ZalBranchNe ZalOpen',
  // Acting on what is open to everyone; the host of an event can be written to.
  'answer ZalEventEveryone': '201/404',
  'answer ZalEventPublic': '201/404',
  'block a member of A': '201/404',
  'comment on ZalPostEveryone': '201/404',
  'like ZalPostEveryone': '200/404',
  'report ZalEventEveryone': '201/404',
  'report ZalEventPublic': '201/404',
  'report ZalPostEveryone': '201/404',
  'write to the host of ZalEventEveryone': '201/404 ZalAsha',
  'write to the host of ZalEventPublic': '201/404 ZalChief',
  // People who chose "public" can be written to, followed, invited and asked about.
  'ask to add a child to a public member of A': '201/404 ZalBranch',
  'chat with a public member of A': '201/404 ZalOpen',
  'follow a public member of A': '201/404',
  'invite to an event a public member of A': '201/403 ZalOpen',
  'jutho for a public member of A': '201/404',
  'make a group with a public member of A': '201/404',
  'say who is a public member of A': '400/404',
  'word for a public member of A': '201/404',
  // Only that something with this id exists.
  'answer ZalEventBranch': '403/404',
  'answer ZalEventFamily': '403/404',
  'answer ZalEventInvited': '403/404',
  'comment on ZalPostBranch': '403/404',
  'follow A’s branch': '403/404',
  'invite by record a member of A': '403/404',
  'invite by record a public member of A': '403/404',
  'invite by record a relative of A': '403/404',
  'invite the line of a public member of A': '403 in other words',
  'like ZalPostBranch': '403/404',
  'report ZalPostBranch': '403/404',
  'start the group of ZalEventEveryone': '403/404',
  'start the group of ZalEventPublic': '403/404',
};
/** The same for one of them, or for somebody else in family B. */
const KNOWN_ANSWER_LEAKS_TO_ONE: Record<string, string> = {
  'member with A’s gotra: read the family texts': 'ZalTeller ZalTextGotra',
  'admin: add a newcomer named like one of A': '409/200',
  'owner: write a new person named like one of A': '400/201',
  'owner: give a member of A a role in B': '201/500',
  'newcomer: ask to be joined as a spouse of a public member of A': '201/404',
  'newcomer: claim to be a public member of A': '409/404',
  'owner: edit a member of A': '403/404 ZalBranch',
  'owner: edit a public member of A': '403/404 ZalBranch',
  'owner: edit a relative of A': '403/404 ZalBranch',
  'owner: take as parent a member of A': '403/404 ZalBranch',
  'owner: take as parent a public member of A': '403/404 ZalBranch',
  'owner: take as parent a relative of A': '403/404 ZalBranch',
  'owner: take as spouse a member of A': '403/404 ZalBranch',
  'owner: take as spouse a public member of A': '403/404 ZalBranch',
  'owner: take as spouse a relative of A': '403/404 ZalBranch',
  'owner: compare with a member of A': '403/404',
  'owner: compare with a public member of A': '403/404',
  'owner: compare with a relative of A': '403/404',
};

const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';
type Answer = { status: number; body: Record<string, unknown>; text?: string; headers: Record<string, string> };

describe('Two families that are not connected', () => {
  let t: TwoFamilies;
  const NOBODY: Reader = { userId: '', personId: '', token: '' };
  beforeAll(async () => {
    t = await twoFamilies('family_walls');
    // All readers here share one address, and would share its limit per minute.
    jest.spyOn(t.f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
      .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });
  }, 180000);
  afterAll(async () => { await t?.close(); });

  /** Every address that can be read, from the running app: a new one is asked without anybody adding it here. */
  const readRoutes = (): string[] => {
    const stack = t.app.getHttpAdapter().getInstance().router.stack as Array<{ route?: { path: string; methods: Record<string, boolean> } }>;
    // "/me" is a second name for "/profile".
    return [...new Set(stack.filter((layer) => layer.route?.methods.get).map((layer) => layer.route!.path))].filter((path) => !/^\/me(\/|$)/.test(path)).sort();
  };
  /** The things of family A to ask an address for. Anything not listed is asked with an unknown id. */
  const targets = (route: string): string[][] => {
    const { A } = t, i = A.ids, count = (route.match(/:\w+/g) ?? []).length;
    const each = (...values: string[]) => values.map((value) => [value]);
    const known: Array<[RegExp, string[][]]> = [
      [/^\/community\/posts\/:id\/media\/:/, [[i.ZalPostEveryone, i.ZalPostPicture]]],
      [/^\/community\/(posts|reels)\/:id/, each(i.ZalPostEveryone, i.ZalPostRelatives, i.ZalPostBranch)],
      [/^\/calendar\/events\/:id\/photos\/:/, [[i.ZalEventEveryone, i.ZalEventPicture]]],
      [/^\/calendar\/events\/:id/, each(i.ZalEventPublic, i.ZalEventEveryone, i.ZalEventBranch, i.ZalEventFamily, i.ZalEventInvited)],
      [/^\/chat\/conversations\/:id\/messages\/:/, [[i.ZalChatGroup, i.ZalChatPicture]]],
      [/^\/chat\/conversations\/:id/, each(i.ZalChatDirect, i.ZalChatGroup)],
      [/^\/cultural\/content\/(documents|published)\/:id/, each(i.ZalArticle, i.ZalTextBranch, i.ZalTextGotra)],
      [/^\/elder-answers\/:id/, each(i.ZalStory)],
      [/^\/notifications\/broadcasts\/:id/, each(i.ZalNoticeAll, i.ZalNoticeGeneration, i.ZalNoticeBranch)],
      [/^\/admin\/branches\/:id\/generations\/:/, [[A.branch, '3']]],
      [/^\/admin\/branches\/:id/, each(A.branch)],
      [/^\/admin\/members\/:id/, each(A.asha.userId)],
      [/^\/change-requests\/:id\/evidence\/:/, [[i.ZalAsked, UNKNOWN]]],
      [/^\/change-requests\/:id/, each(i.ZalAsked)],
      [/^\/claims\/:id/, each(i.ZalClaim)],
      [/:personId|\/people\/:id|\/person\/:/, each(A.father, A.asha.personId, A.bina.personId, A.grandfather, A.open.personId)],
    ];
    return !count ? [[]] : known.find(([pattern]) => pattern.test(route))?.[1] ?? [Array(count).fill(UNKNOWN)];
  };
  const queries = (route: string): string => ({
    '/admin/lookup': `type=PERSON&id=${t.A.father}`,
    '/calendar/invitees': 'q=Zal',
    '/calendar/period': `source=AD&view=MONTH&date=${new Date(Date.now() + 5 * 86_400_000).toISOString().slice(0, 10)}`,
    '/calendar/recurrences/:id/preview': 'year=2027',
    '/chat/conversations/:id/messages/search': 'q=Zal',
    '/cultural/marriage/eligibility': 'gotra1=ZalGotra&gotra2=ZalGotra',
    '/genealogy/duplicates/compare': `personAId=${t.A.father}&personBId=${t.A.grandfather}`,
    '/genealogy/family-suggestions': 'query=Zal&role=father',
    '/genealogy/search': 'query=Zal',
    '/notifications/broadcasts/eligible-members': 'query=000',
  } as Record<string, string>)[route] ?? '';

  /** What an answer tells about family A; `none` is the answer about something that does not exist. */
  const told = (answer: Answer, asked: string, none?: Answer): { tell: string; seen: string[] } => {
    if (answer.status === 429 || (answer.status === 400 && (none?.status ?? 400) === 400)) throw new Error(`Nothing was really asked: ${asked} answered ${answer.status} ${JSON.stringify(answer.body)}`);
    const plain = (a: Answer) => JSON.stringify([a.status, a.body?.errorCode, String(a.body?.message).replace(/[0-9a-f]{8}-[0-9a-f-]{27}/g, 'ID')]);
    const picture = answer.status < 300 && /^image/.test(answer.headers['content-type'] ?? '');
    const text = picture ? '' : JSON.stringify({ ...answer.body, path: undefined }) + (answer.text ?? '').replace(/"path":"[^"]*"/, '');
    return {
      tell: none && plain(none) !== plain(answer) ? (none.status === answer.status ? `${answer.status} in other words` : `${answer.status}/${none.status}`) : '',
      seen: [...(picture ? ['a picture'] : []), ...t.seenIn(text, asked)],
    };
  };
  const summary = (parts: Array<{ tell: string; seen: string[] }>): string =>
    [...new Set(parts.map((p) => p.tell).filter(Boolean)), ...[...new Set(parts.flatMap((p) => p.seen))].sort()].join(' ');

  const readAll = async (who: Reader): Promise<Record<string, string>> => {
    const found: Record<string, string> = {};
    for (const route of readRoutes()) {
      const query = queries(route);
      const read = async (values: string[]) => {
        let n = 0;
        const url = route.replace(/:\w+/g, () => values[n++]) + (query && `?${query}`);
        return { url, answer: await t.call(who, 'get', url) as unknown as Answer };
      };
      const parts = [];
      for (const values of targets(route)) {
        const { url, answer } = await read(values);
        const real = values.length > 0 && values[0] !== UNKNOWN;
        parts.push(told(answer, url, real ? (await read(values.map((v) => (v === '3' ? v : UNKNOWN)))).answer : undefined));
      }
      const line = summary(parts);
      if (line) found[route] = line;
    }
    return found;
  };

  it('is a real test: family A itself reads everything that was planted', async () => {
    const seen = Object.values({ ...await readAll(t.A.chief) }).concat(Object.values(await readAll(t.A.asha))).join(' ');
    expect(readRoutes().length).toBeGreaterThan(100);
    expect(t.planted.filter((label) => !seen.includes(label))).toEqual([]);
  }, 120000);

  it('reading, as a member of family B', async () => {
    expect(await readAll(t.B.member)).toEqual(KNOWN_READ_LEAKS);
  }, 120000);

  it('reading, as the owner of family B', async () => {
    expect(await readAll(t.B.owner)).toEqual({ ...KNOWN_READ_LEAKS, ...KNOWN_READ_LEAKS_TO_OWNER });
  }, 120000);

  it('reading, as somebody family B has invited who is not joined yet', async () => {
    expect(await readAll(await t.B.newcomer())).toEqual(KNOWN_READ_LEAKS_TO_NEWCOMER);
  }, 120000);

  it('reading, without signing in', async () => {
    expect(await readAll(NOBODY)).toEqual(KNOWN_PUBLIC_LEAKS);
  }, 120000);

  it('asking: what an answer does with family A or gives away about it', async () => {
    const { A, B } = t, i = A.ids;
    const found: Record<string, string> = {};
    type Send = (who: Reader, target: string) => Promise<Answer>;
    /** The same request about something of family A and about something that does not exist. */
    const ask = async (name: string, who: Reader, label: string, send: Send, target: string, none = UNKNOWN) => {
      const real = await send(who, target);
      const line = summary([told(real, target, await send(who, none))]);
      if (line) found[`${name}: ${label}`] = line;
    };
    const to = (method: 'post' | 'put' | 'patch', url: string, body: (target: string) => object): Send =>
      async (who, target) => await t.call(who, method, url.replace('ID', target), body(target)) as unknown as Answer;
    const written = (full: string) => [{ language: 'en', firstName: full.split(' ')[0], lastName: full.split(' ')[1], fullName: full, isPrimary: true }];
    const reason = 'Fictional reason for the record';

    const everybody = async (name: string, who: Reader, stranger: string, phone: string) => {
      for (const post of ['ZalPostEveryone', 'ZalPostRelatives', 'ZalPostBranch']) {
        await ask(name, who, `like ${post}`, to('put', '/community/posts/ID/like', () => ({ liked: true })), i[post]);
        await ask(name, who, `comment on ${post}`, to('post', '/community/posts/ID/comments', () => ({ content: 'Bemcomment' })), i[post]);
        await ask(name, who, `report ${post}`, to('post', '/community/posts/ID/flag', () => ({ reason })), i[post]);
      }
      for (const event of ['ZalEventPublic', 'ZalEventEveryone', 'ZalEventBranch', 'ZalEventFamily', 'ZalEventInvited']) {
        await ask(name, who, `answer ${event}`, to('post', '/calendar/events/ID/rsvp', () => ({ response: 'GOING' })), i[event]);
        await ask(name, who, `report ${event}`, to('post', '/calendar/events/ID/report', () => ({ reason })), i[event]);
        await ask(name, who, `write to the host of ${event}`, to('post', '/chat/event-organizers/ID', () => ({})), i[event]);
        await ask(name, who, `start the group of ${event}`, to('post', '/chat/event-groups/ID', () => ({})), i[event]);
      }
      await ask(name, who, 'report a kept story', to('post', '/elder-answers/ID/report', () => ({ reason })), i.ZalStory);
      for (const [label, person, account] of [['a relative of A', A.father, ''], ['a member of A', A.asha.personId, A.asha.userId], ['a public member of A', A.open.personId, A.open.userId]]) {
        const about = (what: string, send: Send) => ask(name, who, `${what} ${label}`, send, person);
        await about('say who is', to('post', '/claims/people/ID/dispute', () => ({ submissionKey: randomUUID(), reason })));
        await about('invite', to('post', '/relative-invitations', (personId) => ({ personId })));
        await about('invite by record', to('post', '/person-invitations', (personId) => ({ creationKey: randomUUID(), personId, recipient: { channel: 'EMAIL', value: 'bem@example.test' }, reason })));
        await about('chat with', to('post', '/chat/conversations', (personId) => ({ type: 'DIRECT', personId })));
        await about('make a group with', to('post', '/chat/conversations', (personId) => ({ type: 'GROUP', title: 'Bemgroup', memberPersonIds: [personId] })));
        await about('follow', to('post', '/notifications/follows', (personId) => ({ targetType: 'PERSON', personId })));
        await about('relation to', to('post', '/genealogy/relations', (personId) => ({ personIds: [personId] })));
        await about('word for', to('post', '/cultural/kinship/lookup', (toPersonId) => ({ fromPersonId: who.personId, toPersonId })));
        await about('jutho for', to('post', '/cultural/jutho/calculate', (deceasedPersonId) => ({ deceasedPersonId, observerPersonId: who.personId })));
        await about('ask to add a child to', to('post', '/change-requests', (targetPersonId) => ({ type: 'ADD_CHILD', targetPersonId, reason, proposedChanges: { primaryNameEnglish: 'Bemchild Madeup-Rai' } })));
        await about('invite the line of', to('post', '/calendar/events/preview', (ancestorPersonId) => ({ audienceSelection: { type: 'DESCENDANTS', ancestorPersonId } })));
        if (account) await ask(name, who, `invite to an event ${label}`, to('post', '/calendar/events/preview', (x) => ({ invitedUserIds: [x], audienceScope: 'INVITED_ONLY' })), account);
      }
      await ask(name, who, 'follow A’s branch', to('post', '/notifications/follows', (branchId) => ({ targetType: 'BRANCH', branchId })), A.branch);
      await ask(name, who, 'invite A’s branch', to('post', '/calendar/events/preview', (branchId) => ({ audienceSelection: { type: 'BRANCH', branchId } })), A.branch);
      await ask(name, who, 'post in A’s branch', to('post', '/community/posts', (branchId) => ({ title: 'Bempost', content: 'Bempost', category: 'DISCUSSION', branchId })), A.branch);
      await ask(name, who, 'block a member of A', to('post', '/chat/blocks', (userId) => ({ userId })), A.asha.userId);
      // By name or number: nothing of family A has to be known first.
      await ask(name, who, 'a memorial for somebody named like one of A', to('post', '/change-requests', (full) => ({ type: 'MEMORIAL', reason, proposedChanges: { deathTithi: { text: 'Fictional', source: 'FAMILY_KNOWLEDGE' }, newPerson: { primaryNameEnglish: full, branchId: B.branch, gender: 'MALE', generation: 2 } } })), 'ZalFather Zalkul', stranger);
      const evaluate = to('post', '/genealogy/duplicates/evaluate', (full) => ({ names: written(full), gender: 'MALE' }));
      await ask(name, who, 'who is like one of A', evaluate, 'ZalFather Zalkul', stranger);
      await ask(name, who, 'who is like a public member of A', evaluate, 'ZalOpen Zalkul', stranger);
      await ask(name, who, 'an access invite for a number A has invited', to('post', '/auth/access-invites', (destination) => ({ channel: 'sms', destination })), A.invited.destination, phone);
    };
    await everybody('member', B.member, 'Wuffjam Klizot', '+9779841999102');
    await everybody('owner', B.owner, 'Xqorvun Ybblet', '+9779841999103');

    for (const [label, person] of [['a relative of A', A.father], ['a member of A', A.asha.personId], ['a public member of A', A.open.personId]]) {
      const about = (what: string, send: Send) => ask('owner', B.owner, `${what} ${label}`, send, person);
      await about('edit', to('patch', '/genealogy/people/ID', () => ({ occupation: 'Bemwork', version: 1, justificationReason: reason })));
      await about('take as parent', to('post', `/genealogy/people/${B.people.Bemaunt}/parents`, (parentId) => ({ parentId, parentType: 'BIOLOGICAL' })));
      await about('take as spouse', to('post', `/genealogy/people/${B.people.Bemson}/spouses`, (spouseId) => ({ spouseId, status: 'CURRENT' })));
      await about('compare with', async (who, x) => await t.call(who, 'get', `/genealogy/duplicates/compare?personAId=${B.people.Bemaunt}&personBId=${x}`) as unknown as Answer);
      const asked = await B.newcomer(), linked = await B.newcomer();
      await ask('newcomer', asked, `claim to be ${label}`, to('post', '/claims', (targetPersonId) => ({ targetPersonId, relationshipDescription: 'Fictional', statementOfTruth: true })), person);
      await ask('newcomer', linked, `ask to be joined as a spouse of ${label}`, to('post', '/genealogy/link-requests', (targetPersonId) => ({ targetPersonId, relation: 'SPOUSE_OF_ME' })), person);
    }
    await ask('owner', B.owner, 'send a notice to A’s branch', to('post', '/notifications/broadcasts/preview', (branchId) => ({ scope: 'BRANCH', branchId })), A.branch);
    await ask('owner', B.owner, 'send a notice to a member of A', to('post', '/notifications/broadcasts/preview', (x) => ({ scope: 'DEFINED', branchId: B.branch, targetUserIds: [x] })), A.asha.userId);
    await ask('owner', B.owner, 'give a member of A a role in B', to('post', '/auth/roles/assign', (userId) => ({ userId, role: 'BRANCH_VERIFIER', branchId: B.branch })), A.asha.userId);
    await ask('owner', B.owner, 'write a new person named like one of A', to('post', '/genealogy/people', (full) => ({ names: written(full), gender: 'MALE', livingStatus: 'LIVING', branchId: B.branch, generation: 3, justificationReason: reason })), 'ZalFather Zalkul', 'Dreznik Oompal');

    // A branch admin of B who is nobody's close family answers two newcomers.
    const adminId = await t.f.account(null, 'REGISTERED_USER' as never);
    await t.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'BRANCH_ADMIN',$2)", [adminId, B.branch]);
    const admin: Reader = { userId: adminId, personId: '', token: await t.f.token(adminId) };
    await ask('admin', admin, 'add a newcomer named like one of A', async (who, full) => {
      const newcomer = await B.newcomer();
      await t.db.query("UPDATE user_accounts SET unlinked_profile=jsonb_set(unlinked_profile::jsonb,'{personalProfile,fullName}',to_jsonb($2::text)) WHERE id=$1", [newcomer.userId, full]);
      const { id } = await t.must(newcomer, 'post', '/newcomers/ask', { fatherName: 'Bemowner' });
      return await t.call(who, 'post', `/newcomers/${id}/add`, { relativePersonId: B.owner.personId, relation: 'CHILD' }) as unknown as Answer;
    }, 'ZalFather Zalkul', 'Jivquot Brenzal');
    await ask('admin', admin, 'approve a new person named like one of A', async (who, full) => {
      const { id } = await t.must(B.member, 'post', '/change-requests', { type: 'NEW_PERSON', reason, proposedChanges: { primaryNameEnglish: full, primaryNameNepali: full, branchId: B.branch, gender: 'MALE' } });
      return await t.call(who, 'post', `/change-requests/${id}/review`, { status: 'APPROVED', reviewNotes: reason }) as unknown as Answer;
    }, 'ZalFather Zalkul', 'Pluthic Vormax');

    // Family B has no gotra. If one of its members had the same confirmed gotra as A, A's texts for it would be theirs.
    await t.db.query("UPDATE persons SET gotra='ZalGotra', gotra_checked_at=NOW() WHERE id=$1", [B.second.personId]);
    const texts = summary([told(await t.call(B.second, 'get', '/our-roots') as unknown as Answer, 'ZalGotra')]);
    if (texts) found['member with A’s gotra: read the family texts'] = texts;

    const both = Object.entries(KNOWN_ANSWER_LEAKS).flatMap(([label, line]) => [[`member: ${label}`, line], [`owner: ${label}`, line]]);
    expect(found).toEqual({ ...Object.fromEntries(both), ...KNOWN_ANSWER_LEAKS_TO_ONE });
  }, 120000);
});
