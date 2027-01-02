import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { startMembership, syncFamilyAdminRoles } from '../src/database/repositories/families';
import { BirthdayService } from '../src/modules/calendar/birthday.service';
import { nptDateString, nptInstant, shiftCalendarDate } from '../src/modules/calendar/calendar-notification-time';
import { ShraddhaService } from '../src/modules/calendar/shraddha.service';
import { FamilyCirclesService, KinshipReadPort } from '../src/modules/genealogy';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { NotificationFollowsService } from '../src/modules/notifications/notification-follows.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { PushDeliveryService } from '../src/modules/notifications/push-delivery.service';
import { APP_CONFIG, AppConfig, loadAppConfig } from '../src/platform/config/app-config';
import { branchFamily, type BranchFamily } from './helpers/branch-family';

/**
 * NOTICE-112: what is sent in the background obeys the same walls as what is asked for, at the moment it is sent.
 * Each rule is changed between making and sending, and between a failed sending and its retry. Names are made up.
 */
const ENV = {
  FAMILY_CODE_JOIN_ENABLED: 'true', ACCESS_INVITE_HASH_KEY: 'fictional-local-code-key-for-tests-only',
  SHRADDHA_REMINDERS_ENABLED: 'true', BIRTHDAY_NOTIFICATIONS_ENABLED: 'true', ALLOW_SIMULATED_NOTIFICATIONS: 'true',
};

