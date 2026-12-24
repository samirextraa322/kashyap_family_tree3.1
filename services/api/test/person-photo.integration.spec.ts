import { Test, TestingModule } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { ProfileService } from '../src/modules/profile/profile.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { FamilyCirclesService, KinshipReadPort, PersonPhotoService } from '../src/modules/genealogy';
import { BirthdayService } from '../src/modules/calendar/birthday.service';
import { loadAppConfig } from '../src/platform/config/app-config';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';

/** Relatives' photos over HTTP and PostgreSQL. Fictional data only. */
describe("Person photo route (PostgreSQL/HTTP)", () => {
  let iso: DisposableDatabase, module: TestingModule, app: INestApplication, db: DatabaseService, profiles: ProfileService;
  let branch: string, ownerPerson: string, relativePerson: string, assetId: string, tempStorage: string;
  const oldStorage = process.env.STORAGE_PATH;
  const accounts: Record<string, { id: string; token: string }> = {};
  let phoneSeq = 0;

  const server = () => app.getHttpServer();
  const auth = (who: string) => ({ Authorization: `Bearer ${accounts[who].token}` });
  const photo = (who: string, person = ownerPerson) => request(server()).get(`/genealogy/people/${person}/photo`).set(auth(who));
  const detail = async (who: string, person = ownerPerson) =>
    (await request(server()).get(`/genealogy/people/${person}`).set(auth(who)).expect(200)).body;
  const hidden = async (who: string) => {
    const res = await photo(who).expect(404);
    expect(res.body.message).toBe('Photo not found');
  };
  /** Runs one change, expects the photo hidden from the relative, then undoes it. */
  const hiddenWhile = async (change: string, undo: string, params: unknown[]) => {
    await db.query(change, params);
    await hidden('relative');
    await db.query(undo, params);
    await photo('relative').expect(200);
  };

  async function account(key: string, role: Role): Promise<string> {
    const users = module.get(UserRepository);
    const user = await users.findOrCreateByPhone(`+97798476890${String(++phoneSeq).padStart(2, '0')}`);
    await users.assignRole(user.id, role, branch);
    const session = await module.get(SessionRepository).createSession({ userId: user.id, refreshTokenHash: randomUUID(),
      devicePlatform: 'WEB', ipAddress: '127.0.0.1', userAgent: 'photo-fixture', expiresAt: new Date(Date.now() + 3600000) });
    const token = module.get(JwtService).sign({ sub: user.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM });
    accounts[key] = { id: user.id, token };
    return user.id;
  }
  async function person(key: string, userId: string): Promise<string> {
    const row = (await db.query(
      `INSERT INTO persons(branch_id,generation,birth_year_bs,is_claimed,claimed_user_id,profile_visibility)
       VALUES($1,3,2040,TRUE,$2,'VERIFIED_COMMUNITY') RETURNING id`, [branch, userId])).rows[0];
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional',$2,$3,true)", [row.id, key, `Fictional ${key}`]);
    await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [userId, row.id]);
    return row.id;
  }

  beforeAll(async () => {
    iso = await createDisposableDatabase('person_photo');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    tempStorage = fs.mkdtempSync(path.join(os.tmpdir(), 'kashyap-person-photo-'));
    process.env.STORAGE_PATH = tempStorage;
    module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    await assertDatabaseIsolation(db, iso.dbName);
    profiles = module.get(ProfileService);
    branch = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('PHOTO1','परीक्षण','Fictional photo') RETURNING id")).rows[0].id;
    ownerPerson = await person('owner', await account('owner', Role.VERIFIED_MEMBER));
    relativePerson = await person('relative', await account('relative', Role.VERIFIED_MEMBER));
    await db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')", [ownerPerson, relativePerson]);
    await account('stranger', Role.REGISTERED_USER);
    assetId = (await profiles.uploadPhoto(accounts.owner.id, 'image/png', PNG)).assetId;
  });

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
    if (tempStorage) fs.rmSync(tempStorage, { recursive: true, force: true });
    if (oldStorage === undefined) delete process.env.STORAGE_PATH;
    else process.env.STORAGE_PATH = oldStorage;
  });

  it('hides a photo that is not processed yet and serves the thumbnail once READY', async () => {
    await hidden('relative');
    expect((await detail('relative')).photoVersion).toBeUndefined();
    expect(await module.get(ImageDerivativesService).processPending()).toBe(1);

    const res = await photo('relative').expect(200);
    expect(res.headers['content-type']).toBe('image/webp');
    expect(res.headers['cache-control']).toBe('private, no-cache');
    expect(res.headers['x-content-type-options']).toBe('nosniff');
    const version = (await detail('relative')).photoVersion;
    expect(res.headers.etag).toBe(`"${version}"`);
    expect(version).not.toContain(assetId);
    await photo('relative').set('If-None-Match', res.headers.etag).expect(304);
  });

  it('puts photoVersion on relatives, tree nodes and search results only for permitted viewers', async () => {
    const version = (await detail('owner')).photoVersion;
    expect(version).toMatch(/^[0-9a-f]{16}$/);
    expect((await detail('relative', relativePerson)).parents[0].person.photoVersion).toBe(version);
    const tree = (await request(server()).get(`/genealogy/people/${relativePerson}/tree`).set(auth('relative')).expect(200)).body;
    expect(tree.ancestors[0].photoVersion).toBe(version);
    expect(tree.photoVersion).toBeUndefined();
    const search = async (who: string) => (await request(server()).get('/genealogy/search?query=Fictional owner').set(auth(who)).expect(200)).body.items;
    expect((await search('relative')).find((i: any) => i.id === ownerPerson).photoVersion).toBe(version);
    expect((await search('stranger')).some((i: any) => i.photoVersion)).toBe(false);
  });

  it('gives an upcoming birthday the photo version only while the viewer may see the photo', async () => {
    const version = (await detail('relative')).photoVersion;
    await db.query("UPDATE persons SET birth_date_ad='1983-05-10' WHERE id=$1", [ownerPerson]);
    await db.query('UPDATE user_accounts SET is_phone_verified=TRUE WHERE id=$1', [accounts.relative.id]);
    const birthdays = new BirthdayService(db, module.get(AuditOutboxRepository), module.get(KinshipReadPort), module.get(FamilyCirclesService),
      loadAppConfig({ ...process.env, BIRTHDAY_NOTIFICATIONS_ENABLED: 'true' }), () => new Date('2027-05-01T02:15:00Z'), module.get(PersonPhotoService));
    const viewer = { id: accounts.relative.id, personId: relativePerson, roles: [Role.VERIFIED_MEMBER], roleAssignments: [], branchIds: [branch] } as never;
    const owner = async () => (await birthdays.upcoming(viewer, '30')).items.find((i) => i.personId === ownerPerson)!;
    expect((await owner()).photoVersion).toBe(version);
    // The photo is taken away; the birthday itself stays.
    await db.query('UPDATE user_accounts SET avatar_asset_id=NULL WHERE id=$1', [accounts.owner.id]);
    expect(await owner()).toBeDefined();
    expect(await owner()).not.toHaveProperty('photoVersion');
    await db.query('UPDATE user_accounts SET avatar_asset_id=$2 WHERE id=$1', [accounts.owner.id, assetId]);
    await db.query('UPDATE persons SET birth_date_ad=NULL WHERE id=$1', [ownerPerson]);
  });

  it('gives chat partners, message senders and post authors the photo the viewer may see', async () => {
    const expected = { personId: ownerPerson, version: (await detail('relative')).photoVersion };
    const chat = (await request(server()).post('/chat/conversations').set(auth('relative')).send({ type: 'DIRECT', personId: ownerPerson }).expect(201)).body;
    await request(server()).post(`/chat/conversations/${chat.id}/messages`).set(auth('owner'))
      .send({ content: 'Fictional hello', clientMessageId: randomUUID() }).expect(201);
    const list = async () => (await request(server()).get('/chat/conversations').set(auth('relative')).expect(200)).body.find((c: any) => c.id === chat.id);
    const messages = async () => (await request(server()).get(`/chat/conversations/${chat.id}/messages`).set(auth('relative')).expect(200)).body;
    expect((await list()).partnerPhoto).toEqual(expected);
    expect((await messages())[0].senderPhoto).toEqual(expected);
    const post = (await db.query("INSERT INTO community_posts(author_user_id,branch_id,title,content,category,status) VALUES($1,$2,'Fictional','Fictional post','GENERAL','PUBLISHED') RETURNING id",
      [accounts.owner.id, branch])).rows[0];
    const feed = async () => (await request(server()).get('/community/posts').set(auth('relative')).expect(200)).body.find((p: any) => p.id === post.id);
    expect((await feed()).authorPhoto).toEqual(expected);

    await db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=$1", [ownerPerson]);
    expect((await list())?.partnerPhoto).toBeUndefined();
    expect((await messages())[0].senderPhoto).toBeUndefined();
    expect((await feed()).authorPhoto).toBeUndefined();
    await db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1", [ownerPerson]);
  });

  it('refuses strangers, signed-out callers and unknown people without telling them apart', async () => {
    await hidden('stranger');
    await request(server()).get(`/genealogy/people/${ownerPerson}/photo`).expect(401);
    for (const id of [relativePerson, randomUUID(), 'not-an-id']) {
      expect((await photo('relative', id).expect(404)).body.message).toBe('Photo not found');
    }
  });

  it('decides on every request, so a privacy change applies at once, also to a cached copy', async () => {
    const etag = (await photo('relative').expect(200)).headers.etag;
    await db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=$1", [ownerPerson]);
    await photo('relative').set('If-None-Match', etag).expect(404);
    await photo('owner').expect(200);
    await db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1", [ownerPerson]);
  });

  it('hides blocked, suspended, inactive, removed and minor', async () => {
    const block = [accounts.owner.id, accounts.relative.id];
    await hiddenWhile('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', 'DELETE FROM chat_blocks WHERE blocker_id=$1 AND blocked_id=$2', block);
    await hiddenWhile('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($2,$1)', 'DELETE FROM chat_blocks WHERE blocker_id=$2 AND blocked_id=$1', block);
    const user = [accounts.owner.id];
    await hiddenWhile('UPDATE user_accounts SET is_suspended=TRUE WHERE id=$1', 'UPDATE user_accounts SET is_suspended=FALSE WHERE id=$1', user);
    await hiddenWhile('UPDATE user_accounts SET is_active=FALSE WHERE id=$1', 'UPDATE user_accounts SET is_active=TRUE WHERE id=$1', user);
    await hiddenWhile('UPDATE persons SET is_archived=TRUE WHERE id=$1', 'UPDATE persons SET is_archived=FALSE WHERE id=$1', [ownerPerson]);
    await hiddenWhile('UPDATE persons SET is_minor_protected=TRUE WHERE id=$1', 'UPDATE persons SET is_minor_protected=FALSE WHERE id=$1', [ownerPerson]);
  });

  it('never serves a photo that is attached as claim evidence', async () => {
    const claim = (await db.query(
      `INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
       VALUES($1,$2,'PENDING','Fictional evidence fixture',TRUE) RETURNING id`, [relativePerson, accounts.stranger.id])).rows[0];
    await db.query("INSERT INTO claim_evidence_attachments(claim_id,media_asset_id,document_type) VALUES($1,$2,'family_photo')", [claim.id, assetId]);
    await hidden('relative');
    await hidden('owner');
    await db.query('DELETE FROM claim_evidence_attachments WHERE claim_id=$1', [claim.id]);
    await photo('relative').expect(200);
  });

  it('stops serving a removed photo', async () => {
    const etag = (await photo('relative').expect(200)).headers.etag;
    await profiles.removePhoto(accounts.owner.id);
    await photo('relative').set('If-None-Match', etag).expect(404);
    await hidden('relative');
    expect((await detail('relative')).photoVersion).toBeUndefined();
  });
});
