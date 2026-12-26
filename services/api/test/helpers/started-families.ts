import { ValidationPipe } from '@nestjs/common';
import { ThrottlerStorage } from '@nestjs/throttler';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { familyFixture, FamilyFixture } from './family-fixture';

/**
 * Families started through the app itself, on a disposable database, next to the first family. Every name is
 * made up; family A's carry "Zal", so an answer that holds it shows something of family A.
 */
export type Who = { userId: string; token: string; personId: string };
type Method = 'get' | 'post' | 'put' | 'patch' | 'delete';

export async function startedFamilies(dbName: string) {
  const before = process.env.FAMILIES_START_ENABLED;
  process.env.FAMILIES_START_ENABLED = 'true';
  const f: FamilyFixture = await familyFixture(dbName);
  f.app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
  const { db } = f;
  // Every request of the tests comes from one address; the limits per address are not what is tested here.
  jest.spyOn(f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
    .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });

  const call = (who: { token: string }, method: Method, url: string, body?: object) => {
    const asked = request(f.app.getHttpServer())[method](url);
    return (who.token ? asked.set('Authorization', `Bearer ${who.token}`) : asked).send(body);
  };
  const must = async (who: { token: string }, method: Method, url: string, body?: object) => {
    const res = await call(who, method, url, body);
    if (res.status >= 300) throw new Error(`${method} ${url} answered ${res.status}: ${JSON.stringify(res.body)}`);
    return res.body;
  };

  /** Signed in, details filled in, in no family. */
  const newcomer = async (name: string, born = '1980-01-01', gender = 'MALE'): Promise<Who> => {
    const userId = await f.account(
      { personalProfile: { fullName: name, nameLanguage: 'en', birthDate: { calendar: 'AD', value: born }, gender } }, Role.REGISTERED_USER);
    return { userId, personId: '', token: await f.token(userId) };
  };

  const start = async (name: string, familyName = `${name} family`) => {
    const who = await newcomer(name);
    const family = await must(who, 'post', '/families', { clientRequestId: randomUUID(), nameEnglish: familyName });
    who.personId = family.personId;
    return { who, family: family.familyId as string, branch: (await db.query('SELECT branch_id FROM persons WHERE id=$1', [family.personId])).rows[0].branch_id as string };
  };

  /** A person of a family, put there directly. */
  const person = async (branch: string, name: string, born = '1980-01-01', gender = 'MALE') => {
    const id = (await db.query(
      `INSERT INTO persons (gender, living_status, branch_id, family_id, birth_date_ad, profile_visibility, version)
       SELECT $1, 'LIVING', b.id, b.family_id, $3, 'VERIFIED_COMMUNITY', 1 FROM branches b WHERE b.id = $2 RETURNING id`,
      [gender, branch, born])).rows[0].id as string;
    await db.query("INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary) VALUES ($1,'en',$2,'',$2,TRUE)", [id, name]);
    return id;
  };
  const parent = (a: string, b: string) => db.query(
    "INSERT INTO parent_links (parent_id, child_id, confidence, family_id) SELECT $1, $2, 'VERIFIED', family_id FROM persons WHERE id = $1", [a, b]);

  /** A second account that has joined a family, as after an approved claim. */
  const member = async (branch: string, name: string, born = '1980-01-01'): Promise<Who> => {
    const who = await newcomer(name, born);
    who.personId = await person(branch, name, born);
    await f.link(who.userId, who.personId);
    await db.query("INSERT INTO family_memberships (account_id, family_id, person_id) SELECT $1, family_id, id FROM persons WHERE id = $2", [who.userId, who.personId]);
    await db.query('INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)', [who.userId, Role.VERIFIED_MEMBER, branch]);
    return who;
  };

  const close = async () => {
    await f.close();
    if (before === undefined) delete process.env.FAMILIES_START_ENABLED;
    else process.env.FAMILIES_START_ENABLED = before;
  };
  return { f, db, call, must, newcomer, start, person, parent, member, close };
}

export type StartedFamilies = Awaited<ReturnType<typeof startedFamilies>>;
