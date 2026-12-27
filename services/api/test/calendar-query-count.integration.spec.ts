import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { EventAudienceScope, Role } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import { CalendarAudienceService } from '../src/modules/calendar/calendar-audience.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

interface QueryCountReport {
  total: number;
  repeated: Array<{ count: number; sql: string }>;
}

/**
 * Counts every SQL statement sent through DatabaseService (both pool queries and transaction client queries).
 */
async function countQueries<T>(db: DatabaseService, run: () => Promise<T>): Promise<{ result: T; report: QueryCountReport }> {
  const counts = new Map<string, number>();
  let total = 0;
  const record = (text: unknown) => {
    total++;
    const raw = typeof text === 'string' ? text : (text as { text?: string } | null)?.text ?? '<unknown>';
    const norm = raw.replace(/\s+/g, ' ').trim().slice(0, 110);
    counts.set(norm, (counts.get(norm) ?? 0) + 1);
  };

  const origQuery = db.query.bind(db);
  const origGetClient = db.getClient.bind(db);

  const querySpy = jest.spyOn(db, 'query').mockImplementation((text: any, params?: any, client?: any) => {
    // Only record non-client queries here; client queries are counted in the wrapped client below.
    if (!client) record(text);
    return origQuery(text, params, client);
  });

  const clientSpy = jest.spyOn(db, 'getClient').mockImplementation(async () => {
    const client = await origGetClient();
    const origClientQuery = client.query.bind(client);
    const wrappedQuery = ((text: any, ...rest: any[]) => {
      record(text);
      return (origClientQuery as any)(text, ...rest);
    }) as typeof client.query;
    client.query = wrappedQuery;
    const origRelease = client.release.bind(client);
    client.release = (err?: Error | boolean) => {
      client.query = origClientQuery;
      client.release = origRelease;
      return origRelease(err);
    };
    return client;
  });

  try {
    const result = await run();
    const repeated = [...counts.entries()]
      .filter(([, count]) => count > 1)
      .sort((a, b) => b[1] - a[1])
      .map(([sql, count]) => ({ count, sql }));
    return { result, report: { total, repeated } };
  } finally {
    querySpy.mockRestore();
    clientSpy.mockRestore();
  }
}

