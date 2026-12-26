import { Test } from '@nestjs/testing';
import { INestApplication, ValidationPipe } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

type Account = { id: string; token: string };
const UNKNOWN = '00000000-0000-4000-8000-000000000009';

describe('CLOSED-DOORS: what answers without a sign-in, or about people the caller may not see', () => {
  let app: INestApplication, isolated: DisposableDatabase, db: DatabaseService, branch: string;
  let parent: string, ashaRecord: string, binod: string, outsider: string, open: string;
  let asha: Account, stranger: Account, newcomer: Account;

  const id = async (sql: string, params: unknown[]) => (await db.query(sql, params)).rows[0].id as string;
  async function person(name: string, visibility = 'VERIFIED_COMMUNITY'): Promise<string> {
    const made = await id("INSERT INTO persons(branch_id,generation,birth_date_ad,profile_visibility) VALUES($1,3,'1960-01-01',$2) RETURNING id", [branch, visibility]);
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Fictional',$3,TRUE)", [made, name, `${name} Fictional`]);
    return made;
  }
  async function account(personId?: string): Promise<Account> {
    const users = app.get(UserRepository);
    const user = await users.findOrCreateByPhone(`+97798${Math.floor(10000000 + Math.random() * 90000000)}`);
    await db.query('UPDATE user_accounts SET is_phone_verified=true WHERE id=$1', [user.id]);
    await users.assignRole(user.id, personId ? Role.VERIFIED_MEMBER : Role.REGISTERED_USER, personId ? branch : null);
    if (personId) {
      await db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [personId, user.id]);
      await db.query('UPDATE persons SET claimed_user_id=$1,is_claimed=TRUE WHERE id=$2', [user.id, personId]);
    }
    const session = await app.get(SessionRepository).createSession({ userId: user.id, refreshTokenHash: randomUUID(), devicePlatform: 'web', expiresAt: new Date(Date.now() + 3600000) });
    const token = app.get(JwtService).sign({ sub: user.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' });
    return { id: user.id, token };
  }
  const http = (who: Account | null, method: 'get' | 'post', path: string, body?: object) => {
    const call = request(app.getHttpServer())[method](path);
    return (who ? call.set('Authorization', `Bearer ${who.token}`) : call).send(body);
  };
  /** The answer a caller can tell apart: status and body, without the parts that differ on every request. */
  const answer = async (call: request.Test) => {
    const { status, body } = await call;
    const { timestamp: _t, correlationId: _c, requestId: _r, path: _p, ...rest } = body;
    return { status, body: rest };
  };

  beforeAll(async () => {
    isolated = await createDisposableDatabase('closed_doors');
    app = (await Test.createTestingModule({ imports: [AppModule] }).compile()).createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
    await app.init();
    db = app.get(DatabaseService);
    await assertDatabaseIsolation(db, isolated.dbName);
    branch = await id("INSERT INTO branches(code,name_nepali,name_english,mool_ghar,kuldevata) VALUES('MADEUP','काल्पनिक','Fictional','Fictional village','Fictional shrine') RETURNING id", []);
    parent = await person('Parvati');
    ashaRecord = await person('Asha');
    binod = await person('Binod');
    outsider = await person('Sunil');
    open = await person('Public', 'PUBLIC');
    for (const child of [ashaRecord, binod]) {
      await db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES($1,$2,'BIOLOGICAL','VERIFIED')", [parent, child]);
    }
    asha = await account(ashaRecord);
    stranger = await account(outsider);
    newcomer = await account();
  }, 120000);

  afterAll(async () => {
    await app?.close();
    await isolated?.drop();
  });

  const kinship = (who: Account | null, fromPersonId: string, toPersonId: string) =>
    http(who, 'post', '/cultural/kinship/lookup', { fromPersonId, toPersonId });
  const jutho = (who: Account | null, deceasedPersonId: string, observerPersonId: string) =>
    http(who, 'post', '/cultural/jutho/calculate', { deceasedPersonId, observerPersonId });

  it('asks for a sign-in before saying how two people are related', async () => {
    await kinship(null, ashaRecord, binod).expect(401);
    await jutho(null, parent, binod).expect(401);
  });

  it('answers a member who may see both people', async () => {
    expect((await kinship(asha, parent, binod).expect(201)).body.pathCode).toBeDefined();
    expect((await jutho(asha, parent, binod).expect(201)).body.status).toBeDefined();
  });

  it.each([['kinship', kinship], ['jutho', jutho]] as const)(
    '%s: a person the caller may not see answers exactly like an unknown id', async (_name, ask) => {
      const unknown = await answer(ask(asha, parent, UNKNOWN));
      expect(unknown.status).toBe(404);
      // One of the two is hidden, in either place.
      expect(await answer(ask(asha, parent, outsider))).toEqual(unknown);
      expect(await answer(ask(asha, outsider, parent))).toEqual(unknown);
      // Neither is the caller's to see.
      expect(await answer(ask(stranger, parent, binod))).toEqual(unknown);
      expect(await answer(ask(newcomer, parent, binod))).toEqual(unknown);
      expect(await answer(ask(newcomer, UNKNOWN, UNKNOWN))).toEqual(unknown);
    });

  it('asks for a sign-in on the other cultural pages, which nothing reads before one', async () => {
    for (const path of ['/cultural/marriage/eligibility?gotra1=a&gotra2=a', '/cultural/rulesets', '/cultural/articles']) {
      await http(null, 'get', path).expect(401);
      await http(asha, 'get', path).expect(200);
    }
    const tithi = { yearBs: 2083, monthBs: 1, tithiNumber: 1, paksha: 'SHUKLA' };
    await http(null, 'post', '/cultural/tithi/calculate', tithi).expect(401);
    await http(asha, 'post', '/cultural/tithi/calculate', tithi).expect(201);
  });

  it('gives the branch list only to an account that is in the family', async () => {
    await http(null, 'get', '/genealogy/branches').expect(401);
    expect((await http(newcomer, 'get', '/genealogy/branches').expect(200)).body).toEqual([]);
    expect((await http(asha, 'get', '/genealogy/branches').expect(200)).body)
      .toContainEqual(expect.objectContaining({ id: branch, moolGhar: 'Fictional village' }));
  });

  it('shows no person, tree, search or map to somebody who has not signed in, public pages included', async () => {
    for (const path of ['/genealogy/search?query=Public', `/genealogy/people/${open}`, `/genealogy/people/${open}/tree`,
      '/map/households', '/map/clusters']) {
      await http(null, 'get', path).expect(401);
      await http(stranger, 'get', path).expect(200);
    }
  });

  describe('claiming a record', () => {
    const claim = (who: Account, targetPersonId: string) =>
      http(who, 'post', '/claims', { targetPersonId, relationshipDescription: 'Fictional relative', statementOfTruth: true });
    /** A newcomer whom this account let in, as an invitation does. */
    async function invitedBy(by: Account, byPerson: string): Promise<Account> {
      const made = await account();
      await db.query(
        `INSERT INTO access_invites(destination_hash,destination_hint,channel,issuer_kind,issuer_account_id,issuer_person_id,status,expires_at,used_by,used_at)
         VALUES($1,'+977******','sms','member',$2,$3,'used',NOW()+INTERVAL '10 days',$4,NOW())`,
        [randomUUID().replace(/-/g, '').repeat(2), by.id, byPerson, made.id]);
      return made;
    }

    it('gives a stranger nothing: taken, dead, free and unknown ids all answer alike', async () => {
      const dead = await person('Late');
      await db.query("UPDATE persons SET living_status='DECEASED' WHERE id=$1", [dead]);
      const nobody = await account();
      const elsewhere = await invitedBy(stranger, outsider);
      for (const who of [nobody, elsewhere]) {
        const unknown = await answer(claim(who, UNKNOWN));
        expect(unknown.status).toBe(404);
        expect(await answer(claim(who, binod))).toEqual(unknown); // free
        expect(await answer(claim(who, ashaRecord))).toEqual(unknown); // already claimed
        expect(await answer(claim(who, dead))).toEqual(unknown);
      }
    });

    it('does not let an invited newcomer claim a child the family search would not list', async () => {
      const child = await person('Little');
      await db.query("UPDATE persons SET birth_date_ad=CURRENT_DATE - INTERVAL '8 years' WHERE id=$1", [child]);
      await db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES($1,$2,'BIOLOGICAL','VERIFIED')", [ashaRecord, child]);
      expect((await claim(await invitedBy(asha, ashaRecord), child)).status).toBe(404);
    });

    it('lets an invited newcomer say "this is me" for a relative they found by search', async () => {
      const me = await invitedBy(asha, ashaRecord);
      const found = (await http(me, 'get', '/genealogy/search?query=Binod').expect(200)).body.items;
      expect(found.map((p: { id: string }) => p.id)).toContain(binod);
      // Somebody already joined still says so, to a caller who can see them there.
      expect((await claim(me, ashaRecord).expect(409)).body.errorCode).toBeDefined();
      expect((await claim(me, binod).expect(201)).body.targetPersonId).toBe(binod);
    });

    it('lets anybody signed in claim a record that is open to everyone', async () => {
      await claim(await account(), open).expect(201);
    });
  });
});
