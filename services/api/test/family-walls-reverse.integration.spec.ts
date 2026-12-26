import { ThrottlerStorage } from '@nestjs/throttler';
import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { Reader, twoFamilies, TwoFamilies } from './helpers/two-families';

/**
 * The other way round from family-walls: family B gets busy, and no list, queue, count or dashboard of family A
 * may change or show anything of it, also not for the app-wide Super Admin, who is of the first family only.
 * Everything of family B carries a word that starts with "Bem".
 */
describe('What the first family sees when a second family gets busy', () => {
  let t: TwoFamilies;
  beforeAll(async () => {
    t = await twoFamilies('family_walls_reverse');
    jest.spyOn(t.f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
      .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });
  }, 180000);
  afterAll(async () => { await t?.close(); });

  const readRoutes = (): string[] => {
    const stack = t.app.getHttpAdapter().getInstance().router.stack as Array<{ route?: { path: string; methods: Record<string, boolean> } }>;
    return [...new Set(stack.filter((layer) => layer.route?.methods.get && !layer.route.path.includes(':')).map((layer) => layer.route!.path))]
      // Not compared: the server's own health and delivery backlog (they hold nothing of a family and change with
      // time), and the account export, which answers once in a few minutes.
      .filter((path) => !/^\/me(\/|$)/.test(path) && !['/audit/delivery', '/health/ready', '/profile/export'].includes(path)).sort();
  };
  const queries = (route: string): string => ({
    '/calendar/invitees': 'q=Bem',
    '/calendar/period': `source=AD&view=MONTH&date=${new Date(Date.now() + 5 * 86_400_000 + 20_700_000 /* the day in Nepal */).toISOString().slice(0, 10)}`,
    '/genealogy/family-suggestions': 'query=Bem&role=father',
    '/genealogy/search': 'query=Bem',
    '/notifications/broadcasts/eligible-members': 'query=000',
  } as Record<string, string>)[route] ?? '';

  /** What an answer says, without the moments it was asked at. */
  const steady = (body: unknown) => JSON.stringify(body)
    .replace(/\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}[.\d]*(Z|[+-]\d{2}:?\d{2})?/g, 'WHEN')
    .replace(/"(requestId|traceId|uptime|uptimeSeconds|ageSeconds|lagSeconds)":("[^"]*"|[\d.]+)/g, '"$1":0');

  const snapshot = async (who: Reader) => {
    const out: Record<string, string> = {};
    for (const route of readRoutes()) {
      const query = queries(route);
      const res = await t.call(who, 'get', route + (query && `?${query}`));
      out[route] = `${res.status} ${steady(res.body)}${res.text?.startsWith('{') || res.text?.startsWith('[') ? '' : steady(res.text)}`;
    }
    return out;
  };

  it('changes nothing for family A, and shows it nothing', async () => {
    const { A, B } = t;
    // Main admins of the first family, one of each kind of app-wide role.
    const staff = async (role: Role): Promise<Reader> => {
      const made = await t.f.member(`ZalStaff Zalkul`);
      await t.db.query('UPDATE user_roles SET role=$2, branch_id=NULL WHERE user_id=$1', [made.userId, role]);
      return { ...made, token: await t.f.token(made.userId) };
    };
    const readers: Record<string, Reader> = {
      superAdmin: A.chief, member: A.asha, central: await staff(Role.CENTRAL_ADMIN),
      moderator: await staff(Role.COMMUNITY_MODERATOR), historian: await staff(Role.CULTURAL_HISTORIAN),
    };
    const before: Record<string, Record<string, string>> = {};
    for (const [name, who] of Object.entries(readers)) before[name] = await snapshot(who);

    // ---- Family B gets busy.
    const done: string[] = [];
    const act = async (label: string, who: Reader, method: 'post' | 'put', url: string, body: object) => {
      const res = await t.call(who, method, url, body);
      if (res.status >= 300) done.push(`${label}: ${res.status} ${JSON.stringify(res.body)}`);
      return res.body;
    };
    const post = await act('post', B.member, 'post', '/community/posts', { title: 'BemPost', content: 'BemPost words', category: 'DISCUSSION' });
    // Family B has no moderator of its own yet, so the fixture publishes; a second post stays in the queue.
    await t.db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id=$1", [post.id]);
    await act('pending post', B.second, 'post', '/community/posts', { title: 'BemWaiting', content: 'BemWaiting words', category: 'DISCUSSION' });
    await act('comment', B.member, 'post', `/community/posts/${post.id}/comments`, { content: 'BemComment' });
    await act('report post', B.owner, 'post', `/community/posts/${post.id}/flag`, { reason: 'BemReason of the report' });
    const event = await act('event', B.member, 'post', '/calendar/events', { title: 'BemEvent', description: 'BemEvent', location: 'BemPlace',
      eventType: 'GENERAL_EVENT', audienceScope: 'COMMUNITY', startsAt: new Date(Date.now() + 5 * 86_400_000 + 20_700_000 /* the day in Nepal */).toISOString(), reminderOffsets: [] });
    await act('report event', B.owner, 'post', `/calendar/events/${event.id}/report`, { reason: 'BemReason of the report' });
    await act('change request', B.member, 'post', '/change-requests', { type: 'ADD_CHILD', targetPersonId: B.member.personId, reason: 'BemReason of the record',
      proposedChanges: { primaryNameEnglish: 'BemBaby Madeup-Rai' } });
    await act('access invite', B.member, 'post', '/auth/access-invites', { channel: 'sms', destination: '+9779841999555' });
    await act('family text', B.member, 'post', '/our-roots/texts', { topic: 'VILLAGE', text: 'BemVillage story', toldBy: 'BemTeller', scope: 'BRANCH' });
    const chat = await act('chat', B.member, 'post', '/chat/conversations', { type: 'DIRECT', personId: B.second.personId });
    const message = await act('message', B.member, 'post', `/chat/conversations/${chat.id}/messages`, { content: 'BemMessage', clientMessageId: randomUUID() });
    await act('report message', B.second, 'post', `/chat/conversations/${chat.id}/messages/${message.id}/report`, { reason: 'BemReason of the report' });
    await act('home', B.member, 'put', '/map/mine', { title: 'BemHome', district: 'BemDistrict', municipality: 'BemTown', latitude: 27.1, longitude: 85.1,
      visibility: 'PUBLIC_AGGREGATE', mapConsent: true, protectedLocation: false, version: 0 });
    await act('claim', await B.newcomer('BemClaimant'), 'post', '/claims', { targetPersonId: B.people.Bemcousin, relationshipDescription: 'BemClaim', statementOfTruth: true });
    await act('ask', await B.newcomer('BemAsker'), 'post', '/newcomers/ask', { fatherName: 'BemFather' });
    await t.db.query("INSERT INTO duplicate_candidates(person_a_id,person_b_id,confidence_score,detection_signals) VALUES($1,$2,0.9,'{}')",
      [B.people.Bemson, B.people.Bemsecond].sort());
    for (let i = 0; i < 3; i++) {
      const made = (await t.db.query(`INSERT INTO persons(gender,living_status,branch_id,family_id,generation,birth_date_ad,profile_visibility,version)
        VALUES('MALE','LIVING',$1,$2,4,NULL,'PUBLIC',1) RETURNING id`, [B.branch, B.family])).rows[0].id;
      await t.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Madeup-Rai',$2,TRUE)", [made, `BemExtra${i}`]);
    }
    expect(done).toEqual([]);

    const changed: string[] = [];
    for (const [name, who] of Object.entries(readers)) {
      const after = await snapshot(who);
      for (const [route, answer] of Object.entries(after)) {
        const shows = /Bem[A-Z]?\w*/.exec(answer.replace(/Bem(?=["&])/g, ''))?.[0];
        if (shows) changed.push(`${name} ${route}: shows ${shows}`);
        else if (answer !== before[name][route]) changed.push(`${name} ${route}: ${before[name][route].slice(0, 300)}  ->  ${answer.slice(0, 300)}`);
      }
    }
    expect(changed).toEqual([]);
  }, 240000);
});