describe('Calendar create and RSVP SQL query counts (real PostgreSQL)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let users: UserRepository;
  let calendar: CalendarService;
  let audiences: CalendarAudienceService;
  let branchId: string;
  let organizer: { id: string; personId: string };
  let guests: Array<{ id: string; personId: string }> = [];

  beforeAll(async () => {
    iso = await createDisposableDatabase('calendar_qcount');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    users = module.get(UserRepository);
    calendar = module.get(CalendarService);
    audiences = module.get(CalendarAudienceService);
    await assertDatabaseIsolation(db, iso.dbName);

    branchId = (
      await db.query<{ id: string }>(
        `INSERT INTO branches(code, name_nepali, name_english)
         VALUES('CAL_QC', 'परीक्षण', 'Fictional QC Branch') RETURNING id`,
      )
    ).rows[0].id;

    async function member(idx: number) {
      const u = await users.findOrCreateByPhone(`+9779847394${String(idx).padStart(3, '0')}`);
      await users.setPhoneVerified(u.id, true);
      const p = (
        await db.query<{ id: string }>(
          `INSERT INTO persons(gender, living_status, generation, branch_id, birth_year_bs, is_claimed, claimed_user_id, profile_visibility)
           VALUES('FEMALE', 'LIVING', 3, $1, 2040, TRUE, $2, 'VERIFIED_COMMUNITY') RETURNING id`,
          [branchId, u.id],
        )
      ).rows[0];
      await db.query(
        `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary)
         VALUES($1, 'en', 'Guest', 'Adhikari', $2, TRUE)`,
        [p.id, `Fictional Guest ${idx}`],
      );
      await db.query('UPDATE user_accounts SET person_id = $2 WHERE id = $1', [u.id, p.id]);
      await users.assignRole(u.id, Role.VERIFIED_MEMBER, branchId);
      return { id: u.id, personId: p.id };
    }

    organizer = await member(0);
    for (let i = 1; i <= 10; i++) {
      const g = await member(i);
      guests.push(g);
      await db.query(
        "INSERT INTO parent_links(parent_id, child_id, confidence) VALUES($1, $2, 'VERIFIED')",
        [organizer.personId, g.personId],
      );
    }
    // 5 unclaimed relatives under organizer
    for (let i = 1; i <= 5; i++) {
      const p = (
        await db.query<{ id: string }>(
          `INSERT INTO persons(gender, living_status, generation, branch_id, birth_year_bs, is_claimed, profile_visibility)
           VALUES('MALE', 'LIVING', 4, $1, 2050, FALSE, 'VERIFIED_COMMUNITY') RETURNING id`,
          [branchId],
        )
      ).rows[0];
      await db.query(
        "INSERT INTO parent_links(parent_id, child_id, confidence) VALUES($1, $2, 'VERIFIED')",
        [organizer.personId, p.id],
      );
    }
  }, 60_000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('counts queries for createEvent (explicit 10), createEvent (DEFAULT 10+5), same-day createEvent (10), and rsvpEvent', async () => {
    const future = new Date(Date.now() + 86400_000 * 5).toISOString();
    const explicitCreate = await countQueries(db, () =>
      calendar.createEvent(organizer.id, {
        title: 'Fictional explicit event',
        eventType: 'GENERAL_EVENT',
        audienceScope: EventAudienceScope.INVITED_ONLY,
        startsAt: future,
        reminderOffsets: [60, 1440],
        invitedUserIds: guests.map((g) => g.id),
        creationKey: randomUUID(),
      }),
    );

    const preview = await audiences.preview(organizer.id, {
      audienceScope: EventAudienceScope.INVITED_ONLY,
      audienceSelection: { type: 'DEFAULT' },
    });
    const defaultCreate = await countQueries(db, () =>
      calendar.createEvent(organizer.id, {
        title: 'Fictional default audience event',
        eventType: 'KUL_PUJA',
        audienceScope: EventAudienceScope.INVITED_ONLY,
        startsAt: future,
        reminderOffsets: [60],
        audienceSelection: { type: 'DEFAULT' },
        audiencePreviewId: preview.previewId,
        creationKey: randomUUID(),
      }),
    );

    // Same-day NPT event (23:55 NPT today)
    const todayNpt = new Date(Date.now() + 345 * 60_000).toISOString().slice(0, 10);
    const sameDayIso = new Date(`${todayNpt}T23:55:00+05:45`).toISOString();
    const sameDayCreate = await countQueries(db, () =>
      calendar.createEvent(organizer.id, {
        title: 'Fictional same-day event',
        eventType: 'GENERAL_EVENT',
        audienceScope: EventAudienceScope.INVITED_ONLY,
        startsAt: sameDayIso,
        reminderOffsets: [],
        invitedUserIds: guests.map((g) => g.id),
        creationKey: randomUUID(),
      }),
    );

    const reply = await countQueries(db, () =>
      calendar.rsvpEvent(explicitCreate.result.id, guests[0].id, { response: 'GOING' }),
    );

    console.log(
      JSON.stringify(
        {
          explicitCreate10: explicitCreate.report,
          defaultCreate10Plus5: defaultCreate.report,
          sameDayCreate10: sameDayCreate.report,
          rsvpReply: reply.report,
        },
        null,
        2,
      ),
    );

    // Includes the one read of the organizer's family circles (setting, links, choices), and two for families: which
    // family the event is written for, and that nobody invited is outside it.
    expect(explicitCreate.report.total).toBeLessThanOrEqual(21);
    // And one for family branches: whether any is private, asked when the guests are worked out from the family.
    expect(defaultCreate.report.total).toBeLessThanOrEqual(35);
    expect(sameDayCreate.report.total).toBeLessThanOrEqual(25);
    expect(reply.report.total).toBeLessThanOrEqual(12);

    // Verify no invitation, reminder, or audit record was dropped by batching.
    const explicitInvites = (
      await db.query<{ count: number }>(
        'SELECT count(*)::int AS count FROM event_invitations WHERE event_id = $1 AND revoked_at IS NULL',
        [explicitCreate.result.id],
      )
    ).rows[0].count;
    expect(explicitInvites).toBe(10);

    const defaultInvites = (
      await db.query<{ total: number; unclaimed: number }>(
        `SELECT count(*)::int AS total,
                count(*) FILTER (WHERE invited_user_id IS NULL AND invited_person_id IS NOT NULL)::int AS unclaimed
         FROM event_invitations WHERE event_id = $1 AND revoked_at IS NULL`,
        [defaultCreate.result.id],
      )
    ).rows[0];
    expect(defaultInvites).toEqual({ total: 15, unclaimed: 5 });

    const defaultAudit = (
      await db.query<{ actions: string[] }>(
        'SELECT array_agg(action ORDER BY action) AS actions FROM audit_outbox WHERE entity_id = $1',
        [defaultCreate.result.id],
      )
    ).rows[0].actions;
    expect(defaultAudit).toEqual(['CALENDAR_AUDIENCE_CONFIRMED', 'CALENDAR_EVENT_CREATED']);

    const sameDayNotices = (
      await db.query<{ count: number; suppressed: number }>(
        `SELECT count(*)::int AS count,
                count(*) FILTER (WHERE nr.suppress_push = TRUE)::int AS suppressed
         FROM calendar_notification_recipients nr
         JOIN audit_outbox o ON o.id = nr.outbox_id
         WHERE nr.event_id = $1 AND o.action = 'CALENDAR_EVENT_DAY_REMINDER'`,
        [sameDayCreate.result.id],
      )
    ).rows[0];
    // The 10 guests receive the publication push (so their event-day push is suppressed); the host did not get a publication push.
    expect(sameDayNotices).toEqual({ count: 11, suppressed: 10 });

    const rsvpAudit = (
      await db.query<{ count: number }>(
        `SELECT count(*)::int AS count FROM audit_outbox
         WHERE entity_id = $1 AND action = 'CALENDAR_EVENT_RSVP_RECORDED' AND actor_id = $2`,
        [explicitCreate.result.id, guests[0].id],
      )
    ).rows[0].count;
    expect(rsvpAudit).toBe(1);
  });
});