describe('NOTICE-112 background notices keep the walls', () => {
  const saved = Object.fromEntries(Object.keys(ENV).map((key) => [key, process.env[key]]));
  let t: BranchFamily;
  let dispatcher: NotificationDispatcherService, inbox: NotificationInboxService, audit: AuditOutboxRepository;
  let circles: FamilyCirclesService, push: PushDeliveryService, birthdays: BirthdayService, shraddha: ShraddhaService;
  let dharan: string;
  const today = nptDateString(new Date());
  const clock = () => nptInstant(today, 9, 0);
  const who = (name: string) => t.who[name].userId;
  const names = (ids: string[]) => ids.map((id) => Object.keys(t.who).find((n) => who(n) === id) ?? id).sort();
  const q = (sql: string, params?: unknown[]) => t.db.query(sql, params);
  const row = async (outboxId: string) => (await q('SELECT * FROM audit_outbox WHERE id=$1', [outboxId])).rows[0];

  const wall = (on: boolean) => q('UPDATE family_branches SET is_private=$2 WHERE id=$1', [dharan, on]);
  const prefs = (userId: string) => q(`INSERT INTO notification_preferences(user_id,push_enabled,sms_enabled,email_enabled)
    VALUES($1,TRUE,FALSE,FALSE) ON CONFLICT (user_id) DO UPDATE SET push_enabled=TRUE,sms_enabled=FALSE,email_enabled=FALSE`, [userId]);
  const clear = async () => {
    for (const table of ['notification_inbox', 'notification_dispatches']) await q(`DELETE FROM ${table}`);
    await wall(false);
  };

  /** Who the push of this notice reached. */
  const reached = async (outboxId: string) => names((await q(
    "SELECT recipient_user_id AS id FROM notification_dispatches WHERE outbox_id=$1 AND channel='PUSH' AND delivery_status IN ('SIMULATED','SENT')",
    [outboxId])).rows.map((r) => r.id));
  const send = async (outboxId: string) => { await dispatcher.processRecord(await row(outboxId)); return reached(outboxId); };
  /** The first sending fails, the change happens, the worker tries again. */
  const retried = async (outboxId: string, change: () => Promise<unknown>) => {
    delete process.env.ALLOW_SIMULATED_NOTIFICATIONS;
    await dispatcher.processRecord(await row(outboxId));
    process.env.ALLOW_SIMULATED_NOTIFICATIONS = 'true';
    await change();
    await q("UPDATE notification_dispatches SET next_retry_at=NULL WHERE delivery_status='FAILED'");
    await dispatcher.retryFailedDispatches();
    return reached(outboxId);
  };
  /** The change happens between the provider's planning and the send to one device. */
  const atTheDevice = async (outboxId: string, change: () => Promise<unknown>) => {
    process.env.PUSH_PROVIDER = 'fcm';
    let changed: Promise<unknown> | undefined;
    const spy = jest.spyOn(push, 'send').mockImplementation(async (_user, _dispatch, authorize) => {
      await (changed ??= change());
      return { status: (await authorize()) ? 'ACCEPTED' : 'SKIPPED', provider: 'FCM' } as never;
    });
    try { await dispatcher.processRecord(await row(outboxId)); } finally { spy.mockRestore(); delete process.env.PUSH_PROVIDER; }
    return reached(outboxId);
  };
  const listed = async (name: string, outboxId: string) => {
    const page = await inbox.list(who(name), '50');
    const ids = new Set((await q('SELECT id FROM notification_inbox WHERE outbox_id=$1 AND recipient_user_id=$2', [outboxId, who(name)])).rows.map((r) => r.id));
    return { page, item: page.items.find((i) => ids.has(i.id)), id: [...ids][0] as string | undefined };
  };

  beforeAll(async () => {
    Object.assign(process.env, ENV);
    t = await branchFamily('notice_walls');
    ({ dharan } = await t.branches());
    await q('UPDATE family_branches SET is_private=FALSE WHERE id=$1', [dharan]);
    for (const name of Object.keys(t.who)) await prefs(who(name));
    const get = <T>(type: Function & { prototype: T }) => t.f.moduleRef.get<T>(type as never, { strict: false });
    inbox = get(NotificationInboxService); audit = get(AuditOutboxRepository); circles = get(FamilyCirclesService); push = get(PushDeliveryService);
    const config = loadAppConfig(process.env);
    // The running server's own worker has what the walls are asked with; without it a notice about a person is held.
    expect((get(NotificationDispatcherService) as unknown as { circles?: unknown }).circles).toBe(circles);
    dispatcher = new NotificationDispatcherService(t.db, undefined, inbox, get(NotificationFollowsService), undefined, push,
      undefined, undefined, config, clock, circles);
    birthdays = new BirthdayService(t.db, audit, get(KinshipReadPort), circles, config, clock);
    shraddha = new ShraddhaService(t.db, audit, circles, clock);
  }, 300000);

  afterAll(async () => {
    await t?.close();
    for (const [key, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
  });

  /** One change to one receiver (or to all), with how to take it back. */
  const changes: Array<{ name: string; loses: string[]; make: () => Promise<unknown>; undo: () => Promise<unknown> }> = [];
  let had: { person_id: string; role: string };
  const leaves = (name: string) => ({
    make: async () => {
      had = (await q('SELECT person_id,role FROM family_memberships WHERE account_id=$1 AND family_id=$2', [who(name), t.family])).rows[0];
      await q("UPDATE family_memberships SET status='ENDED', ended_at=NOW(), person_id=NULL, role='MEMBER' WHERE account_id=$1 AND family_id=$2", [who(name), t.family]);
      await q('UPDATE user_accounts SET person_id=NULL WHERE id=$1', [who(name)]);
      await q('DELETE FROM user_roles r USING branches b WHERE r.user_id=$1 AND r.branch_id=b.id AND b.family_id=$2', [who(name), t.family]);
    },
    undo: async () => {
      await q("UPDATE family_memberships SET status='ACTIVE', ended_at=NULL, person_id=$3, role=$4 WHERE account_id=$1 AND family_id=$2", [who(name), t.family, had.person_id, had.role]);
      await q('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [who(name), t.who[name].personId]);
      await q("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'VERIFIED_MEMBER',$2)", [who(name), t.branch]);
    },
  });
  const flag = (name: string, column: string, on: string, off: string) => ({
    make: () => q(`UPDATE user_accounts SET ${column}=${on} WHERE id=$1`, [who(name)]),
    undo: () => q(`UPDATE user_accounts SET ${column}=${off} WHERE id=$1`, [who(name)]),
  });

  describe('F1 birthdays', () => {
    let subject: string;
    const everybody = ['Pokowner', 'Poksis', 'Prvadmin', 'Prvcousin'];
    const emit = async () => {
      await q('DELETE FROM birthday_occurrences');
      await birthdays.materializeToday(clock());
      await birthdays.emitDue(clock());
      const made = (await q('SELECT * FROM birthday_occurrences WHERE person_id=$1', [subject])).rows[0];
      return made.outbox_id as string;
    };
    const roster = async (outboxId: string) => names((await q('SELECT user_id AS id FROM birthday_notification_recipients WHERE outbox_id=$1', [outboxId])).rows.map((r) => r.id));
    const among = (got: string[]) => got.filter((n) => everybody.includes(n));

    beforeAll(async () => {
      subject = t.p.Prvuncle;
      const theirs = await t.f.account(null, Role.REGISTERED_USER);
      await q('UPDATE persons SET birth_date_ad=$2, dob_visibility=$3 WHERE id=$1', [subject, `1970-${today.slice(5)}`, 'VERIFIED_COMMUNITY']);
      // They follow the person, which is how a birthday of a family that is not the first one reaches them.
      for (const name of everybody) {
        await q("INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::text,$2::uuid)", [who(name), subject]);
      }
      const person = (column: string, value: string, back: string) => ({
        make: () => q(`UPDATE persons SET ${column}=${value} WHERE id=$1`, [subject]),
        undo: () => q(`UPDATE persons SET ${column}=${back} WHERE id=$1`, [subject]),
      });
      changes.push(
        { name: 'the branch is made private', loses: ['Pokowner', 'Poksis'], make: () => wall(true), undo: () => wall(false) },
        { name: 'a receiver is now of another family only', loses: ['Pokowner'], ...leaves('Pokowner') },
        { name: 'a receiver is suspended', loses: ['Poksis'], ...flag('Poksis', 'is_suspended', 'TRUE', 'FALSE') },
        { name: 'a receiver deleted the account', loses: ['Poksis'], ...flag('Poksis', 'deleted_at', 'NOW()', 'NULL') },
        // The person has an account of their own by now, and it and one receiver block each other.
        { name: 'a receiver and the person block each other', loses: ['Prvcousin'],
          make: async () => {
            await q('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [theirs, subject]);
            await q('UPDATE persons SET claimed_user_id=$2, is_claimed=TRUE WHERE id=$1', [subject, theirs]);
            await q('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [who('Prvcousin'), theirs]);
          },
          undo: async () => {
            await q('DELETE FROM chat_blocks');
            await q('UPDATE persons SET claimed_user_id=NULL, is_claimed=FALSE WHERE id=$1', [subject]);
            await q('UPDATE user_accounts SET person_id=NULL WHERE id=$1', [theirs]);
          } },
        { name: 'the person is now protected as a minor', loses: ['Pokowner', 'Poksis', 'Prvadmin'], ...person('is_minor_protected', 'TRUE', 'FALSE') },
        { name: 'the date of birth is now for close family', loses: ['Pokowner', 'Poksis', 'Prvadmin'], ...person('dob_visibility', "'IMMEDIATE_FAMILY'", "'VERIFIED_COMMUNITY'") },
      );
    });

    it('is not made for somebody a private branch hides the person from', async () => {
      await clear();
      await wall(true);
      const made = among(await roster(await emit()));
      expect(made).toEqual(['Prvadmin', 'Prvcousin']);
    });

    it('a retry claims one message at a time, whichever way the database answers the claim', async () => {
      await clear();
      const outboxId = await emit();
      await q("UPDATE pg_class SET reltuples=1, relpages=1 WHERE oid='notification_dispatches'::regclass");
      const query = t.db.query.bind(t.db);
      // In a table believed to be nearly empty the old claim, "id IN (SELECT ... LIMIT 1 FOR UPDATE SKIP LOCKED)", took every waiting message.
      let claims = 0;
      const spy = jest.spyOn(t.db, 'query').mockImplementation(((sql: string, params?: unknown[]) => {
        if (!/^\s*UPDATE notification_dispatches\s+SET worker_id/.test(sql)) return query(sql, params);
        claims++;
        return t.db.transaction(async (tx) => {
          for (const way of ['indexscan', 'bitmapscan', 'hashjoin', 'mergejoin', 'material']) await tx.query(`SET LOCAL enable_${way}=off`);
          return tx.query(sql, params);
        });
      }) as never);
      try { expect(among(await retried(outboxId, async () => undefined))).toEqual(everybody); } finally { spy.mockRestore(); }
      expect(claims).toBeGreaterThan(everybody.length);
      expect((await q("SELECT 1 FROM notification_dispatches WHERE delivery_status='PROCESSING'")).rows).toEqual([]);
    });

    it('asks again at the first sending, at a retry and at the device', async () => {
      for (const change of changes) {
        await clear();
        const first = await emit();
        expect(among(await roster(first))).toEqual(everybody);
        const expected = everybody.filter((n) => !change.loses.includes(n));
        await change.make();
        expect([change.name, 'first', among(await send(first))]).toEqual([change.name, 'first', expected]);
        await change.undo();

        await clear();
        expect([change.name, 'retry', among(await retried(await emit(), change.make))]).toEqual([change.name, 'retry', expected]);
        await change.undo();

        await clear();
        expect([change.name, 'device', among(await atTheDevice(await emit(), change.make))]).toEqual([change.name, 'device', expected]);
        await change.undo();
      }
    }, 240000);

    it('leaves the list, the count and marking as read once the person is hidden', async () => {
      for (const change of changes.filter((c) => ['branch', 'another family', 'minor', 'date of birth'].some((w) => c.name.includes(w)))) {
        await clear();
        const notice = await emit();
        await send(notice);
        const before = await listed('Pokowner', notice);
        expect([before.item?.category, (before.item as { personId?: string }).personId]).toEqual(['BIRTHDAY', subject]);
        await change.make();
        const after = await listed('Pokowner', notice);
        expect([change.name, after.item, after.page.unreadCount]).toEqual([change.name, undefined, before.page.unreadCount - 1]);
        expect(JSON.stringify(after.page)).not.toContain(subject);
        await expect(inbox.markRead(who('Pokowner'), after.id!)).rejects.toMatchObject({ status: 404 });
        expect((await inbox.markAllRead(who('Pokowner'))).updated).toBe(0);
        expect((await listed('Prvcousin', notice)).item?.category).toBe('BIRTHDAY');
        await change.undo();
        expect((await listed('Pokowner', notice)).item?.category).toBe('BIRTHDAY');
      }
    }, 120000);
  });

  describe('F4 remembrance days', () => {
    beforeAll(() => q('DELETE FROM notification_follows'));
    let late: string;
    const everybody = ['Pokowner', 'Poksis', 'Prvadmin', 'Prvcousin'];
    const among = (got: string[]) => got.filter((n) => everybody.includes(n));
    const emit = async () => {
      for (const table of ['shraddha_reminders', 'shraddha_notice_recipients']) await q(`DELETE FROM ${table}`);
      const before = (await q("SELECT id FROM audit_outbox WHERE action='REMEMBRANCE_WEEK'")).rows.map((r) => r.id);
      await shraddha.sendReminders(clock());
      return (await q("SELECT id FROM audit_outbox WHERE action='REMEMBRANCE_WEEK' AND NOT id=ANY($1::uuid[])", [before])).rows[0].id as string;
    };
    const roster = async (outboxId: string) => names((await q('SELECT user_id AS id FROM shraddha_notice_recipients WHERE outbox_id=$1', [outboxId])).rows.map((r) => r.id));
    const ask = async (name: string) => {
      await q('DELETE FROM shraddha_notice_recipients');
      await t.db.transaction((client) => (shraddha as unknown as { notify: (...a: unknown[]) => Promise<void> })
        .notify(client, 'ASK', '2090', late, null, [who(name)]));
      return (await q("SELECT id FROM audit_outbox WHERE action='REMEMBRANCE_ASK' ORDER BY created_at DESC LIMIT 1")).rows[0].id as string;
    };

    beforeAll(async () => {
      late = await t.person('Prvlate', 'MALE', 'DECEASED', '1950-01-01');
      await t.parent('Dambar', 'Prvlate');
      await q('INSERT INTO shraddha_people(person_id,remember,updated_by) VALUES($1,TRUE,$2)', [late, who('Prvadmin')]);
      await q(`INSERT INTO shraddha_days(person_id,year_bs,calendar,date_ad,date_bs,audience,entered_by)
        VALUES($1,2090,'AD',$2,NULL,'RELATIVES',$3)`, [late, shiftCalendarDate(today, 7), who('Prvadmin')]);
    });

    it('is not made for somebody a private branch hides the person from', async () => {
      await clear();
      await wall(true);
      expect(among(await roster(await emit()))).toEqual(['Prvadmin', 'Prvcousin']);
    });

    it('asks again at the first sending, at a retry and at the device', async () => {
      const day = (audience: string) => q('UPDATE shraddha_days SET audience=$2 WHERE person_id=$1', [late, audience]);
      const rows = [
        { name: 'the branch is made private', loses: ['Pokowner', 'Poksis'], make: () => wall(true), undo: () => wall(false) },
        { name: 'a receiver is now of another family only', loses: ['Pokowner'], ...leaves('Pokowner') },
        { name: 'a receiver is suspended', loses: ['Poksis'], ...flag('Poksis', 'is_suspended', 'TRUE', 'FALSE') },
        { name: 'a receiver deleted the account', loses: ['Poksis'], ...flag('Poksis', 'deleted_at', 'NOW()', 'NULL') },
        { name: 'the day is now for close family', loses: ['Pokowner', 'Poksis', 'Prvcousin'], make: () => day('CLOSE'), undo: () => day('RELATIVES') },
      ];
      for (const change of rows) {
        const expected = everybody.filter((n) => !change.loses.includes(n));
        await clear();
        const first = await emit();
        expect(among(await roster(first))).toEqual(everybody);
        await change.make();
        expect([change.name, 'first', among(await send(first))]).toEqual([change.name, 'first', expected]);
        await change.undo();

        await clear();
        expect([change.name, 'retry', among(await retried(await emit(), change.make))]).toEqual([change.name, 'retry', expected]);
        await change.undo();

        await clear();
        expect([change.name, 'device', among(await atTheDevice(await emit(), change.make))]).toEqual([change.name, 'device', expected]);
        await change.undo();
      }
    }, 240000);

    it('no longer lists, counts or points at the person once hidden or once the reader is a minor', async () => {
      const minor = (born: string) => q(`UPDATE persons SET birth_date_ad=$2 WHERE id=$1`, [t.who.Pokowner.personId, born]);
      for (const change of [
        { name: 'private branch', make: () => wall(true), undo: () => wall(false) },
        { name: 'minor reader', make: () => minor(shiftCalendarDate(today, -3000)), undo: () => minor('1980-01-01') },
      ]) {
        await clear();
        await q("UPDATE persons SET living_status='DECEASED' WHERE id=$1", [late]);
        // The person asked for next year's day is a cousin by close circle: a brother of the late one here.
        const asked = change.name === 'private branch' ? 'Pokowner' : 'Prvadmin';
        const own = change.name === 'private branch' ? change
          : { ...change, make: () => q('UPDATE persons SET birth_date_ad=$2 WHERE id=$1', [t.who.Prvadmin.personId, shiftCalendarDate(today, -3000)]),
            undo: () => q("UPDATE persons SET birth_date_ad='1980-01-01' WHERE id=$1", [t.who.Prvadmin.personId]) };
        if (asked === 'Pokowner') {
          const notice = await emit();
          await send(notice);
          const before = await listed('Pokowner', notice);
          expect((before.item as { personId?: string }).personId).toBe(late);
          const dispatch = (await q('SELECT id FROM notification_dispatches WHERE outbox_id=$1 AND recipient_user_id=$2', [notice, who('Pokowner')])).rows[0].id;
          expect(await inbox.resolveDeliveryTarget(who('Pokowner'), dispatch)).toEqual({ kind: 'remembrance', id: late });
          await own.make();
          const after = await listed('Pokowner', notice);
          expect([after.item, after.page.unreadCount]).toEqual([undefined, before.page.unreadCount - 1]);
          expect(JSON.stringify(after.page)).not.toContain(late);
          expect(await inbox.resolveDeliveryTarget(who('Pokowner'), dispatch)).toEqual({ kind: 'inbox' });
        } else {
          await q('DELETE FROM shraddha_days');
          const notice = await ask('Prvadmin');
          expect(await send(notice)).toEqual(['Prvadmin']);
          expect((await listed('Prvadmin', notice)).item).toBeDefined();
          await own.make();
          expect((await listed('Prvadmin', notice)).item).toBeUndefined();
          await clear();
          expect(await send(await ask('Prvadmin'))).toEqual([]);
        }
        await own.undo();
      }
    }, 120000);
  });

  describe('F2 reminders, and other walls on a later sending', () => {
    /** Sends a made notice afresh: a new outbox line each time. */
    const notice = async (action: string, entityType: string, entityId: string, actor: string | null, recipients: string[]) =>
      (await audit.recordAuditIntent({ action, entityType, entityId, actorId: actor ? who(actor) : undefined, actorRole: 'MEMBER',
        newValue: { recipientIds: recipients.map(who) } })).id as string;

    it('a queued reminder is not sent after a block, an answer or the end of the request', async () => {
      const request = (await q(`INSERT INTO link_requests(parent_person_id,parent_account_id,child_account_id,proposer_account_id,proposer_relation,expires_at)
        VALUES($1,$2,$3,$3,'PARENT_OF_ME',NOW()+INTERVAL '5 days') RETURNING id`, [t.who.Pokowner.personId, who('Pokowner'), who('Maina')])).rows[0].id as string;
      const remind = () => notice('LINK_REQUEST_REMINDER', 'LINK_REQUEST', request, 'Maina', ['Pokowner']);
      const block = (a: string, b: string) => () => q('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [who(a), who(b)]);
      const set = (sql: string) => () => q(`UPDATE link_requests SET ${sql} WHERE id=$1`, [request]);
      await clear();
      expect(await retried(await remind(), async () => undefined)).toEqual(['Pokowner']);
      for (const [name, make, undo] of [
        ['blocked by the relative', block('Pokowner', 'Maina'), () => q('DELETE FROM chat_blocks')],
        ['blocked by the asker', block('Maina', 'Pokowner'), () => q('DELETE FROM chat_blocks')],
        ['expired', set("expires_at=NOW()-INTERVAL '1 minute'"), set("expires_at=NOW()+INTERVAL '5 days'")],
        ['answered', set('parent_accepted_at=NOW()'), set('parent_accepted_at=NULL')],
        ['withdrawn', set("status='withdrawn'"), set("status='proposed'")],
      ] as Array<[string, () => Promise<unknown>, () => Promise<unknown>]>) {
        await clear();
        expect([name, 'retry', await retried(await remind(), make)]).toEqual([name, 'retry', []]);
        await undo();
        await clear();
        expect([name, 'device', await atTheDevice(await remind(), make)]).toEqual([name, 'device', []]);
        await undo();
      }
    }, 120000);

    it('a safety line about somebody now behind the wall is not retried to those outside', async () => {
      await clear();
      const line = () => notice('FAMILY_SAFETY_DELETION', 'user_accounts', who('Prvadmin'), 'Prvadmin', ['Pokowner', 'Prvtwo']);
      expect(await retried(await line(), () => wall(true))).toEqual(['Prvtwo']);
      await clear();
      expect(await atTheDevice(await line(), () => wall(true))).toEqual(['Prvtwo']);
    });

    it('what became of one’s own request arrives, without the name, when the reviewer is hidden', async () => {
      await clear();
      const claim = (await q(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
        VALUES($1,$2,'PENDING_TIER1','Made-up claim',TRUE) RETURNING id`, [t.p.Maina, who('Pokowner')])).rows[0].id as string;
      await wall(true);
      const answer = await notice('CLAIM_TIER2_REJECTED', 'PROFILE_CLAIM', claim, 'Prvadmin', []);
      expect(await send(answer)).toEqual(['Pokowner', 'Prvadmin']);
      const found = await listed('Pokowner', answer);
      expect(found.item).toBeDefined();
      expect(JSON.stringify(found.page)).not.toMatch(new RegExp(`Prvadmin|${who('Prvadmin')}|${t.p.Prvadmin}`));
      await expect(inbox.markRead(who('Pokowner'), found.id!)).resolves.toBeDefined();
      await clear();
      await wall(true);
      expect(await retried(await notice('CLAIM_TIER2_REJECTED', 'PROFILE_CLAIM', claim, 'Prvadmin', []), async () => undefined))
        .toEqual(['Pokowner', 'Prvadmin']);
    });

    it('a retry asks again who may review and who still follows', async () => {
      await clear();
      const free = await t.person('Prvfree');
      await t.parent('Prvuncle', 'Prvfree');
      for (const name of ['Poksis', 'Prvtwo']) {
        await q("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'BRANCH_ADMIN',$2)", [who(name), t.branch]);
      }
      const claim = (await q(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
        VALUES($1,$2,'PENDING_TIER1','Made-up claim',TRUE) RETURNING id`, [free, who('Maina')])).rows[0].id as string;
      const got = await retried(await notice('JOIN_CLAIM_FOR_ADMIN', 'PROFILE_CLAIM', claim, null, ['Poksis', 'Prvtwo']), () => wall(true));
      expect(got).toEqual(['Prvtwo']);

      await clear();
      const change = (await q(`INSERT INTO genealogy_change_requests(target_person_id,requester_user_id,request_type,status,proposed_changes,reason)
        VALUES($1,$2,'EDIT_PERSON','APPROVED','{}','Made-up reason') RETURNING id`, [free, who('Prvadmin')])).rows[0].id as string;
      for (const name of ['Poksis', 'Prvtwo']) {
        await q("INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::text,$2::uuid)", [who(name), free]);
      }
      const merged = await notice('CHANGE_REQUEST_APPROVED_AND_MERGED', 'CHANGE_REQUEST', change, null, []);
      // Prvadmin asked for the change; the others follow the person.
      expect(await retried(merged, () => wall(true))).toEqual(['Prvadmin', 'Prvtwo']);
      await q('DELETE FROM notification_follows');
      await q("DELETE FROM user_roles WHERE role='BRANCH_ADMIN' AND user_id=ANY($1::uuid[])", [[who('Poksis'), who('Prvtwo')]]);
    });
  });

  describe('family code: reviewers, chat and the applicant’s own result', () => {
    let applicant: { userId: string; token: string };
    let code: string;
    const role = async (name: string, value: string) => {
      await q('UPDATE family_memberships SET role=$3 WHERE account_id=$1 AND family_id=$2', [who(name), t.family, value]);
      await syncFamilyAdminRoles(t.db, who(name), t.family);
    };
    const ask = async (by: { token: string }, target: string) => {
      const post = (url: string, body: object) => request(t.app.getHttpServer()).post(url).set('Authorization', `Bearer ${by.token}`).send(body);
      const seen = await post('/family-code-join/preview', { code });
      expect([seen.status, seen.body.errorCode]).toEqual([200, undefined]);
      const made = await post('/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: target });
      expect([target, made.status, made.body.errorCode ?? made.body.message]).toEqual([target, 201, undefined]);
      return made.body.id as string;
    };
    const latest = async (action: string, entity: string) => (await q(
      'SELECT id FROM audit_outbox WHERE action=$1 AND entity_id=$2 ORDER BY created_at DESC LIMIT 1', [action, entity])).rows[0].id as string;
    const applicantReached = async (outboxId: string) => (await reached(outboxId)).includes(applicant.userId);

    beforeAll(async () => {
      const userId = await t.f.account({ personalProfile: { fullName: 'Newone Madeup', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1990-01-01' } } }, Role.REGISTERED_USER);
      applicant = { userId, token: await t.f.token(userId) };
      await prefs(userId);
      code = (await t.must(t.who.Pokowner, 'post', '/genealogy/family-codes')).code;
    });

    it('a reviewer who lost the role, and everyone once the request is closed, gets nothing more', async () => {
      await role('Poksis', 'ADMIN');
      const free = await t.person('Freeone');
      const id = await ask(applicant, free);
      const waiting = await latest('FAMILY_CODE_JOIN_WAITING', id);
      await clear();
      expect(await retried(waiting, () => role('Poksis', 'MEMBER'))).toEqual(['Pokowner']);
      await role('Poksis', 'ADMIN');

      expect((await t.call(applicant, 'post', `/family-code-join/requests/${id}/chat`, { text: 'A made-up question', withUserId: who('Poksis') })).status).toBe(200);
      const toAdmin = await latest('FAMILY_CODE_JOIN_CHAT_MESSAGE', id);
      await clear();
      expect(await retried(toAdmin, async () => undefined)).toEqual(['Poksis']);
      await clear();
      expect(await retried(toAdmin, () => role('Poksis', 'MEMBER'))).toEqual([]);
      await role('Poksis', 'ADMIN');
      await clear();
      expect(await retried(toAdmin, () => q('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [who('Poksis'), applicant.userId]))).toEqual([]);
      await q('DELETE FROM chat_blocks');

      expect((await t.call(t.who.Pokowner, 'post', `/family-code-join/admin/requests/${id}/chat`, { text: 'A made-up answer' })).status).toBe(200);
      const toApplicant = await latest('FAMILY_CODE_JOIN_CHAT_MESSAGE', id);
      await clear();
      await retried(toApplicant, async () => undefined);
      expect((await q('SELECT delivery_status FROM notification_dispatches WHERE outbox_id=$1', [toApplicant])).rows[0].delivery_status).toBe('SIMULATED');
      for (const closed of [waiting, toApplicant]) {
        await clear();
        await q("UPDATE family_code_join_requests SET status='WAITING', ended_at=NULL WHERE id=$1", [id]);
        await retried(closed, () => q("UPDATE family_code_join_requests SET status='WITHDRAWN', ended_at=NOW() WHERE id=$1", [id]));
        expect((await q("SELECT count(*)::int AS n FROM notification_dispatches WHERE outbox_id=$1 AND delivery_status='SIMULATED'", [closed])).rows[0].n).toBe(0);
      }
      await role('Poksis', 'MEMBER');
    }, 120000);

    it('an applicant of another family learns of a refusal or an end, and nothing else of that family', async () => {
      const config = t.app.get<AppConfig>(APP_CONFIG);
      // A member of the first family, asking to be in this one too.
      const lila = t.who.outsider;
      const first = (await q("SELECT family_id FROM family_memberships WHERE account_id=$1 AND status='ACTIVE'", [lila.userId])).rows[0].family_id;
      const several = (on: boolean) => { config.severalFamilies.enabled = on; };
      try {
        const head = (family: string) => ({ 'x-family-id': family });
        const api = async (token: string, family: string, url: string, body?: object) => {
          const asked = body ? request(t.app.getHttpServer()).post(url).send(body) : request(t.app.getHttpServer()).get(url);
          const res = await asked.set('Authorization', `Bearer ${token}`).set(head(family));
          expect([url, res.status < 300]).toEqual([url, true]);
          return res.body;
        };
        const freed = await t.person('Freetwo');
        const refused = await ask(lila, freed);
        several(true);
        await api(t.who.Pokowner.token, t.family, `/family-code-join/admin/requests/${refused}/decide`, { decision: 'DECLINE' });
        const declined = await latest('FAMILY_CODE_JOIN_DECLINED', refused);

        await clear();
        await dispatcher.processRecord(await row(declined));
        expect((await q('SELECT delivery_status FROM notification_dispatches WHERE outbox_id=$1', [declined])).rows.map((r) => r.delivery_status)).toEqual(['SIMULATED']);
        const payload = JSON.stringify((await q('SELECT payload FROM notification_dispatches WHERE outbox_id=$1', [declined])).rows[0].payload);
        expect(payload).not.toMatch(new RegExp(`Dorvan|${t.family}`));
        const page = await api(lila.token, first, '/notifications?limit=50');
        expect(page.items.map((i: { action: string }) => i.action)).toEqual(['FAMILY_CODE_JOIN_DECLINED']);
        expect(page.unreadCount).toBe(1);
        expect(JSON.stringify(page)).not.toMatch(new RegExp(`Dorvan|${t.family}|Freetwo|${freed}`));
        const dispatch = (await q('SELECT id FROM notification_dispatches WHERE outbox_id=$1', [declined])).rows[0].id;
        expect(await api(lila.token, first, `/notifications/deliveries/${dispatch}/target`)).toEqual({ kind: 'inbox' });
        // The phone can say it arrived, and Home's number agrees with the list.
        expect((await api(lila.token, first, `/notifications/${dispatch}/received`, { appState: 'opened' })).id).toBe(dispatch);
        const home = await api(lila.token, first, '/me/home');
        expect([home.unread.status, home.unread.notifications]).toEqual(['available', page.unreadCount]);
        expect(JSON.stringify(home)).not.toMatch(new RegExp(`Dorvan|${t.family}`));
        await api(lila.token, first, `/notifications/${page.items[0].id}/read`, {});
        expect((await api(lila.token, first, '/me/home')).unread.notifications).toBe(0);

        // The retry and the device ask the same and answer the same.
        await clear();
        expect(await retried(declined, async () => undefined)).toEqual(['outsider']);
        await clear();
        expect(await atTheDevice(declined, async () => undefined)).toEqual(['outsider']);

        // Nothing else of that family reaches them, and the refusal of another is not theirs.
        const other = (await audit.recordAuditIntent({ action: 'FAMILY_ADMIN_ADDED', entityType: 'FAMILY', entityId: t.family,
          actorRole: 'SYSTEM', newValue: { recipientIds: [lila.userId] } })).id as string;
        await q('UPDATE audit_outbox SET family_id=$2 WHERE id=$1', [other, t.family]);
        await clear();
        expect(await send(other)).toEqual([]);
        expect((await api(lila.token, first, '/notifications?limit=50')).items).toEqual([]);

        // The code is taken back with somebody still waiting: they learn that it ended. A second member of the first family.
        several(false);
        const made = await t.f.member('Zalsecond Fictional');
        await startMembership(t.db, made.userId, made.personId);
        const hari = { ...made, token: await t.f.token(made.userId) };
        t.who.second = hari;
        await prefs(hari.userId);
        const issued = await t.must(t.who.Pokowner, 'post', '/genealogy/family-codes');
        code = issued.code;
        const waiting = await ask(hari, await t.person('Freethree'));
        // The family of the request is what the notice is filed under.
        several(true);
        await api(t.who.Pokowner.token, t.family, `/genealogy/family-codes/${issued.id}/revoke`, { removeWaiting: true });
        const ended = await latest('FAMILY_CODE_JOIN_ENDED', waiting);
        await clear();
        expect(await send(ended)).toEqual(['second']);
        const result = await api(hari.token, first, '/notifications?limit=50');
        expect(result.items.map((i: { action: string }) => i.action)).toEqual(['FAMILY_CODE_JOIN_ENDED']);
        expect(JSON.stringify(result)).not.toMatch(new RegExp(`Dorvan|${t.family}|Freethree`));
        expect(waiting).toBeDefined();
        expect(await applicantReached(ended)).toBe(false);
      } finally { config.severalFamilies.enabled = false; }
    }, 180000);
  });
});
