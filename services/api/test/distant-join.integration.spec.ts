import { randomUUID } from 'crypto';
import { readFileSync } from 'fs';
import { join } from 'path';
import { Role } from '@kashyap/contracts';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { accountFamiliesSql, syncFamilyAdminRoles } from '../src/database/repositories/families';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';
import { readSurface } from './helpers/read-surface';

const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';

/**
 * PLACE-46 integration tests (real PostgreSQL):
 *  - Switch off (FAMILY_DISTANT_JOIN_ENABLED): all new routes return 404, capability false
 *  - Part A: distant relative already in tree requires second yes; wrong callers refused; races safe
 *  - Part B: step-by-step path proposes missing people via change_requests only; forgotten names stay "Name not known"
 *  - Part C: "place not known yet" — under 18 refused, limit 5 waiting, full read-surface sweep,
 *    chat with inviter, invited-only posts/events, two admins racing, private branch hidden, leave/end,
 *    migration 160 down & up.
 * Fictional names only.
 */
describe('PLACE-46: distant relatives and place not known yet (PostgreSQL)', () => {
  let t: BranchFamily;
  let dharan: string;
  let surface: ReturnType<typeof readSurface>;
  const savedFlag = process.env.FAMILY_DISTANT_JOIN_ENABLED;

  const adultAccount = async (name: string, birthAd = '1990-05-10'): Promise<Who> => {
    const email = `${name.toLowerCase().replace(/[^a-z0-9]/g, '')}-${randomUUID().slice(0, 8)}@example.org`;
    const userId = await t.f.account(
      { personalProfile: { fullName: name, nameLanguage: 'en', birthDate: { calendar: 'AD', value: birthAd } } },
      Role.REGISTERED_USER,
    );
    await t.db.query(
      `INSERT INTO account_email_identities (user_id, email, verified_at)
       VALUES ($1, $2, NOW()) ON CONFLICT DO NOTHING`,
      [userId, email],
    );
    const token = await t.f.token(userId);
    return { userId, personId: '', token };
  };

  const minorAccount = async (name: string): Promise<Who> => {
    const year = new Date().getUTCFullYear() - 12;
    return adultAccount(name, `${year}-06-15`);
  };

  const noAgeAccount = async (): Promise<Who> => {
    const userId = await t.f.account({}, Role.REGISTERED_USER);
    await t.db.query(
      `INSERT INTO account_email_identities (user_id, email, verified_at)
       VALUES ($1, $2, NOW()) ON CONFLICT DO NOTHING`,
      [userId, `noage-${randomUUID().slice(0, 8)}@example.org`],
    );
    const token = await t.f.token(userId);
    return { userId, personId: '', token };
  };

  beforeAll(async () => {
    process.env.FAMILY_DISTANT_JOIN_ENABLED = 'true';
    t = await branchFamily('distant_join_place46');
    surface = readSurface(() => t as never, UNKNOWN);
    ({ dharan } = await t.branches());
    (t as unknown as { A: unknown }).A = { father: t.p.Pokowner, grandfather: t.p.Topgrand };
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvadmin });
  }, 240000);

  afterAll(async () => {
    if (savedFlag === undefined) delete process.env.FAMILY_DISTANT_JOIN_ENABLED;
    else process.env.FAMILY_DISTANT_JOIN_ENABLED = savedFlag;
    await t?.close();
  });

  describe('feature switch FAMILY_DISTANT_JOIN_ENABLED', () => {
    it('returns 404 on every new route and reports capability false while off', async () => {
      process.env.FAMILY_DISTANT_JOIN_ENABLED = 'false';
      try {
        const caps = await t.call(t.who.Pokowner, 'get', '/capabilities');
        expect(caps.body.familyDistantJoin).toBe(false);

        const checks: Array<['get' | 'post', string, object?]> = [
          ['post', '/distant-join/invites', { targetPersonId: t.p.Narayan }],
          ['post', '/distant-join/invites/accept', { token: 'a'.repeat(43) }],
          ['get', '/distant-join/second-yes'],
          ['get', `/distant-join/second-yes/${UNKNOWN}`],
          ['post', `/distant-join/second-yes/${UNKNOWN}/answer`, { decision: 'YES' }],
          ['get', '/distant-join/paths/drafts'],
          ['post', '/distant-join/paths/drafts', { steps: [] }],
          ['post', '/distant-join/paths/submit', { steps: [] }],
          ['post', '/distant-join/unplaced/invites', {}],
          ['post', '/distant-join/unplaced/accept', { token: 'a'.repeat(43) }],
          ['get', '/distant-join/unplaced/me'],
          ['get', '/distant-join/unplaced/me/invites'],
          ['get', '/distant-join/unplaced/me/chat'],
          ['post', '/distant-join/unplaced/me/chat', { text: 'hello' }],
          ['post', '/distant-join/unplaced/me/leave'],
          ['get', `/distant-join/families/${t.family}/unplaced`],
          ['post', `/distant-join/unplaced/${UNKNOWN}/place-existing`, { personId: t.p.Narayan }],
          ['post', `/distant-join/unplaced/${UNKNOWN}/end`, {}],
        ];
        for (const [method, path, body] of checks) {
          const res = await t.call(t.who.Pokowner, method, path, body);
          expect(res.status).toBe(404);
        }
      } finally {
        process.env.FAMILY_DISTANT_JOIN_ENABLED = 'true';
      }
      const capsOn = await t.call(t.who.Pokowner, 'get', '/capabilities');
      expect(capsOn.body.familyDistantJoin).toBe(true);
    });
  });

  describe('Part A: distant relative already in tree requires second yes', () => {
    it('refuses close family on the distant route so close family stays as today', async () => {
      const res = await t.call(t.who.Pokowner, 'post', '/distant-join/invites', {
        targetPersonId: t.p.Poksis,
      });
      expect(res.status).toBe(409);
      expect(res.body.errorCode).toBe('USE_CLOSE_RELATIVE_INVITE');
    });

    it('requires a second yes from a closer relative or admin, blocks inviter/newcomer/unrelated, and handles two answering at once', async () => {
      const targetId = await t.person('MohanTarget');
      await t.parent('Narayan', 'MohanTarget');
      await t.person('MohanSib');
      await t.parent('Narayan', 'MohanSib');
      const closer = await t.signIn('MohanSib');
      await t.person('Unrelated');
      const stranger = await t.signIn('Unrelated');
      const newcomer = await adultAccount('Mohan Applicant');

      const issued = await t.must(t.who.Pokowner, 'post', '/distant-join/invites', {
        targetPersonId: targetId,
        way: 'QR',
        relationPath: [
          { name: 'Pokowner', relation: 'SELF', personId: t.p.Pokowner, isInTree: true },
          { name: null, relation: 'PARENT', isInTree: false },
          { name: 'Mohan Fictional', relation: 'CHILD', isInTree: false },
        ],
      });
      expect(issued.token).toBeTruthy();

      // Newcomer says "this is me" -> WAITING_SECOND (NOT joined yet).
      const accepted = await t.must(newcomer, 'post', '/distant-join/invites/accept', { token: issued.token });
      expect(accepted.status).toBe('WAITING_SECOND');
      const personBefore = (await t.db.query('SELECT is_claimed, claimed_user_id FROM persons WHERE id = $1', [targetId])).rows[0];
      expect(personBefore.is_claimed).toBe(false);
      expect(personBefore.claimed_user_id).toBeNull();

      // Wrong people cannot give the second yes.
      const byInviter = await t.call(t.who.Pokowner, 'post', `/distant-join/second-yes/${issued.id}/answer`, { decision: 'YES' });
      expect(byInviter.status).toBe(403);
      expect(byInviter.body.errorCode).toBe('SECOND_YES_SELF_NOT_ALLOWED');

      const byNewcomer = await t.call(newcomer, 'post', `/distant-join/second-yes/${issued.id}/answer`, { decision: 'YES' });
      expect(byNewcomer.status).toBe(403);

      const byStranger = await t.call(stranger, 'post', `/distant-join/second-yes/${issued.id}/answer`, { decision: 'YES' });
      expect(byStranger.status).toBe(403);
      expect(byStranger.body.errorCode).toBe('SECOND_YES_NOT_ALLOWED');

      // Closer relative sees it in pending list.
      const list = await t.must(closer, 'get', '/distant-join/second-yes');
      expect(list.some((r: { id: string }) => r.id === issued.id)).toBe(true);

      // Two eligible people (closer relative + another admin) answer at the exact same moment.
      await t.person('SecondAdmin');
      const secondAdmin = await t.signIn('SecondAdmin');
      await t.db.query(
        `UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1 AND family_id = $2`,
        [secondAdmin.userId, t.family],
      );

      const [r1, r2] = await Promise.all([
        t.call(closer, 'post', `/distant-join/second-yes/${issued.id}/answer`, { decision: 'YES' }),
        t.call(secondAdmin, 'post', `/distant-join/second-yes/${issued.id}/answer`, { decision: 'YES' }),
      ]);
      expect([r1.status, r2.status].sort()).toEqual([200, 409]);

      const personAfter = (await t.db.query('SELECT is_claimed, claimed_user_id FROM persons WHERE id = $1', [targetId])).rows[0];
      expect(personAfter.is_claimed).toBe(true);
      expect(personAfter.claimed_user_id).toBe(newcomer.userId);
    });

    it('keeps person unclaimed on SOMEONE_ELSE and NOT_SURE', async () => {
      const targetId = await t.person('SitaTarget');
      await t.parent('Narayan', 'SitaTarget');
      await t.person('SitaParent');
      await t.parent('SitaParent', 'SitaTarget');
      const closer = await t.signIn('SitaParent');
      const applicant = await adultAccount('Sita Applicant');

      const issued = await t.must(t.who.Poksis, 'post', '/distant-join/invites', { targetPersonId: targetId });
      await t.must(applicant, 'post', '/distant-join/invites/accept', { token: issued.token });
      const ans = await t.must(closer, 'post', `/distant-join/second-yes/${issued.id}/answer`, { decision: 'SOMEONE_ELSE' });
      expect(ans.status).toBe('SOMEONE_ELSE');

      const person = (await t.db.query('SELECT is_claimed FROM persons WHERE id = $1', [targetId])).rows[0];
      expect(person.is_claimed).toBe(false);
    });
  });

  describe('Part B: step-by-step path proposes missing people via change_requests only', () => {
    it('enforces max hops and rejects circular paths', async () => {
      const tooLong = Array.from({ length: 10 }, (_, idx) => ({
        name: `Step ${idx}`,
        relation: idx === 0 ? 'SELF' : 'CHILD',
        isInTree: false,
      }));
      const rLong = await t.call(t.who.Pokowner, 'post', '/distant-join/paths/submit', { steps: tooLong });
      expect(rLong.status).toBe(400);
      expect(rLong.body.errorCode).toBe('PATH_TOO_LONG');

      const circular = [
        { name: 'Me', relation: 'SELF', personId: t.p.Pokowner, isInTree: true },
        { name: 'Again', relation: 'PARENT', personId: t.p.Pokowner, isInTree: true },
      ];
      const rCirc = await t.call(t.who.Pokowner, 'post', '/distant-join/paths/submit', { steps: circular });
      expect(rCirc.status).toBe(400);
      expect(rCirc.body.errorCode).toBe('PATH_CIRCULAR');
    });

    it('creates change requests only for missing steps, stores forgotten name as "Name not known", never writes persons directly', async () => {
      const beforePersons = (await t.db.query('SELECT count(*)::int AS n FROM persons')).rows[0].n;
      const submitted = await t.must(t.who.Pokowner, 'post', '/distant-join/paths/submit', {
        targetName: 'Mohan Chaudhary',
        steps: [
          { name: 'Pokowner', relation: 'SELF', personId: t.p.Pokowner, isInTree: true },
          { name: 'Harka', relation: 'PARENT', personId: t.p.Harka, isInTree: true },
          { name: null, relation: 'PARENT', isInTree: false, fillInLater: true },
          { name: 'Gopal Fictional', relation: 'CHILD', isInTree: false },
          { name: 'Mohan Fictional', relation: 'CHILD', isInTree: false },
        ],
      });
      expect(submitted.status).toBe('SUBMITTED');
      expect(submitted.changeRequestIds).toHaveLength(3);

      const afterPersons = (await t.db.query('SELECT count(*)::int AS n FROM persons')).rows[0].n;
      expect(afterPersons).toBe(beforePersons);

      const crs = (await t.db.query(
        `SELECT status, proposed_changes FROM genealogy_change_requests
          WHERE id = ANY($1::uuid[])
          ORDER BY (proposed_changes->>'relationPathStepIndex')::int ASC`,
        [submitted.changeRequestIds],
      )).rows;
      expect(crs).toHaveLength(3);
      expect(crs[0].status).toBe('PENDING');
      expect(crs[1].status).toBe('ON_HOLD');
      expect(crs[2].status).toBe('ON_HOLD');
      const unknown = crs.find((c: { proposed_changes: { nameUnknown?: boolean } }) => c.proposed_changes.nameUnknown);
      expect(unknown.proposed_changes.primaryNameEnglish).toBe('Name not known');
      expect(unknown.proposed_changes.primaryNameNepali).toBe('नाम थाहा छैन');
    });
  });

  describe('Part C: "Place not known yet"', () => {
    it('blocks under-18 and unknown-age accounts from joining without a place', async () => {
      const inv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const minor = await minorAccount('Young Fictional');
      const rMinor = await t.call(minor, 'post', '/distant-join/unplaced/accept', { token: inv.token });
      expect(rMinor.status).toBe(403);
      expect(rMinor.body.errorCode).toBe('MINOR_NOT_ALLOWED');

      const noAge = await noAgeAccount();
      const rNoAge = await t.call(noAge, 'post', '/distant-join/unplaced/accept', { token: inv.token });
      expect(rNoAge.status).toBe(403);
      expect(rNoAge.body.errorCode).toBe('ADULT_AGE_NOT_KNOWN');
    });

    it('enforces max 5 waiting per inviter', async () => {
      await t.person('LimitInviter');
      const inviter = await t.signIn('LimitInviter');
      for (let i = 0; i < 5; i++) {
        const inv = await t.must(inviter, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
        const acc = await adultAccount(`Waiter ${i} Fictional`);
        const joined = await t.must(acc, 'post', '/distant-join/unplaced/accept', { token: inv.token });
        expect(joined.status).toBe('WAITING');
      }
      const sixth = await t.call(inviter, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      expect(sixth.status).toBe(409);
      expect(sixth.body.errorCode).toBe('UNPLACED_LIMIT_REACHED');
    });

    it('gives zero family sight on EVERY read address, allows only chat with inviter and invited-by-name posts/events', async () => {
      const inv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const salma = await adultAccount('Salma Fictional');
      const me = await t.must(salma, 'post', '/distant-join/unplaced/accept', { token: inv.token });
      expect(me.status).toBe('WAITING');

      const accRow = (await t.db.query('SELECT person_id FROM user_accounts WHERE id = $1', [salma.userId])).rows[0];
      expect(accRow.person_id).toBeNull();
      const fmCount = (await t.db.query('SELECT count(*)::int AS n FROM family_memberships WHERE account_id = $1', [salma.userId])).rows[0].n;
      expect(fmCount).toBe(0);

      const openPost = (await t.must(t.who.Poksis, 'post', '/community/posts', { title: 'SecretFamPost', content: 'SecretFamWords', category: 'DISCUSSION' })).id;
      const invitedPost = (await t.must(t.who.Poksis, 'post', '/community/posts', { title: 'SalmaInvitedPost', content: 'Welcome Salma', category: 'DISCUSSION' })).id;
      await t.db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id = ANY($1::uuid[])", [[openPost, invitedPost]]);
      await t.must(t.who.Poksis, 'post', `/distant-join/posts/${invitedPost}/invite`, { unplacedId: me.id });

      const openEvent = (await t.must(t.who.Poksis, 'post', '/calendar/events', {
        title: 'SecretFamEvent', description: 'Private', location: 'Home', eventType: 'GENERAL_EVENT',
        audienceScope: 'COMMUNITY', startsAt: new Date(Date.now() + 3 * 86_400_000).toISOString(), reminderOffsets: [],
      })).id;
      const invitedEvent = (await t.must(t.who.Poksis, 'post', '/calendar/events', {
        title: 'SalmaInvitedEvent', description: 'Dinner', location: 'Courtyard', eventType: 'GENERAL_EVENT',
        audienceScope: 'INVITED_ONLY', startsAt: new Date(Date.now() + 4 * 86_400_000).toISOString(), reminderOffsets: [],
      })).id;
      await t.db.query('INSERT INTO event_invitations (event_id, invited_user_id) VALUES ($1, $2)', [invitedEvent, salma.userId]);

      const leaked: string[] = [];
      const secrets = ['SecretFamPost', 'SecretFamEvent', 'Pokchild', 'Pokowner', 'Prvadmin', t.p.Pokchild, t.p.Prvadmin, openPost, openEvent];
      for (const route of surface.readRoutes()) {
        if (route.startsWith('/distant-join/unplaced/me') || route === '/capabilities' || route === '/health' || route.startsWith('/auth')) continue;
        const count = (route.match(/:\w+/g) ?? []).length;
        const url = route.replace(/:\w+/g, () => count === 1 ? t.p.Pokowner : t.family);
        const res = await t.call(salma, 'get', url);
        const text = JSON.stringify(res.body ?? {});
        for (const secret of secrets) {
          if (text.includes(secret) && !url.includes(secret)) {
            leaked.push(`${route} leaked ${secret}`);
          }
        }
      }
      expect(leaked).toEqual([]);

      const myInvites = await t.must(salma, 'get', '/distant-join/unplaced/me/invites');
      const titles = myInvites.items.map((i: { title: string }) => i.title).sort();
      expect(titles).toEqual(['SalmaInvitedEvent', 'SalmaInvitedPost']);

      const sent = await t.must(salma, 'post', '/distant-join/unplaced/me/chat', { text: 'Hello from Salma' });
      expect(sent.text).toBe('Hello from Salma');
      const inviterChat = await t.must(t.who.Pokowner, 'get', `/distant-join/unplaced/${me.id}/chat`);
      expect(inviterChat.messages.some((m: { text: string }) => m.text === 'Hello from Salma')).toBe(true);

      const left = await t.must(salma, 'post', '/distant-join/unplaced/me/leave');
      expect(left.left).toBe(true);
    }, 600000);

    it('sees no family at all: while waiting, after leaving, after being ended, or let in through another door', async () => {
      const families = async (who: Who) => (await t.db.query<{ family_id: string }>(
        `SELECT family_id FROM (${accountFamiliesSql('$1::uuid')}) seen`, [who.userId])).rows.map((r) => r.family_id);
      const join = async (name: string) => {
        const inv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'MIT_FRIEND' });
        const who = await adultAccount(name);
        const me = await t.must(who, 'post', '/distant-join/unplaced/accept', { token: inv.token });
        return { who, id: me.id as string };
      };
      const leaver = await join('Leaver Fictional');
      expect(await families(leaver.who)).toEqual([]);
      await t.must(leaver.who, 'post', '/distant-join/unplaced/me/leave');
      expect(await families(leaver.who)).toEqual([]);

      const ended = await join('Ended Fictional');
      await t.must(t.who.Pokowner, 'post', `/distant-join/unplaced/${ended.id}/end`, {});
      expect(await families(ended.who)).toEqual([]);

      // The sign-in invite only opens the app: it must not show the family that has not placed them yet.
      const invited = await join('Invited Fictional');
      await t.db.query(
        `INSERT INTO access_invites (family_id, issuer_account_id, destination_hash, destination_hint, channel, status, used_by, used_at, expires_at)
         VALUES ($1, $2, $3, 'i***@example.org', 'email', 'used', $4, NOW(), NOW() + INTERVAL '1 day')`,
        [t.family, t.who.Pokowner.userId, randomUUID().replace(/-/g, '').repeat(2), invited.who.userId]);
      expect(await families(invited.who)).toEqual([]);
      await t.must(invited.who, 'post', '/distant-join/unplaced/me/leave');
      expect(await families(invited.who)).toEqual([]);
    });

    it('hides unplaced members invited by a private branch from outside admins', async () => {
      await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
      try {
        const inv = await t.must(t.who.Prvadmin, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
        const hiddenGuest = await adultAccount('PrivateGuest Fictional');
        await t.must(hiddenGuest, 'post', '/distant-join/unplaced/accept', { token: inv.token });

        const ownerView = await t.must(t.who.Pokowner, 'get', `/distant-join/families/${t.family}/unplaced`);
        expect(ownerView.members.some((m: { name: string }) => m.name === 'PrivateGuest Fictional')).toBe(false);

        const badPath = await t.call(t.who.Pokowner, 'post', '/distant-join/paths/submit', {
          steps: [{ name: 'Hidden', relation: 'SELF', personId: t.p.Prvcousin, isInTree: true }],
        });
        expect(badPath.status).toBe(404);
      } finally {
        await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '25 hours' WHERE id = $1", [dharan]);
        await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: false });
      }
    });

    it('PLACE-46: a disconnected family admin can propose first; a later admin gets 409 with no partial writes', async () => {
      const inv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const guest = await adultAccount('PlacementOrder Fictional');
      const unplaced = await t.must(guest, 'post', '/distant-join/unplaced/accept', { token: inv.token });
      const free = await t.person('OrderSpot');
      await t.parent('Narayan', 'OrderSpot');
      await t.person('OrderAdmin');
      const admin = await t.signIn('OrderAdmin');
      await t.db.query("UPDATE family_memberships SET role='ADMIN' WHERE account_id=$1 AND family_id=$2", [admin.userId, t.family]);
      const first = await t.call(admin, 'post', `/distant-join/unplaced/${unplaced.id}/place-existing`, { personId: free });
      expect(first.status).toBe(200);
      expect(first.body.status).toBe('WAITING_SECOND');
      const before = (await t.db.query('SELECT * FROM unplaced_memberships WHERE id=$1', [unplaced.id])).rows;
      const second = await t.call(t.who.Pokowner, 'post', `/distant-join/unplaced/${unplaced.id}/place-existing`, { personId: free });
      expect(second.status).toBe(409);
      expect(second.body.errorCode).toBe('UNPLACED_ALREADY_HANDLED');
      expect((await t.db.query('SELECT * FROM unplaced_memberships WHERE id=$1', [unplaced.id])).rows).toEqual(before);
      expect((await t.db.query('SELECT id FROM distant_relative_joins WHERE source_unplaced_id=$1', [unplaced.id])).rows).toEqual([{ id: first.body.distantJoinId }]);
      expect((await t.db.query('SELECT claimed_user_id FROM persons WHERE id=$1', [free])).rows[0].claimed_user_id).toBeNull();
      expect((await t.db.query('SELECT person_id FROM user_accounts WHERE id=$1', [guest.userId])).rows[0].person_id).toBeNull();
      await t.must(t.who.Pokowner, 'post', `/distant-join/unplaced/${unplaced.id}/end`, { reason: 'Fictional regression completed' });
      // Do not leave an extra admin for the subsequent sole-admin scenarios.
      await t.db.query("UPDATE family_memberships SET role='MEMBER' WHERE account_id=$1 AND family_id=$2", [admin.userId, t.family]);
    });

    it('prevents two admins from placing the same unplaced member at once, enforces one account per person, and supports admin end', async () => {
      const inv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const guest = await adultAccount('RaceGuest Fictional');
      const unplaced = await t.must(guest, 'post', '/distant-join/unplaced/accept', { token: inv.token });

      const freeSpot = await t.person('FreeSpot');
      await t.parent('Narayan', 'FreeSpot');

      const taken = await t.call(t.who.Pokowner, 'post', `/distant-join/unplaced/${unplaced.id}/place-existing`, {
        personId: t.p.Poksis,
      });
      expect(taken.status).toBe(409);
      expect(taken.body.errorCode).toBe('PERSON_ALREADY_CLAIMED');

      await t.person('RaceAdmin');
      const secondAdmin = await t.signIn('RaceAdmin');
      await t.db.query(
        `UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1 AND family_id = $2`,
        [secondAdmin.userId, t.family],
      );

      const [p1, p2] = await Promise.all([
        t.call(t.who.Pokowner, 'post', `/distant-join/unplaced/${unplaced.id}/place-existing`, { personId: freeSpot }),
        t.call(secondAdmin, 'post', `/distant-join/unplaced/${unplaced.id}/place-existing`, { personId: freeSpot }),
      ]);
      expect([p1.status, p2.status].sort()).toEqual([200, 409]);

      const inv2 = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'MIT_FRIEND' });
      const mit = await adultAccount('Binita Fictional');
      const mitRow = await t.must(mit, 'post', '/distant-join/unplaced/accept', { token: inv2.token });
      expect(mitRow.status).toBe('MIT_FRIEND');
      const ended = await t.must(t.who.Pokowner, 'post', `/distant-join/unplaced/${mitRow.id}/end`, { reason: 'No longer needed' });
      expect(ended.status).toBe('ENDED');
    });
  });

  describe('Migration 160 down and up', () => {
    it('rolls back cleanly and reapplies cleanly', async () => {
      const root = join(__dirname, '../../../database/migrations');
      const downSql = readFileSync(join(root, '160_distant_join.down.sql'), 'utf8');
      const upSql = readFileSync(join(root, '160_distant_join.sql'), 'utf8');
      // 161 builds on these tables, so it comes off first and goes back last.
      const later = (name: string) => readFileSync(join(root, name), 'utf8');
      await t.db.query(later('161_sole_admin_decisions.down.sql'));
      await t.db.query(downSql);
      const gone = await t.db.query(
        `SELECT count(*)::int AS n FROM information_schema.tables
          WHERE table_name IN ('unplaced_memberships', 'unplaced_invites', 'distant_relative_joins', 'relation_path_drafts', 'post_direct_invites')`,
      );
      expect(gone.rows[0].n).toBe(0);
      await t.db.query(upSql);
      const back = await t.db.query(
        `SELECT count(*)::int AS n FROM information_schema.tables
          WHERE table_name IN ('unplaced_memberships', 'unplaced_invites', 'distant_relative_joins', 'relation_path_drafts', 'post_direct_invites')`,
      );
      expect(back.rows[0].n).toBe(5);
      await t.db.query(later('161_sole_admin_decisions.sql'));
    });
  });

  describe('PLACE-46 completion & attacker audit', () => {
    it('chains missing path relatives with waits_for_id, refuses out-of-order approval in EN/NE, and closes descendants on refusal', async () => {
      const anchor = await t.person('PathAnchor');
      await t.parent('Narayan', 'PathAnchor');
      const author = await t.signIn('PathAnchor');

      const submitted = await t.must(author, 'post', '/distant-join/paths/submit', {
        targetName: 'ChainEnd Fictional',
        steps: [
          { name: 'PathAnchor', relation: 'SELF', personId: anchor, isInTree: true },
          { name: 'ChainStep1 Fictional', relation: 'CHILD', isInTree: false },
          { name: 'ChainStep2 Fictional', relation: 'CHILD', isInTree: false },
          { name: 'ChainEnd Fictional', relation: 'CHILD', isInTree: false },
        ],
      });
      expect(submitted.changeRequestIds).toHaveLength(3);
      const [cr1, cr2, cr3] = submitted.changeRequestIds as string[];

      const states = (await t.db.query<{ id: string; status: string; waits_for_id: string | null }>(
        'SELECT id, status, waits_for_id FROM genealogy_change_requests WHERE id = ANY($1::uuid[])',
        [[cr1, cr2, cr3]],
      )).rows;
      const byId = new Map(states.map((s) => [s.id, s]));
      expect(byId.get(cr1)?.status).toBe('PENDING');
      expect(byId.get(cr1)?.waits_for_id).toBeNull();
      expect(byId.get(cr2)?.status).toBe('ON_HOLD');
      expect(byId.get(cr2)?.waits_for_id).toBe(cr1);
      expect(byId.get(cr3)?.status).toBe('ON_HOLD');
      expect(byId.get(cr3)?.waits_for_id).toBe(cr2);

      // Approving step 2 before step 1 fails cleanly in both languages and leaves DB unchanged.
      const early = await t.call(t.who.Pokowner, 'post', `/change-requests/${cr2}/review`, { status: 'APPROVED' });
      expect(early.status).toBe(409);
      expect(early.body.errorCode).toBe('WAITS_FOR_EARLIER_RELATIVE');
      expect(early.body.message).toMatch(/earlier relative/i);
      expect(early.body.messageNepali).toMatch(/अघिल्लो/);
      const stillHold = (await t.db.query('SELECT status FROM genealogy_change_requests WHERE id = $1', [cr2])).rows[0].status;
      expect(stillHold).toBe('ON_HOLD');

      // Refusing step 1 closes step 2 and step 3 with FIRST_REFUSED.
      await t.must(t.who.Pokowner, 'post', `/change-requests/${cr1}/review`, { status: 'REJECTED', reviewNotes: 'Not right' });
      const closed = (await t.db.query<{ id: string; status: string; closed_because: string | null }>(
        'SELECT id, status, closed_because FROM genealogy_change_requests WHERE id = ANY($1::uuid[])',
        [[cr2, cr3]],
      )).rows;
      expect(closed.every((r) => r.status === 'WITHDRAWN' && r.closed_because === 'FIRST_REFUSED')).toBe(true);
    });

    it('enforces one active unplaced membership per account across all families via unique partial index', async () => {
      const otherFam = (await t.db.query<{ id: string }>(
        `INSERT INTO families (name_nepali, name_english, status) VALUES ('अर्को परिवार', 'Other Family', 'ACTIVE') RETURNING id`,
      )).rows[0].id;
      const otherInviterPerson = (await t.db.query<{ id: string }>(
        `INSERT INTO persons (gender, living_status, family_id) VALUES ('MALE', 'LIVING', $1) RETURNING id`,
        [otherFam],
      )).rows[0].id;
      const otherInviter = await t.f.account({}, Role.VERIFIED_MEMBER);
      await t.db.query(
        `UPDATE user_accounts SET person_id = $2 WHERE id = $1`,
        [otherInviter, otherInviterPerson],
      );
      await t.db.query(
        `UPDATE persons SET is_claimed = TRUE, claimed_user_id = $2 WHERE id = $1`,
        [otherInviterPerson, otherInviter],
      );
      await t.db.query(
        `INSERT INTO family_memberships (family_id, account_id, person_id, role, status) VALUES ($1, $2, $3, 'OWNER', 'ACTIVE')`,
        [otherFam, otherInviter, otherInviterPerson],
      );

      const inv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const guest = await adultAccount('GlobalUniq Fictional');
      await t.must(guest, 'post', '/distant-join/unplaced/accept', { token: inv.token });

      // Unique partial index rejects a second active row in another family directly in PostgreSQL.
      await expect(
        t.db.query(
          `INSERT INTO unplaced_memberships (family_id, account_id, inviter_user_id, inviter_person_id, status)
           VALUES ($1, $2, $3, $4, 'WAITING')`,
          [otherFam, guest.userId, otherInviter, otherInviterPerson],
        ),
      ).rejects.toMatchObject({ code: '23505' });

      // API also refuses accepting an unplaced invite in a second family.
      const inv2 = await t.must({ userId: otherInviter, personId: otherInviterPerson, token: await t.f.token(otherInviter) },
        'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const second = await t.call(guest, 'post', '/distant-join/unplaced/accept', { token: inv2.token });
      expect(second.status).toBe(409);
      expect(second.body.errorCode).toBe('ALREADY_UNPLACED');
    });

    it('falls back to a safe non-private family admin when inviter is suspended, never exposing a private branch admin', async () => {
      await t.person('SuspendedInv');
      const suspendedInv = await t.signIn('SuspendedInv');
      const inv = await t.must(suspendedInv, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const waiter = await adultAccount('FallbackWaiter Fictional');
      const me = await t.must(waiter, 'post', '/distant-join/unplaced/accept', { token: inv.token });

      // Suspend the inviter and make sure a private-branch admin exists before checking fallback.
      await t.db.query('UPDATE user_accounts SET is_suspended = TRUE WHERE id = $1', [suspendedInv.userId]);
      await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '25 hours' WHERE id = $1", [dharan]);
      await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
      await t.db.query(
        `UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1 AND family_id = $2`,
        [t.who.Prvadmin.userId, t.family],
      );
      try {
        const sent = await t.must(waiter, 'post', '/distant-join/unplaced/me/chat', { text: 'Need help' });
        expect(sent.text).toBe('Need help');
        const otherPart = (await t.db.query<{ user_id: string }>(
          `SELECT p.user_id FROM chat_participants p
             JOIN chat_messages m ON m.conversation_id = p.conversation_id
            WHERE m.id = $1 AND p.user_id <> $2`,
          [sent.id, waiter.userId],
        )).rows[0];
        expect(otherPart.user_id).not.toBe(suspendedInv.userId);
        expect(otherPart.user_id).not.toBe(t.who.Prvadmin.userId);
        expect(otherPart.user_id).toBe(t.who.Pokowner.userId);

        const meAfter = await t.must(waiter, 'get', '/distant-join/unplaced/me');
        expect(meAfter.inviterAvailable).toBe(false);
        expect(meAfter.id).toBe(me.id);
      } finally {
        await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '25 hours' WHERE id = $1", [dharan]);
        await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: false });
        await t.db.query(
          `UPDATE family_memberships SET role = 'MEMBER' WHERE account_id = $1 AND family_id = $2`,
          [t.who.Prvadmin.userId, t.family],
        );
      }
    });

    it('writes quiet bilingual family notices with allowed destinations and exact recipients', async () => {
      const target = await t.person('NoticeTarget');
      const closer = await t.person('NoticeCloser');
      await t.parent('NoticeTarget', 'NoticeCloser');
      const closerWho = await t.signIn('NoticeCloser');

      const distInv = await t.must(t.who.Pokowner, 'post', '/distant-join/invites', { targetPersonId: target });
      const joiner = await adultAccount('NoticeJoiner Fictional');
      const asked = await t.must(joiner, 'post', '/distant-join/invites/accept', { token: distInv.token });

      const askedNotice = (await t.db.query<{ new_value: { recipientIds?: string[] } }>(
        `SELECT new_value FROM audit_outbox WHERE action = 'DISTANT_SECOND_YES_NEEDED' AND entity_id = $1 ORDER BY created_at DESC LIMIT 1`,
        [asked.id],
      )).rows[0];
      expect(askedNotice?.new_value?.recipientIds).toBeDefined();
      expect(askedNotice.new_value.recipientIds).toContain(closerWho.userId);
      expect(askedNotice.new_value.recipientIds).not.toContain(t.who.Pokowner.userId);
      expect(askedNotice.new_value.recipientIds).not.toContain(joiner.userId);

      // Verify DB destination constraint allows '/distant-join'.
      const outboxRow = (await t.db.query<{ id: string }>(
        `SELECT id FROM audit_outbox WHERE action = 'DISTANT_SECOND_YES_NEEDED' AND entity_id = $1 LIMIT 1`,
        [asked.id],
      )).rows[0];
      await t.db.query(
        `INSERT INTO notification_inbox (outbox_id, recipient_user_id, category, action, message, destination)
         VALUES ($1, $2, 'WORKFLOW', 'DISTANT_SECOND_YES_NEEDED', 'नेपाली (English)', '/distant-join')`,
        [outboxRow.id, closerWho.userId],
      );

      // Answering emits DISTANT_SECOND_YES_ANSWERED to inviter and newcomer.
      await t.must(closerWho, 'post', `/distant-join/second-yes/${asked.id}/answer`, { decision: 'NOT_SURE' });
      const ansNotice = (await t.db.query<{ new_value: { recipientIds?: string[] } }>(
        `SELECT new_value FROM audit_outbox WHERE action = 'DISTANT_SECOND_YES_ANSWERED' AND entity_id = $1 ORDER BY created_at DESC LIMIT 1`,
        [asked.id],
      )).rows[0];
      expect(ansNotice.new_value.recipientIds).toContain(t.who.Pokowner.userId);
      expect(ansNotice.new_value.recipientIds).toContain(joiner.userId);

      // Unplaced join emits UNPLACED_MEMBER_WAITING to admins only (not newcomer).
      const uInv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const uJoiner = await adultAccount('NoticeUnplaced Fictional');
      const uRow = await t.must(uJoiner, 'post', '/distant-join/unplaced/accept', { token: uInv.token });
      const waitNotice = (await t.db.query<{ new_value: { recipientIds?: string[] } }>(
        `SELECT new_value FROM audit_outbox WHERE action = 'UNPLACED_MEMBER_WAITING' AND entity_id = $1 ORDER BY created_at DESC LIMIT 1`,
        [uRow.id],
      )).rows[0];
      expect(waitNotice.new_value.recipientIds).toContain(t.who.Pokowner.userId);
      expect(waitNotice.new_value.recipientIds).not.toContain(uJoiner.userId);
    });

    it('blocks attacker scenarios: self-invite, leaving cancels open placement, blocks, removed admin, repeated calls, private chat, group/media, and export/deletion', async () => {
      // 1. Inviter = newcomer
      const selfUInv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      expect((await t.call(t.who.Pokowner, 'post', '/distant-join/unplaced/accept', { token: selfUInv.token })).status).toBe(403);
      const far = await t.person('FarTarget');
      const selfDInv = await t.must(t.who.Pokowner, 'post', '/distant-join/invites', { targetPersonId: far });
      expect((await t.call(t.who.Pokowner, 'post', '/distant-join/invites/accept', { token: selfDInv.token })).status).toBe(403);

      // 2. Unplaced account cannot access group chats, media download links, or distant-join admin routes by id
      const guest = await adultAccount('AttackerGuest Fictional');
      const u = await t.must(guest, 'post', '/distant-join/unplaced/accept', { token: selfUInv.token });
      expect((await t.call(guest, 'get', '/chat/conversations')).status).toBe(403);
      expect((await t.call(guest, 'post', '/chat/conversations', { type: 'GROUP', title: 'EvilGroup', memberPersonIds: [] })).status).toBe(403);
      expect((await t.call(guest, 'post', '/chat/conversations', { type: 'DIRECT', personId: t.p.Pokowner })).status).toBe(403);
      expect((await t.call(guest, 'get', `/chat/conversations/${UNKNOWN}/messages/${UNKNOWN}/attachment`)).status).toBe(403);
      expect((await t.call(guest, 'get', `/chat/conversations/${UNKNOWN}/messages/${UNKNOWN}/attachment-url`)).status).toBe(403);
      expect((await t.call(guest, 'get', `/distant-join/families/${t.family}/unplaced`)).status).toBe(403);
      expect((await t.call(guest, 'get', `/distant-join/unplaced/${u.id}/chat`)).status).toBe(404);
      expect((await t.call(guest, 'get', `/distant-join/second-yes/${UNKNOWN}`)).status).toBe(404);

      // 3. Repeated sendUnplacedChat with same clientMessageId is idempotent
      const cmid = randomUUID();
      const m1 = await t.must(guest, 'post', '/distant-join/unplaced/me/chat', { text: 'Once', clientMessageId: cmid });
      const m2 = await t.must(guest, 'post', '/distant-join/unplaced/me/chat', { text: 'Once', clientMessageId: cmid });
      expect(m2.id).toBe(m1.id);

      // 4. Propose placement, then guest leaves -> open distant_relative_joins is cancelled & old chat/invites return 404
      const proposed = await t.must(t.who.Pokowner, 'post', `/distant-join/unplaced/${u.id}/place-existing`, { personId: far });
      await t.must(guest, 'post', '/distant-join/unplaced/me/leave');
      expect((await t.call(guest, 'post', '/distant-join/unplaced/me/leave')).status).toBe(200); // idempotent
      expect((await t.call(guest, 'get', '/distant-join/unplaced/me/chat')).status).toBe(404);
      expect((await t.call(guest, 'get', '/distant-join/unplaced/me/invites')).status).toBe(404);
      expect((await t.call(t.who.Pokowner, 'get', `/distant-join/unplaced/${u.id}/chat`)).status).toBe(404);
      const joinStatus = (await t.db.query<{ status: string }>(
        'SELECT status FROM distant_relative_joins WHERE id = $1',
        [proposed.distantJoinId],
      )).rows[0].status;
      expect(joinStatus).toBe('CANCELLED');
      // Re-using the consumed invite token fails
      expect((await t.call(guest, 'post', '/distant-join/unplaced/accept', { token: selfUInv.token })).status).toBe(404);

      // 5. Blocked inviter cannot write to unplaced member, GET stays neutral, and normal chat stays closed
      const blkInv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const blkGuest = await adultAccount('BlockedGuest Fictional');
      const blkRow = await t.must(blkGuest, 'post', '/distant-join/unplaced/accept', { token: blkInv.token });
      await t.db.query('INSERT INTO chat_blocks (blocker_id, blocked_id) VALUES ($1, $2)', [blkGuest.userId, t.who.Pokowner.userId]);
      const blockedView = await t.must(t.who.Pokowner, 'get', `/distant-join/unplaced/${blkRow.id}/chat`);
      expect(blockedView.blocked).toBe(true);
      expect(blockedView.blockedByMe).toBe(false);
      expect(blockedView.canWrite).toBe(false);
      expect((await t.call(t.who.Pokowner, 'post', `/distant-join/unplaced/${blkRow.id}/chat`, { text: 'blocked' })).status).toBe(403);
      await t.db.query('DELETE FROM chat_blocks WHERE blocker_id = $1 AND blocked_id = $2', [blkGuest.userId, t.who.Pokowner.userId]);

      // 6. Admin removed between queue load and action fails with 403
      await t.person('TempAdmin');
      const tempAdmin = await t.signIn('TempAdmin');
      await t.db.query(
        `UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1 AND family_id = $2`,
        [tempAdmin.userId, t.family],
      );
      await t.must(tempAdmin, 'get', `/distant-join/families/${t.family}/unplaced`);
      await t.db.query(
        `UPDATE family_memberships SET role = 'MEMBER' WHERE account_id = $1 AND family_id = $2`,
        [tempAdmin.userId, t.family],
      );
      expect((await t.call(tempAdmin, 'post', `/distant-join/unplaced/${blkRow.id}/end`, {})).status).toBe(403);

      // 7. Data export includes requester's own unplacedMemberships without tokens
      const exported = await t.must(blkGuest, 'get', '/profile/export');
      expect(Array.isArray(exported.unplacedMemberships)).toBe(true);
      expect(exported.unplacedMemberships.some((r: { id: string }) => r.id === blkRow.id)).toBe(true);
      expect(JSON.stringify(exported)).not.toContain(blkInv.token);

      // 8. Private-branch inviter chat is 404 to outside admin
      await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '25 hours' WHERE id = $1", [dharan]);
      await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
      try {
        const prvInv = await t.must(t.who.Prvadmin, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
        const prvGuest = await adultAccount('PrvChatGuest Fictional');
        const prvRow = await t.must(prvGuest, 'post', '/distant-join/unplaced/accept', { token: prvInv.token });
        expect((await t.call(t.who.Pokowner, 'get', `/distant-join/unplaced/${prvRow.id}/chat`)).status).toBe(404);
        expect((await t.call(t.who.Pokowner, 'post', `/distant-join/unplaced/${prvRow.id}/end`, {})).status).toBe(404);
      } finally {
        await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '25 hours' WHERE id = $1", [dharan]);
        await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: false });
      }

      // 9. Account deletion cleans up unplaced memberships, open invites, joins, drafts, and post invites
      const delInv = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const delGuest = await adultAccount('DeleteMe Fictional');
      const delRow = await t.must(delGuest, 'post', '/distant-join/unplaced/accept', { token: delInv.token });
      const post = (await t.must(t.who.Pokowner, 'post', '/community/posts', { title: 'DelPost', content: 'Body', category: 'DISCUSSION' })).id;
      await t.db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id = $1", [post]);
      await t.must(t.who.Pokowner, 'post', `/distant-join/posts/${post}/invite`, { unplacedId: delRow.id });
      const delDraft = (await t.db.query<{ id: string }>(
        `INSERT INTO relation_path_drafts (family_id, author_user_id, target_name, steps, status)
         VALUES ($1, $2, 'DraftTarget', '[]'::jsonb, 'DRAFT') RETURNING id`,
        [t.family, delGuest.userId],
      )).rows[0].id;
      const openDelJoin = await t.must(t.who.Pokowner, 'post', `/distant-join/unplaced/${delRow.id}/place-existing`, { personId: far });
      await t.db.query(
        `UPDATE user_accounts SET deletion_requested_at = NOW() - INTERVAL '31 days', deletion_effective_at = NOW() - INTERVAL '1 day' WHERE id = $1`,
        [delGuest.userId],
      );
      const deletionSvc = t.f.moduleRef.get(AccountDeletionService, { strict: false });
      await deletionSvc.runDue();
      expect((await t.db.query('SELECT status FROM unplaced_memberships WHERE id = $1', [delRow.id])).rows[0].status).toBe('LEFT');
      expect((await t.db.query('SELECT status FROM distant_relative_joins WHERE id = $1', [openDelJoin.distantJoinId])).rows[0].status).toBe('CANCELLED');
      expect((await t.db.query('SELECT count(*)::int AS n FROM relation_path_drafts WHERE id = $1', [delDraft])).rows[0].n).toBe(0);
      expect((await t.db.query('SELECT count(*)::int AS n FROM post_direct_invites WHERE invited_user_id = $1', [delGuest.userId])).rows[0].n).toBe(0);

      // 10. Push delivery targets resolve to the exact screens for the new notices
      const inboxSvc = t.f.moduleRef.get(NotificationInboxService, { strict: false });
      for (const [action, expectedKind] of [
        ['DISTANT_SECOND_YES_NEEDED', 'secondYes'],
        ['UNPLACED_MEMBER_WAITING', 'waitingForPlace'],
        ['DISTANT_SECOND_YES_ANSWERED', 'family'],
        ['UNPLACED_MEMBER_PLACED', 'family'],
      ] as const) {
        const oid = (await t.db.query<{ id: string }>(
          `INSERT INTO audit_outbox (action, entity_type, entity_id, actor_id, new_value)
           VALUES ($1, 'DISTANT_RELATIVE_JOIN', $2, $3, '{}'::jsonb) RETURNING id`,
          [action, randomUUID(), t.who.Pokowner.userId],
        )).rows[0].id;
        const did = (await t.db.query<{ id: string }>(
          `INSERT INTO notification_dispatches (outbox_id, recipient_user_id, channel, event_type, payload, delivery_status)
           VALUES ($1, $2, 'PUSH', $3, '{}'::jsonb, 'SENT') RETURNING id`,
          [oid, t.who.Poksis.userId, action],
        )).rows[0].id;
        expect(await inboxSvc.resolveDeliveryTarget(t.who.Poksis.userId, did)).toEqual({ kind: expectedKind });
      }
    });
  });

  describe('PLACE-46 privacy and permission review', () => {
    /** A new adult of this family with their own account, joined to nobody unless a parent is named. */
    const memberOf = async (name: string, parentName = 'Harka', born = '1980-01-01') => {
      await t.person(name, 'MALE', 'LIVING', born);
      await t.parent(parentName, name);
      return t.signIn(name);
    };
    const admin = async (name: string) => {
      const who = await memberOf(name);
      await t.db.query("UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1", [who.userId]);
      await syncFamilyAdminRoles(t.db, who.userId, t.family);
      return { ...who, token: await t.f.token(who.userId) };
    };
    /** A record a cousin may see and invite to. */
    const cousin = async (name: string, born = '1980-01-01') => {
      const personId = await t.person(name, 'MALE', 'LIVING', born);
      await t.parent('Narayan', name);
      return personId;
    };
    const unplacedGuest = async (inviter: Who, name: string) => {
      const invite = await t.must(inviter, 'post', '/distant-join/unplaced/invites', {});
      const guest = await adultAccount(name);
      const row = await t.must(guest, 'post', '/distant-join/unplaced/accept', { token: invite.token });
      return { guest, id: row.id as string };
    };
    const answer = (who: Who, id: string, decision = 'YES') =>
      t.call(who, 'post', `/distant-join/second-yes/${id}/answer`, { decision });
    const asked = async (inviter: Who, targetPersonId: string, name: string) => {
      const invite = await t.must(inviter, 'post', '/distant-join/invites', { targetPersonId });
      const newcomer = await adultAccount(name);
      await t.must(newcomer, 'post', '/distant-join/invites/accept', { token: invite.token });
      return { id: invite.id as string, newcomer };
    };

    it('does not let the admin who proposed a place give the second yes too', async () => {
      const proposer = await admin('Revproposer');
      const other = await admin('Revother');
      const host = await memberOf('Revhost');
      const { guest, id } = await unplacedGuest(host, 'RevGuest Fictional');
      const spot = await cousin('Revspot');
      const proposed = await t.must(proposer, 'post', `/distant-join/unplaced/${id}/place-existing`, { personId: spot });
      const own = await answer(proposer, proposed.distantJoinId);
      expect(own.body.errorCode).toBe('SECOND_YES_SELF_NOT_ALLOWED');
      expect((await answer(other, proposed.distantJoinId)).status).toBe(200);
      expect((await t.db.query('SELECT claimed_user_id FROM persons WHERE id = $1', [spot])).rows[0].claimed_user_id).toBe(guest.userId);
      expect((await t.db.query('SELECT status FROM unplaced_memberships WHERE id = $1', [id])).rows[0].status).toBe('PLACED');
    });

    it('keeps children out: as the one claimed, the one claiming and the one confirming', async () => {
      const host = await memberOf('Kidhost');
      const year = new Date().getUTCFullYear() - 10;
      const spot = await cousin('Kidparent');
      const invite = await t.must(host, 'post', '/distant-join/invites', { targetPersonId: spot });
      const child = await minorAccount('KidApplicant Fictional');
      expect((await t.call(child, 'post', '/distant-join/invites/accept', { token: invite.token })).body.errorCode).toBe('MINOR_NOT_ALLOWED');
      const ageless = await noAgeAccount();
      expect((await t.call(ageless, 'post', '/distant-join/invites/accept', { token: invite.token })).body.errorCode).toBe('ADULT_AGE_NOT_KNOWN');

      const later = await cousin('Kidspot');
      const early = await t.must(host, 'post', '/distant-join/invites', { targetPersonId: later });
      await t.db.query('UPDATE persons SET birth_date_ad = $2 WHERE id = $1', [later, `${year}-01-01`]);
      const grown = await adultAccount('KidGrown Fictional');
      expect((await t.call(grown, 'post', '/distant-join/invites/accept', { token: early.token })).body.errorCode).toBe('MINOR_NOT_ALLOWED');

      const newcomer = await adultAccount('KidTrue Fictional');
      await t.must(newcomer, 'post', '/distant-join/invites/accept', { token: invite.token });
      const son = await memberOf('Kidson', 'Kidparent');
      await t.db.query('UPDATE persons SET birth_date_ad = $2 WHERE id = $1', [son.personId, `${year}-01-01`]);
      expect((await answer(son, invite.id)).body.errorCode).toBe('SECOND_YES_NOT_ALLOWED');
    });

    it('gives a member who joined by a code a short time ago no invite and no second yes', async () => {
      const host = await memberOf('Trialhost');
      const spot = await cousin('Trialspot');
      const son = await memberOf('Trialson', 'Trialspot');
      const { id } = await asked(host, spot, 'TrialNewcomer Fictional');
      const claim = (await t.db.query<{ id: string }>(
        `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description, statement_of_truth)
         VALUES ($1, $2, 'APPROVED', 'invitation', 'made up', TRUE) RETURNING id`, [son.personId, son.userId],
      )).rows[0].id;
      await t.db.query(
        `INSERT INTO qr_join_codes(target_person_id,inviter_user_id,inviter_person_id,inviter_session_id,token_hash,status,matched_at,used_by,used_at,claim_id,expires_at)
         VALUES ($1,$2,$3,uuid_generate_v4(),md5(random()::text)||md5(random()::text),'USED',NOW(),$4,NOW(),$5,NOW()+INTERVAL '5 minutes')`,
        [son.personId, host.userId, host.personId, son.userId, claim],
      );
      expect((await answer(son, id)).body.errorCode).toBe('QR_TRIAL');
      expect((await t.call(son, 'post', '/distant-join/unplaced/invites', {})).body.errorCode).toBe('QR_TRIAL');
      expect((await t.call(son, 'post', '/distant-join/invites', { targetPersonId: await cousin('Trialfar') })).body.errorCode).toBe('QR_TRIAL');
    });

    it('ends an invitation and the chat with its sender when the sender leaves the family', async () => {
      const host = await memberOf('Gonehost');
      const boss = await admin('Goneboss');
      const spot = await cousin('Gonespot');
      const { id } = await asked(host, spot, 'GoneNewcomer Fictional');
      const waiting = await unplacedGuest(host, 'GoneGuest Fictional');
      await t.db.query(
        "UPDATE family_memberships SET status = 'ENDED', ended_at = NOW(), person_id = NULL, role = 'MEMBER' WHERE account_id = $1", [host.userId]);
      expect((await answer(boss, id)).body.errorCode).toBe('DISTANT_INVITE_UNAVAILABLE');
      expect((await t.call(host, 'get', `/distant-join/unplaced/${waiting.id}/chat`)).status).toBeGreaterThanOrEqual(403);
      expect((await t.call(host, 'post', `/distant-join/unplaced/${waiting.id}/chat`, { text: 'still me' })).status).toBeGreaterThanOrEqual(403);
    });

    it('tells the newcomer nothing more about the family, and keeps a home address to its setting', async () => {
      const host = await memberOf('Seehost');
      const boss = await admin('Seeboss');
      const spot = await cousin('Seespot');
      await t.db.query("UPDATE persons SET current_address = 'Madeup Lane', address_visibility = 'RELATIVES' WHERE id = $1", [spot]);
      const invite = await t.must(host, 'post', '/distant-join/invites', {
        targetPersonId: spot, relationPath: [{ name: 'Narayan Madeup', relation: 'PARENT', personId: t.p.Narayan, isInTree: true }],
      });
      const newcomer = await adultAccount('SeeNewcomer Fictional');
      // Let into the family already, but not yet given a place.
      await t.db.query('INSERT INTO family_memberships (account_id, family_id) VALUES ($1, $2)', [newcomer.userId, t.family]);
      await t.must(newcomer, 'post', '/distant-join/invites/accept', { token: invite.token });
      const theirs = await t.must(newcomer, 'get', `/distant-join/second-yes/${invite.id}`);
      expect(theirs).toMatchObject({ place: null, fatherNameEn: null, relationPath: [] });
      expect((await t.must(host, 'get', `/distant-join/second-yes/${invite.id}`)).place).toBeNull();
      expect((await t.must(boss, 'get', `/distant-join/second-yes/${invite.id}`)).place).toBe('Madeup Lane');
      await t.db.query("UPDATE persons SET address_visibility = 'PRIVATE' WHERE id = $1", [spot]);
      expect((await t.must(boss, 'get', `/distant-join/second-yes/${invite.id}`)).place).toBeNull();
    });

    it('adds a brother or sister under the parent, never as a child, and counts path requests like any other', async () => {
      const author = await memberOf('Sibauthor', 'Narayan');
      const steps = (name: string) => [
        { relation: 'SELF', personId: author.personId, isInTree: true },
        { name, relation: 'SIBLING', isInTree: false },
      ];
      const sent = await t.must(author, 'post', '/distant-join/paths/submit', { steps: steps('Sibnew Fictional') });
      const row = (await t.db.query('SELECT request_type, target_person_id FROM genealogy_change_requests WHERE id = $1', [sent.changeRequestIds[0]])).rows[0];
      expect(row).toEqual({ request_type: 'ADD_CHILD', target_person_id: t.p.Narayan });
      const again = await t.call(author, 'post', '/distant-join/paths/submit', { steps: steps('Sibnew Fictional') });
      expect(again.body.errorCode).toBe('ADDITION_ALREADY_WAITING');

      await t.person('Siborphan');
      const orphan = await t.signIn('Siborphan');
      const none = await t.call(orphan, 'post', '/distant-join/paths/submit', {
        steps: [{ relation: 'SELF', personId: orphan.personId, isInTree: true }, { name: 'Nobody Fictional', relation: 'SIBLING', isInTree: false }],
      });
      expect(none.body.errorCode).toBe('SIBLING_NEEDS_PARENT');

      const chain = (n: number) => ({ steps: [
        { relation: 'SELF', personId: orphan.personId, isInTree: true },
        ...Array.from({ length: 8 }, (_, i) => ({ name: `Chain${n}x${i} Fictional`, relation: 'CHILD', isInTree: false })),
      ] });
      await t.must(orphan, 'post', '/distant-join/paths/submit', chain(1));
      await t.must(orphan, 'post', '/distant-join/paths/submit', chain(2));
      const over = await t.call(orphan, 'post', '/distant-join/paths/submit', chain(3));
      expect(over.body.errorCode).toBe('TOO_MANY_OPEN_ADDITIONS');
    });

    it('keeps the reason for ending out of the audit record', async () => {
      const host = await memberOf('Auditend');
      const boss = await admin('Auditboss');
      const { id } = await unplacedGuest(host, 'AuditGuest Fictional');
      await t.must(boss, 'post', `/distant-join/unplaced/${id}/end`, { reason: 'Private words' });
      const rows = (await t.db.query("SELECT new_value::text AS v FROM audit_outbox WHERE action = 'UNPLACED_ENDED' AND entity_id = $1", [id])).rows;
      expect(rows).toHaveLength(1);
      expect(rows[0].v).not.toContain('Private words');
    });
  });

  describe('PLACE-46 completion points (block/report, separate threads, limits, single admin)', () => {
    const memberOf = async (name: string, parentName = 'Harka', born = '1980-01-01') => {
      await t.person(name, 'MALE', 'LIVING', born);
      await t.parent(parentName, name);
      return t.signIn(name);
    };
    const admin = async (name: string) => {
      const who = await memberOf(name);
      await t.db.query("UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1", [who.userId]);
      await syncFamilyAdminRoles(t.db, who.userId, t.family);
      return { ...who, token: await t.f.token(who.userId) };
    };
    const unplacedGuest = async (inviter: Who, name: string, kind: 'NEEDS_PLACE' | 'MIT_FRIEND' = 'NEEDS_PLACE') => {
      const invite = await t.must(inviter, 'post', '/distant-join/unplaced/invites', { kind });
      const guest = await adultAccount(name);
      const row = await t.must(guest, 'post', '/distant-join/unplaced/accept', { token: invite.token });
      return { guest, id: row.id as string };
    };

    it('supports block, unblock, and message reporting on distant-join chat while keeping normal chat closed', async () => {
      const host = await memberOf('BlkrepHost');
      const moderator = await admin('BlkrepMod');
      const { guest, id } = await unplacedGuest(host, 'BlkrepGuest Fictional');

      // Normal chat endpoints stay closed to the unplaced account.
      expect((await t.call(guest, 'get', '/chat/blocks')).status).toBe(403);
      expect((await t.call(guest, 'post', '/chat/blocks', { userId: host.userId })).status).toBe(403);

      // Family wall keeps raw foreign user UUIDs blocked on unplaced accounts; opaque threadKey selects safely.
      expect((await t.call(guest, 'post', '/distant-join/unplaced/me/chat', {
        text: 'Blocked raw UUID',
        withUserId: host.userId,
      })).status).toBe(404);

      // Both write messages, then inviter reports the unplaced person's message.
      const guestMsg = await t.must(guest, 'post', '/distant-join/unplaced/me/chat', {
        text: 'Fictional troubling message',
        withUserId: 'inviter',
      });
      const hostMsg = await t.must(host, 'post', `/distant-join/unplaced/${id}/chat`, {
        text: 'Fictional reply message',
      });

      const report = await t.must(host, 'post', `/distant-join/unplaced/${id}/chat/messages/${guestMsg.id}/report`, {
        reason: 'Needs moderator check',
      });
      expect(report.status).toBe('OPEN');
      expect(report.alreadyReported).toBe(false);

      // Moderator sees the report with the reported message text.
      const modReports = await t.must(moderator, 'get', '/chat/reports');
      const found = modReports.find((r: { id: string }) => r.id === report.id);
      expect(found).toBeDefined();
      expect(found.content).toBe('Fictional troubling message');
      expect(found.reason).toBe('Needs moderator check');

      // Unplaced person can also report the inviter's message via distant-join.
      const guestReport = await t.must(guest, 'post', `/distant-join/unplaced/me/chat/messages/${hostMsg.id}/report`, {
        reason: 'Unwelcome words',
        withUserId: 'inviter',
      });
      expect(guestReport.status).toBe('OPEN');
      expect((await t.must(moderator, 'get', '/chat/reports')).some((r: { id: string }) => r.id === guestReport.id)).toBe(true);

      // Block from unplaced side writes to chat_blocks and stops writing both ways.
      await t.must(guest, 'post', '/distant-join/unplaced/me/chat/block', { withUserId: 'inviter' });
      const blockRows = (await t.db.query(
        'SELECT blocker_id, blocked_id FROM chat_blocks WHERE blocker_id = $1 AND blocked_id = $2',
        [guest.userId, host.userId],
      )).rows;
      expect(blockRows).toHaveLength(1);

      const guestSend = await t.call(guest, 'post', '/distant-join/unplaced/me/chat', { text: 'no', withUserId: 'inviter' });
      expect(guestSend.status).toBe(403);
      expect(guestSend.body.errorCode).toBe('CHAT_BLOCKED');
      const hostSend = await t.call(host, 'post', `/distant-join/unplaced/${id}/chat`, { text: 'no' });
      expect(hostSend.status).toBe(403);
      expect(hostSend.body.errorCode).toBe('CHAT_BLOCKED');

      // Both sides see blocked neutrally; only the blocker sees blockedByMe = true.
      const guestView = await t.must(guest, 'get', '/distant-join/unplaced/me/chat?with=inviter');
      expect(guestView.blocked).toBe(true);
      expect(guestView.blockedByMe).toBe(true);
      expect(guestView.canWrite).toBe(false);
      const hostView = await t.must(host, 'get', `/distant-join/unplaced/${id}/chat`);
      expect(hostView.blocked).toBe(true);
      expect(hostView.blockedByMe).toBe(false);
      expect(hostView.canWrite).toBe(false);

      // Blocked side cannot undo the other side's block.
      await t.must(host, 'post', `/distant-join/unplaced/${id}/chat/unblock`, {});
      expect((await t.call(host, 'post', `/distant-join/unplaced/${id}/chat`, { text: 'still blocked' })).status).toBe(403);

      // Blocker undoes their own block; writing works again.
      await t.must(guest, 'post', '/distant-join/unplaced/me/chat/unblock', { withUserId: 'inviter' });
      expect((await t.call(guest, 'post', '/distant-join/unplaced/me/chat', { text: 'back again', withUserId: 'inviter' })).status).toBe(200);
      expect((await t.call(host, 'post', `/distant-join/unplaced/${id}/chat`, { text: 'hello again' })).status).toBe(200);
    });

    it('hides reported unplaced-chat messages from moderators who cannot see the inviter private branch', async () => {
      const outsideMod = await admin('OutmodPrv');
      const insiderBase = await memberOf('InmodPrv', 'Dambar');
      await t.db.query("UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1", [insiderBase.userId]);
      await syncFamilyAdminRoles(t.db, insiderBase.userId, t.family);
      const insiderMod: Who = { ...insiderBase, token: await t.f.token(insiderBase.userId) };
      await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '25 hours' WHERE id = $1", [dharan]);
      await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
      try {
        const { guest, id } = await unplacedGuest(t.who.Prvadmin, 'PrvRepGuest Fictional');
        const msg = await t.must(guest, 'post', '/distant-join/unplaced/me/chat', {
          text: 'Private branch report test',
          withUserId: 'inviter',
        });
        const rep = await t.must(t.who.Prvadmin, 'post', `/distant-join/unplaced/${id}/chat/messages/${msg.id}/report`, {
          reason: 'Private branch check',
        });

        // Outside moderator does NOT see the report and gets 404 resolving it.
        const outList = await t.must(outsideMod, 'get', '/chat/reports');
        expect(outList.some((r: { id: string }) => r.id === rep.id)).toBe(false);
        expect((await t.call(outsideMod, 'post', `/chat/reports/${rep.id}/resolve`, {
          decision: 'DISMISSED',
          note: 'Cannot see',
        })).status).toBe(404);

        // Moderator who IS in the private branch sees and can resolve it.
        const inList = await t.must(insiderMod, 'get', '/chat/reports');
        expect(inList.some((r: { id: string }) => r.id === rep.id)).toBe(true);
        expect((await t.call(insiderMod, 'post', `/chat/reports/${rep.id}/resolve`, {
          decision: 'DISMISSED',
          note: 'Reviewed inside branch',
        })).status).toBe(201);
      } finally {
        await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '25 hours' WHERE id = $1", [dharan]);
        await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: false });
      }
    });

    it('keeps inviter and family admin messages in separate threads and restricts admin chat to waiting status', async () => {
      const host = await memberOf('SepHost');
      const famAdmin = await admin('SepAdmin');
      const { guest, id } = await unplacedGuest(host, 'SepGuest Fictional', 'NEEDS_PLACE');

      await t.must(host, 'post', `/distant-join/unplaced/${id}/chat`, { text: 'Hello from inviter' });
      await t.must(famAdmin, 'post', `/distant-join/unplaced/${id}/chat`, { text: 'Hello from family admin' });

      const listed = await t.must(guest, 'get', '/distant-join/unplaced/me/chats');
      expect(listed.threads).toHaveLength(2);
      const invThread = listed.threads.find((th: { otherUserId: string }) => th.otherUserId === host.userId);
      const admThread = listed.threads.find((th: { otherUserId: string }) => th.otherUserId === famAdmin.userId);
      expect(invThread.role).toBe('INVITER');
      expect(invThread.lastMessageText).toBe('Hello from inviter');
      expect(admThread.role).toBe('FAMILY_ADMIN');
      expect(admThread.lastMessageText).toBe('Hello from family admin');
      expect(invThread.conversationId).not.toBe(admThread.conversationId);

      // Separate conversations return only their own messages.
      const invDetail = await t.must(guest, 'get', `/distant-join/unplaced/me/chat?with=${invThread.threadKey}`);
      expect(invDetail.otherRole).toBe('INVITER');
      expect(invDetail.messages.map((m: { text: string }) => m.text)).toEqual(['Hello from inviter']);

      const admDetail = await t.must(guest, 'get', `/distant-join/unplaced/me/chat?with=${admThread.threadKey}`);
      expect(admDetail.otherRole).toBe('FAMILY_ADMIN');
      expect(admDetail.messages.map((m: { text: string }) => m.text)).toEqual(['Hello from family admin']);

      // Guest replies only to the admin thread.
      await t.must(guest, 'post', '/distant-join/unplaced/me/chat', {
        text: 'Reply to admin',
        withUserId: admThread.threadKey,
      });
      const admView = await t.must(famAdmin, 'get', `/distant-join/unplaced/${id}/chat`);
      expect(admView.messages.map((m: { text: string }) => m.text)).toEqual(['Hello from family admin', 'Reply to admin']);

      // Mark as MIT_FRIEND: admin can no longer message, inviter still can.
      await t.must(famAdmin, 'post', `/distant-join/unplaced/${id}/mark-mit`, { mitOrFriend: true });
      const blockedAdmin = await t.call(famAdmin, 'post', `/distant-join/unplaced/${id}/chat`, { text: 'Too late' });
      expect(blockedAdmin.status).toBe(403);
      expect(blockedAdmin.body.errorCode).toBe('ADMIN_CHAT_WAITING_ONLY');
      expect((await t.call(host, 'post', `/distant-join/unplaced/${id}/chat`, { text: 'Still friends' })).status).toBe(200);
    });

    it('counts open invites plus active people for NEEDS_PLACE (5) and MIT_FRIEND (10)', async () => {
      const host = await memberOf('LimitHost');

      // NEEDS_PLACE: 3 waiting + 2 open = 5.
      for (let i = 0; i < 3; i++) {
        await unplacedGuest(host, `WaiterLim${i} Fictional`, 'NEEDS_PLACE');
      }
      await t.must(host, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const fifth = await t.must(host, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });

      const overNeeds = await t.call(host, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      expect(overNeeds.status).toBe(409);
      expect(overNeeds.body.errorCode).toBe('UNPLACED_LIMIT_REACHED');

      // The 5th open invite can still be accepted!
      const fifthGuest = await adultAccount('WaiterFifth Fictional');
      expect((await t.call(fifthGuest, 'post', '/distant-join/unplaced/accept', { token: fifth.token })).status).toBe(200);

      // MIT_FRIEND has its own cap of 10 active friends + open invites.
      for (let i = 0; i < 2; i++) {
        await unplacedGuest(host, `MitLim${i} Fictional`, 'MIT_FRIEND');
      }
      for (let i = 0; i < 8; i++) {
        await t.must(host, 'post', '/distant-join/unplaced/invites', { kind: 'MIT_FRIEND' });
      }
      const overMit = await t.call(host, 'post', '/distant-join/unplaced/invites', { kind: 'MIT_FRIEND' });
      expect(overMit.status).toBe(409);
      expect(overMit.body.errorCode).toBe('MIT_FRIEND_LIMIT_REACHED');
    });

    it('lets a single admin place alone when nobody else could give the second yes', async () => {
      const soloFam = (await t.db.query<{ id: string }>(
        `INSERT INTO families (name_nepali, name_english, status) VALUES ('एक्लो परिवार', 'Solo Admin Family', 'ACTIVE') RETURNING id`,
      )).rows[0].id;
      const soloBranch = (await t.db.query<{ id: string }>(
        `INSERT INTO branches (code, name_nepali, name_english, family_id) VALUES ($1, 'एक्लो शाखा', 'Solo branch', $2) RETURNING id`,
        [`B-SOLO-${randomUUID().slice(0, 8)}`, soloFam],
      )).rows[0].id;
      const soloOwnerPerson = (await t.db.query<{ id: string }>(
        `INSERT INTO persons (gender, living_status, family_id, branch_id, birth_date_ad, profile_visibility)
         VALUES ('MALE', 'LIVING', $1, $2, '1980-01-01', 'VERIFIED_COMMUNITY') RETURNING id`,
        [soloFam, soloBranch],
      )).rows[0].id;
      const soloTarget = (await t.db.query<{ id: string }>(
        `INSERT INTO persons (gender, living_status, family_id, branch_id, birth_date_ad, profile_visibility)
         VALUES ('FEMALE', 'LIVING', $1, $2, '1985-01-01', 'VERIFIED_COMMUNITY') RETURNING id`,
        [soloFam, soloBranch],
      )).rows[0].id;
      const soloOwnerId = await t.f.account({}, Role.VERIFIED_MEMBER);
      await t.db.query('UPDATE user_accounts SET person_id = $2 WHERE id = $1', [soloOwnerId, soloOwnerPerson]);
      await t.db.query('UPDATE persons SET is_claimed = TRUE, claimed_user_id = $2 WHERE id = $1', [soloOwnerPerson, soloOwnerId]);
      await t.db.query(
        `INSERT INTO family_memberships (family_id, account_id, person_id, role, status) VALUES ($1, $2, $3, 'OWNER', 'ACTIVE')`,
        [soloFam, soloOwnerId, soloOwnerPerson],
      );
      await syncFamilyAdminRoles(t.db, soloOwnerId, soloFam);
      const soloOwner: Who = { userId: soloOwnerId, personId: soloOwnerPerson, token: await t.f.token(soloOwnerId) };

      const inv = await t.must(soloOwner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const guest = await adultAccount('SoloWaiter Fictional');
      const unplaced = await t.must(guest, 'post', '/distant-join/unplaced/accept', { token: inv.token });

      const attempt = await t.call(soloOwner, 'post', `/distant-join/unplaced/${unplaced.id}/place-existing`, { personId: soloTarget });
      expect(attempt.status).toBe(200);
      expect(attempt.body.status).toBe('JOINED');
    });
  });
});
