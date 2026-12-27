import { randomUUID } from 'crypto';
import { ValidationPipe } from '@nestjs/common';
import { ThrottlerStorage } from '@nestjs/throttler';
import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { startMembership, syncFamilyAdminRoles } from '../../src/database/repositories/families';
import { familyFixture, FamilyFixture } from './family-fixture';

/**
 * One made-up family with two branches, on a disposable database. Nothing here is anybody's.
 *
 *   Topgrand + Topgran (shared ancestors)
 *     ├─ Harka (first ancestor of the Pokhara branch) ─ Pokowner, Poksis;  Pokowner + Pokwife ─ Pokchild
 *     ├─ Dambar (first ancestor of the Dharan branch) ─ Prvadmin, Prvtwo, Prvasha, Prvuncle;  Prvuncle ─ Prvcousin
 *     └─ Narayan (in no branch) ─ Kamal, Maina
 *   Prvasha (Dharan) is married to Kamal: Kamal's household is the connected one.
 *
 * Words starting "Prv" are the people of the branch that is made private and everything they write.
 * The first family (the fixture's own) is "another family".
 */
export type Who = { userId: string; personId: string; token: string };
type Method = 'get' | 'post' | 'put' | 'patch' | 'delete';

export async function branchFamily(dbName: string) {
  const before = process.env.FAMILY_BRANCHES_ENABLED;
  process.env.FAMILY_BRANCHES_ENABLED = 'true';
  const f: FamilyFixture = await familyFixture(dbName);
  f.app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
  jest.spyOn(f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
    .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });
  const { db } = f;
  const id = async (sql: string, params: unknown[] = []) => (await db.query(sql, params)).rows[0].id as string;
  const call = (who: { token: string }, method: Method, url: string, body?: object) => {
    const asked = request(f.app.getHttpServer())[method](url);
    return (who.token ? asked.set('Authorization', `Bearer ${who.token}`) : asked).send(body);
  };
  const must = async (who: Who, method: Method, url: string, body?: object) => {
    const res = await call(who, method, url, body);
    if (res.status >= 300) throw new Error(`${method} ${url} answered ${res.status}: ${JSON.stringify(res.body)}`);
    return res.body;
  };

  const family = await id("INSERT INTO families(name_english) VALUES('Dorvan family') RETURNING id");
  const branch = await id("INSERT INTO branches(code,name_nepali,name_english,family_id) VALUES('B-DORVAN','काल्पनिक','Dorvan records',$1) RETURNING id", [family]);
  const p: Record<string, string> = {};
  const person = async (name: string, gender = 'MALE', living = 'LIVING', born = '1980-01-01') => {
    p[name] = await id(`INSERT INTO persons(gender,living_status,branch_id,family_id,generation,birth_date_ad,profile_visibility,version)
      VALUES($1,$2,$3,$4,3,$5,'VERIFIED_COMMUNITY',1) RETURNING id`, [gender, living, branch, family, born]);
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Madeup',$3,TRUE)", [p[name], name, `${name} Madeup`]);
    return p[name];
  };
  const parent = (a: string, b: string) => db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$3)", [p[a], p[b], family]);
  const marry = (a: string, b: string) => db.query("INSERT INTO spouse_links(person_id,spouse_id,status,confidence,family_id) VALUES($1,$2,'CURRENT','VERIFIED',$3)", [p[a], p[b], family]);
  for (const name of ['Topgrand', 'Harka', 'Dambar']) await person(name, 'MALE', 'DECEASED', '1920-01-01');
  await person('Topgran', 'FEMALE', 'DECEASED', '1922-01-01');
  for (const [name, gender] of [['Narayan', 'MALE'], ['Pokowner', 'MALE'], ['Poksis', 'FEMALE'], ['Pokwife', 'FEMALE'], ['Pokchild', 'MALE'],
    ['Prvadmin', 'MALE'], ['Prvtwo', 'FEMALE'], ['Prvasha', 'FEMALE'], ['Prvuncle', 'MALE'], ['Prvcousin', 'FEMALE'], ['Kamal', 'MALE'], ['Maina', 'FEMALE']]) await person(name, gender);
  await marry('Topgrand', 'Topgran');
  await marry('Pokowner', 'Pokwife');
  await marry('Prvasha', 'Kamal');
  for (const [a, b] of [['Topgrand', 'Harka'], ['Topgran', 'Harka'], ['Topgrand', 'Dambar'], ['Topgran', 'Dambar'], ['Topgrand', 'Narayan'], ['Topgran', 'Narayan'],
    ['Harka', 'Pokowner'], ['Harka', 'Poksis'], ['Pokowner', 'Pokchild'], ['Pokwife', 'Pokchild'],
    ['Dambar', 'Prvadmin'], ['Dambar', 'Prvtwo'], ['Dambar', 'Prvasha'], ['Dambar', 'Prvuncle'], ['Prvuncle', 'Prvcousin'],
    ['Narayan', 'Kamal'], ['Narayan', 'Maina']]) await parent(a, b);

  const signIn = async (name: string): Promise<Who> => {
    const userId = await f.account({ personalProfile: { fullName: `${name} Madeup`, nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1980-01-01' } } }, Role.REGISTERED_USER);
    await db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [userId, Role.VERIFIED_MEMBER, branch]);
    await f.link(userId, p[name]);
    await startMembership(db, userId, p[name]);
    return { userId, personId: p[name], token: await f.token(userId) };
  };
  const who: Record<string, Who> = {};
  for (const name of ['Pokowner', 'Poksis', 'Prvadmin', 'Prvtwo', 'Prvasha', 'Prvcousin', 'Kamal', 'Maina']) who[name] = await signIn(name);
  await db.query("UPDATE family_memberships SET role='OWNER' WHERE account_id=$1", [who.Pokowner.userId]);
  await syncFamilyAdminRoles(db, who.Pokowner.userId, family);

  /** A member of the first family, which has nothing to do with this one. */
  const outsider = await f.member('Zaloutsider Fictional');
  await startMembership(db, outsider.userId, outsider.personId);
  who.outsider = { ...outsider, token: await f.token(outsider.userId) };

  const make = (name: string, ancestor: string, admins: string[] = []) => must(who.Pokowner, 'post', `/families/${family}/branches`, {
    personId: p[ancestor], nameEnglish: name, adminPersonIds: admins.map((a) => p[a]),
  });
  /** Pokhara and Dharan, as the owner makes them. */
  const branches = async () => ({
    pokhara: (await make('Pokhara branch', 'Harka')).branchId as string,
    dharan: (await make('Dharan branch', 'Dambar')).branchId as string,
  });
  const names = (ids: readonly string[]) => ids.map((value) => Object.keys(p).find((name) => p[name] === value) ?? value).sort();

  const close = async () => {
    await f.close();
    if (before === undefined) delete process.env.FAMILY_BRANCHES_ENABLED; else process.env.FAMILY_BRANCHES_ENABLED = before;
  };
  return { f, db, app: f.app, call, must, id, family, branch, p, who, person, parent, marry, signIn, make, branches, names, randomUUID, close };
}

export type BranchFamily = Awaited<ReturnType<typeof branchFamily>>;
