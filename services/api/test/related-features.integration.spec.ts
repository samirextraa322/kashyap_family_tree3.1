import { Test, TestingModule } from '@nestjs/testing';
import { INestApplication, ValidationPipe } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { EventAudienceScope, LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('RELATED integration (PostgreSQL/HTTP)', () => {
  let iso: DisposableDatabase;
  let moduleRef: TestingModule;
  let app: INestApplication;
  let db: DatabaseService;
  let users: UserRepository;
  let branchId: string;
  let phoneSeq = 0;

  const server = () => app.getHttpServer();
  const auth = (token: string) => ({ Authorization: `Bearer ${token}` });

  async function makeAccount(opts: {
    phone?: string | null;
    verified?: boolean;
    contactVis?: string;
    role?: Role;
  } = {}) {
    const phone =
      opts.phone === null
        ? null
        : opts.phone ?? `+97798488000${String(++phoneSeq).padStart(2, '0')}`;
    const id = randomUUID();
    await db.query(
      `INSERT INTO user_accounts (id, phone_number, is_phone_verified, is_active, is_suspended, privacy_settings)
       VALUES ($1, $2, $3, TRUE, FALSE, $4::jsonb)`,
      [
        id,
        phone,
        Boolean(opts.verified ?? phone !== null),
        JSON.stringify(opts.contactVis ? { contactVisibility: opts.contactVis } : {}),
      ],
    );
    await users.assignRole(id, opts.role ?? Role.VERIFIED_MEMBER, branchId);
    const session = await moduleRef.get(SessionRepository).createSession({
      userId: id,
      refreshTokenHash: randomUUID(),
      devicePlatform: 'WEB',
      ipAddress: '127.0.0.1',
      userAgent: 'related-fixture',
      expiresAt: new Date(Date.now() + 3600000),
    });
    const token = moduleRef
      .get(JwtService)
      .sign(
        { sub: id, sid: session.id, tokenType: 'access' },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
      );
    return { id, token };
  }

  async function makePerson(opts: {
    nameEn: string;
    visibility?: PrivacyVisibility;
    phoneVisibility?: PrivacyVisibility;
    livingStatus?: LivingStatus;
    isMinor?: boolean;
    claimedBy?: string | null;
  }) {
    const id = randomUUID();
    await db.query(
      `INSERT INTO persons (id, branch_id, generation, gender, living_status, birth_year_bs, birth_date_ad,
                            profile_visibility, phone_visibility, address_visibility, dob_visibility,
                            is_minor_protected, is_claimed, claimed_user_id)
       VALUES ($1, $2, 3, 'MALE', $3, 2035, '1978-06-01', $4, $5, 'PRIVATE', 'PRIVATE', $6, $7, $8)`,
      [
        id,
        branchId,
        opts.livingStatus ?? LivingStatus.LIVING,
        opts.visibility ?? PrivacyVisibility.PUBLIC,
        opts.phoneVisibility ?? PrivacyVisibility.IMMEDIATE_FAMILY,
        Boolean(opts.isMinor),
        Boolean(opts.claimedBy),
        opts.claimedBy ?? null,
      ],
    );
    await db.query(
      `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
       VALUES ($1, 'en', $2, 'Fictional', $3, TRUE)`,
      [id, opts.nameEn, `${opts.nameEn} Fictional`],
    );
    if (opts.claimedBy) {
      await db.query(`UPDATE user_accounts SET person_id = $2 WHERE id = $1`, [opts.claimedBy, id]);
    }
    return id;
  }

  const linkParent = (parentId: string, childId: string, confidence = 'VERIFIED') =>
    db.query(
      `INSERT INTO parent_links (parent_id, child_id, parent_type, confidence)
       VALUES ($1, $2, 'BIOLOGICAL', $3)`,
      [parentId, childId, confidence],
    );

  const linkSpouse = (a: string, b: string, status = 'CURRENT', confidence = 'VERIFIED') =>
    db.query(
      `INSERT INTO spouse_links (person_id, spouse_id, status, confidence)
       VALUES ($1, $2, $3, $4)`,
      [a, b, status, confidence],
    );

  beforeAll(async () => {
    iso = await createDisposableDatabase('related');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    moduleRef = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = moduleRef.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true }));
    await app.init();
    db = moduleRef.get(DatabaseService);
    users = moduleRef.get(UserRepository);
    await assertDatabaseIsolation(db, iso.dbName);
    branchId = (
      await db.query(
        `INSERT INTO branches (code, name_nepali, name_english)
         VALUES ('REL1', 'काल्पनिक शाखा', 'Fictional Branch')
         RETURNING id`,
      )
    ).rows[0].id;
  }, 120000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('RELATED #1: POST /genealogy/relations returns neutral steps, hides private intermediates, omits hidden/unverified targets', async () => {
    const meAcc = await makeAccount();
    const me = await makePerson({ nameEn: 'Me', claimedBy: meAcc.id });
    const parent = await makePerson({ nameEn: 'Parent' });
    const grandparent = await makePerson({ nameEn: 'Grandparent' });
    const hiddenMid = await makePerson({ nameEn: 'HiddenMid', visibility: PrivacyVisibility.PRIVATE });
    const behindHidden = await makePerson({ nameEn: 'BehindHidden', visibility: PrivacyVisibility.PUBLIC });
    const unverifiedTarget = await makePerson({ nameEn: 'Unverified' });

    await linkParent(parent, me);
    await linkParent(grandparent, parent);
    await linkSpouse(me, hiddenMid);
    await linkParent(hiddenMid, behindHidden);
    await linkParent(unverifiedTarget, me, 'PENDING');

    const res = await request(server())
      .post('/genealogy/relations')
      .set(auth(meAcc.token))
      .send({ personIds: [me, grandparent, hiddenMid, behindHidden, unverifiedTarget] })
      .expect(201);

    expect(res.body.relations[me]).toEqual({ kind: 'self' });
    expect(res.body.relations[grandparent]).toEqual({ kind: 'steps', steps: ['parent', 'parent'] });
    expect(hiddenMid in res.body.relations).toBe(false);
    expect(res.body.relations[behindHidden]).toEqual({ kind: 'relative' });
    expect(unverifiedTarget in res.body.relations).toBe(false);
  });

  it('RELATED #2: GET /genealogy/people/:id exposes contactPhone only under strict privacy, living, adult, verified rules', async () => {
    const viewerAcc = await makeAccount();
    const viewerPerson = await makePerson({ nameEn: 'Viewer', claimedBy: viewerAcc.id });

    const spouseAcc = await makeAccount({ phone: '+9779801111111', verified: true, contactVis: 'VERIFIED_COMMUNITY' });
    const spouse = await makePerson({
      nameEn: 'Spouse',
      phoneVisibility: PrivacyVisibility.VERIFIED_COMMUNITY,
      claimedBy: spouseAcc.id,
    });
    await linkSpouse(viewerPerson, spouse);

    const privateAcc = await makeAccount({ phone: '+9779802222222', verified: true, contactVis: 'PRIVATE' });
    const privateRel = await makePerson({
      nameEn: 'PrivateRel',
      phoneVisibility: PrivacyVisibility.PUBLIC, // account setting is stricter
      claimedBy: privateAcc.id,
    });
    await linkParent(privateRel, viewerPerson);

    const deadAcc = await makeAccount({ phone: '+9779803333333', verified: true, contactVis: 'PUBLIC' });
    const deadRel = await makePerson({
      nameEn: 'DeadRel',
      livingStatus: LivingStatus.DECEASED,
      phoneVisibility: PrivacyVisibility.PUBLIC,
      claimedBy: deadAcc.id,
    });
    await linkParent(deadRel, viewerPerson);

    const minorAcc = await makeAccount({ phone: '+9779804444444', verified: true, contactVis: 'PUBLIC' });
    const minorRel = await makePerson({
      nameEn: 'MinorRel',
      isMinor: true,
      phoneVisibility: PrivacyVisibility.PUBLIC,
      claimedBy: minorAcc.id,
    });
    await linkParent(viewerPerson, minorRel);

    const allowed = await request(server())
      .get(`/genealogy/people/${spouse}`)
      .set(auth(viewerAcc.token))
      .expect(200);
    expect(allowed.body.contactPhone).toBe('+9779801111111');

    for (const deniedId of [privateRel, deadRel, minorRel]) {
      const denied = await request(server())
        .get(`/genealogy/people/${deniedId}`)
        .set(auth(viewerAcc.token))
        .expect(200);
      expect('contactPhone' in denied.body).toBe(false);
    }

    // Signed out, nobody opens a person at all.
    const signedOut = await request(server()).get(`/genealogy/people/${spouse}`).expect(401);
    expect(JSON.stringify(signedOut.body)).not.toContain('9801111111');
  });

  it('RELATED #3: tracks household headcount, clears on Declined, detects double count, enforces roster privacy', async () => {
    const hostAcc = await makeAccount();
    const guestAAcc = await makeAccount();
    const guestBAcc = await makeAccount();

    await makePerson({ nameEn: 'Host', claimedBy: hostAcc.id });
    const guestAPerson = await makePerson({ nameEn: 'GuestA', claimedBy: guestAAcc.id });
    const guestBPerson = await makePerson({ nameEn: 'GuestB', claimedBy: guestBAcc.id });
    const elderNoApp = await makePerson({ nameEn: 'ElderNoApp' });
    await linkSpouse(guestAPerson, guestBPerson);
    await linkParent(elderNoApp, guestAPerson);

    const created = await request(server())
      .post('/calendar/events')
      .set(auth(hostAcc.token))
      .send({
        title: 'Fictional Kul Puja',
        eventType: 'GENERAL_EVENT',
        audienceScope: EventAudienceScope.COMMUNITY,
        startsAt: '2099-01-10T04:15:00Z',
        invitedUserIds: [guestAAcc.id, guestBAcc.id],
        askPartySize: true,
      })
      .expect(201);
    const eventId = created.body.id as string;
    expect(created.body.askPartySize).toBe(true);

    // Invite the elder without an app directly.
    await db.query(
      `INSERT INTO event_invitations (event_id, invited_person_id, rsvp_status) VALUES ($1, $2, 'INVITED')`,
      [eventId, elderNoApp],
    );

    // Guest A replies Going with 4; old app retry without partySize preserves 4.
    await request(server())
      .post(`/calendar/events/${eventId}/rsvp`)
      .set(auth(guestAAcc.token))
      .send({ response: 'GOING', partySize: 4 })
      .expect(201);
    await request(server())
      .post(`/calendar/events/${eventId}/rsvp`)
      .set(auth(guestAAcc.token))
      .send({ response: 'GOING' })
      .expect(201);

    const guestADetail = await request(server())
      .get(`/calendar/events/${eventId}`)
      .set(auth(guestAAcc.token))
      .expect(200);
    expect(guestADetail.body.myPartySize).toBe(4);
    expect(guestADetail.body.rsvpCounts).toBeUndefined();

    // Non-organizer cannot access roster.
    await request(server())
      .get(`/calendar/events/${eventId}/roster`)
      .set(auth(guestAAcc.token))
      .expect(404);

    // Guest B (spouse of A) replies Going with 2 -> triggers double-count warning.
    await request(server())
      .post(`/calendar/events/${eventId}/rsvp`)
      .set(auth(guestBAcc.token))
      .send({ response: 'GOING', partySize: 2 })
      .expect(201);

    // Guest A answers on behalf of elder without app with 1.
    await request(server())
      .post(`/calendar/events/${eventId}/rsvp`)
      .set(auth(guestAAcc.token))
      .send({ response: 'GOING', onBehalfOfPersonId: elderNoApp, partySize: 1 })
      .expect(201);

    const roster = await request(server())
      .get(`/calendar/events/${eventId}/roster`)
      .set(auth(hostAcc.token))
      .expect(200);
    expect(roster.body.askPartySize).toBe(true);
    expect(roster.body.counts.peopleComing).toBe(7);
    expect(roster.body.counts.partyReplies).toBe(3);
    expect(roster.body.counts.possibleDoubleCount).toBe(true);

    // Guest B changes to Declined -> clears partySize.
    await request(server())
      .post(`/calendar/events/${eventId}/rsvp`)
      .set(auth(guestBAcc.token))
      .send({ response: 'DECLINED' })
      .expect(201);

    const rosterAfter = await request(server())
      .get(`/calendar/events/${eventId}/roster`)
      .set(auth(hostAcc.token))
      .expect(200);
    expect(rosterAfter.body.counts.peopleComing).toBe(5);
    expect(rosterAfter.body.counts.partyReplies).toBe(2);
    expect(rosterAfter.body.people.find((p: { personId: string }) => p.personId === guestBPerson).partySize).toBeNull();
  });
});
