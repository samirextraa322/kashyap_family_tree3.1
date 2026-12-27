import { ValidationPipe } from '@nestjs/common';
import { randomUUID } from 'crypto';
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { startMembership } from '../../src/database/repositories/families';
import { ImageDerivativesService } from '../../src/media/image-derivatives.service';
import { familyFixture, FamilyFixture, Member } from './family-fixture';

/**
 * Two made-up families that have nothing to do with each other, on one disposable database. Family B must never be
 * put anywhere else. Everything of family A carries a word that starts with "Zal", so an answer that holds such a
 * word, or an id of family A, shows something of family A. No name here is anybody's.
 */
const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
const DAY = 86_400_000;
const inDays = (days: number) => new Date(Date.now() + days * DAY).toISOString();

export type Reader = Member & { token: string };
type Method = 'get' | 'post' | 'put' | 'patch' | 'delete';

export async function twoFamilies(dbName: string) {
  const storage = fs.mkdtempSync(path.join(os.tmpdir(), 'two-families-'));
  const settings: Record<string, string> = {
    FAMILY_DISTANT_JOIN_ENABLED: 'true', STORAGE_PATH: storage, RELATIVE_INVITES_ENABLED: 'true', SHRADDHA_REMINDERS_ENABLED: 'true', ALLOW_SIMULATED_NOTIFICATIONS: 'true',
    ACCESS_INVITE_HASH_KEY: 'isolated-two-families-key-32-bytes',
  };
  const before = Object.keys(settings).map((key) => [key, process.env[key]] as const);
  Object.assign(process.env, settings);
  const f: FamilyFixture = await familyFixture(dbName);
  f.app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
  const { db } = f;
  const id = async (sql: string, params: unknown[] = []) => (await db.query(sql, params)).rows[0].id as string;

  /** Without a token: somebody who is not signed in. */
  const call = (who: { token: string }, method: Method, url: string, body?: object) => {
    const asked = request(f.app.getHttpServer())[method](url);
    return (who.token ? asked.set('Authorization', `Bearer ${who.token}`) : asked).send(body);
  };
  /** For what the fixture needs to succeed. */
  const must = async (who: Reader, method: Method, url: string, body?: object) => {
    const res = await call(who, method, url, body);
    if (res.status >= 300) throw new Error(`${method} ${url} answered ${res.status}: ${JSON.stringify(res.body)}`);
    return res.body;
  };

  // ---- Family B: no gotra, another surname, no Super Admin and no Central Admin.
  const familyB = await id("INSERT INTO families(name_english) VALUES('Bemba Madeup-Rai family') RETURNING id");
  const branchB = await id("INSERT INTO branches(code,name_nepali,name_english,family_id) VALUES('B-FAM2','अर्को काल्पनिक','Other Fictional Branch',$1) RETURNING id", [familyB]);
  const personB = async (name: string, gender = 'MALE', living = 'LIVING') => {
    const made = await id(`INSERT INTO persons(gender,living_status,branch_id,family_id,generation,birth_date_ad,profile_visibility,version)
      VALUES($1,$2,$3,$4,3,'1980-01-01','VERIFIED_COMMUNITY',1) RETURNING id`, [gender, living, branchB, familyB]);
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Madeup-Rai',$3,TRUE)", [made, name, `${name} Madeup-Rai`]);
    return made;
  };
  const parentB = (parent: string, child: string) =>
    db.query("INSERT INTO parent_links(parent_id,child_id,confidence,family_id) VALUES($1,$2,'VERIFIED',$3)", [parent, child, familyB]);
  const spousesB = (a: string, b: string) =>
    db.query("INSERT INTO spouse_links(person_id,spouse_id,status,confidence,family_id) VALUES($1,$2,'CURRENT','VERIFIED',$3)", [a, b, familyB]);
  const people: Record<string, string> = {};
  for (const [name, gender, living] of [['Bemgrand', 'MALE', 'DECEASED'], ['Bemgran', 'FEMALE'], ['Bemowner', 'MALE'], ['Bemwife', 'FEMALE'], ['Bemmember', 'FEMALE'],
    ['Bemsecond', 'MALE'], ['Bemson', 'MALE'], ['Bemuncle', 'MALE'], ['Bemaunt', 'FEMALE'], ['Bemcousin', 'FEMALE']] as const) {
    people[name] = await personB(name, gender, living);
  }
  await spousesB(people.Bemgrand, people.Bemgran);
  await spousesB(people.Bemowner, people.Bemwife);
  await spousesB(people.Bemuncle, people.Bemaunt);
  for (const [parent, child] of [['Bemgrand', 'Bemowner'], ['Bemgran', 'Bemowner'], ['Bemgrand', 'Bemuncle'], ['Bemowner', 'Bemmember'], ['Bemwife', 'Bemmember'],
    ['Bemowner', 'Bemsecond'], ['Bemowner', 'Bemson'], ['Bemuncle', 'Bemcousin']]) await parentB(people[parent], people[child]);
  const inFamilyB = async (name: string, role: Role): Promise<Reader> => {
    const userId = await f.account({ personalProfile: { fullName: `${name} Madeup-Rai`, nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1980-01-01' } } }, Role.REGISTERED_USER);
    await db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [userId, role, branchB]);
    await f.link(userId, people[name]);
    await startMembership(db, userId, people[name]);
    return { userId, personId: people[name], token: await f.token(userId) };
  };
  // The most a person can be today without reaching the whole app: the admin of the family's only branch.
  const owner = await inFamilyB('Bemowner', Role.BRANCH_ADMIN);
  await db.query("UPDATE family_memberships SET role='OWNER' WHERE account_id=$1", [owner.userId]);
  await db.query('UPDATE families SET created_by=$1 WHERE id=$2', [owner.userId, familyB]);
  const member = await inFamilyB('Bemmember', Role.VERIFIED_MEMBER);
  const second = await inFamilyB('Bemsecond', Role.VERIFIED_MEMBER);
  /** Signed in and let in by family B's member, but not joined to anybody yet. */
  const newcomerB = async (name = 'Bemnew'): Promise<Reader> => {
    const userId = await f.account({ personalProfile: { fullName: `${name} Madeup-Rai`, nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1990-01-01' } } }, Role.REGISTERED_USER);
    await db.query(`INSERT INTO access_invites(destination_hash,destination_hint,channel,issuer_kind,issuer_account_id,issuer_person_id,status,expires_at,used_by,used_at,family_id)
      VALUES($1,'+977******','sms','member',$2,$3,'used',NOW()+INTERVAL '10 days',$4,NOW(),$5)`, [randomUUID().replace(/-/g, '').repeat(2), member.userId, member.personId, userId, familyB]);
    return { userId, personId: '', token: await f.token(userId) };
  };
  const B = { family: familyB, branch: branchB, people, owner, member, second, newcomer: newcomerB };

  // ---- Family A: the first family, with something of everything.
  await db.query("UPDATE branches SET name_english='ZalBranch', name_nepali='ZalBranchNe', mool_ghar='ZalVillage', kuldevata='ZalShrine', code='ZALCODE' WHERE id=$1", [f.branchId]);
  const inFamilyA = async (name: string, opts: Parameters<FamilyFixture['person']>[1] = {}): Promise<Reader> => {
    const made = await f.member(`${name} Zalkul`, opts);
    await startMembership(db, made.userId, made.personId);
    return { ...made, token: await f.token(made.userId) };
  };
  const grandfather = await f.person('ZalGrandfather Zalkul', { living: 'DECEASED', birth: '1920-01-01' });
  const father = await f.person('ZalFather Zalkul', { birth: '1955-01-01' });
  const asha = await inFamilyA('ZalAsha', { gender: 'FEMALE' });
  const bina = await inFamilyA('ZalBina', { gender: 'FEMALE' });
  const chief = await inFamilyA('ZalChief');
  const open = [await inFamilyA('ZalOpen', { visibility: 'PUBLIC' }), await inFamilyA('ZalOpenTwo', { visibility: 'PUBLIC' }), await inFamilyA('ZalOpenThree', { visibility: 'PUBLIC' })];
  await f.parent(grandfather, father);
  await f.parent(father, asha.personId);
  await f.parent(father, bina.personId);
  await db.query('UPDATE user_roles SET role=$2, branch_id=NULL WHERE user_id=$1', [chief.userId, Role.SUPER_ADMIN]);
  await startMembership(db, chief.userId, chief.personId);
  await db.query("UPDATE persons SET gotra='ZalGotra', gotra_checked_at=NOW(), current_address='ZalStreet', occupation='ZalWork' WHERE id=ANY($1)", [[grandfather, father, asha.personId, bina.personId, ...open.map((o) => o.personId)]]);

  const ids: Record<string, string> = {};
  const publish = async (post: string) => {
    const { version } = (await db.query('SELECT version FROM community_posts WHERE id=$1', [post])).rows[0];
    await must(chief, 'post', `/community/posts/${post}/moderate`, { decision: 'PUBLISHED', version, notes: 'Fictional check' });
  };
  const post = async (title: string, extra: object = {}) => {
    const made = (await must(asha, 'post', '/community/posts', { title, content: `${title} content`, category: 'DISCUSSION', ...extra })).id as string;
    ids[title] = made;
    return made;
  };
  const everyone = await post('ZalPostEveryone');
  const { version } = (await db.query('SELECT version FROM community_posts WHERE id=$1', [everyone])).rows[0];
  ids.ZalPostPicture = (await must(asha, 'post', `/community/posts/${everyone}/media`, { version, reason: 'Fictional picture', clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: PNG })).assetId;
  await post('ZalPostRelatives', { audience: 'RELATIVES' });
  await post('ZalPostBranch', { branchId: f.branchId });
  await f.moduleRef.get(ImageDerivativesService).processPending(10);
  for (const title of ['ZalPostEveryone', 'ZalPostRelatives', 'ZalPostBranch']) await publish(ids[title]);
  for (const title of ['ZalPostEveryone', 'ZalPostRelatives']) await must(bina, 'post', `/community/posts/${ids[title]}/comments`, { content: `ZalComment on ${title}` });
  await must(bina, 'put', `/community/posts/${everyone}/like`, { liked: true });

  for (const [title, audienceScope, extra] of [['ZalEventPublic', 'PUBLIC', {}], ['ZalEventEveryone', 'COMMUNITY', {}], ['ZalEventBranch', 'BRANCH', { branchId: f.branchId }],
    ['ZalEventFamily', 'IMMEDIATE_FAMILY', {}], ['ZalEventInvited', 'INVITED_ONLY', { invitedUserIds: [bina.userId] }]] as const) {
    // Only a main admin may write an event for the public or a branch.
    const host = audienceScope === 'PUBLIC' || audienceScope === 'BRANCH' ? chief : asha;
    ids[title] = (await must(host, 'post', '/calendar/events', { title, description: `${title} details`, location: 'ZalPlace', eventType: 'GENERAL_EVENT', audienceScope, startsAt: inDays(5), reminderOffsets: [], ...extra })).id;
  }
  ids.ZalEventPicture = (await must(asha, 'post', `/calendar/events/${ids.ZalEventEveryone}/photos`, { clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: PNG })).id;

  ids.ZalChatDirect = (await must(asha, 'post', '/chat/conversations', { type: 'DIRECT', personId: bina.personId })).id;
  ids.ZalChatGroup = (await must(asha, 'post', '/chat/conversations', { type: 'GROUP', title: 'ZalChatGroup', memberPersonIds: [bina.personId] })).id;
  ids.ZalMessage = (await must(asha, 'post', `/chat/conversations/${ids.ZalChatDirect}/messages`, { content: 'ZalMessage', clientMessageId: randomUUID() })).id;
  ids.ZalAnswer = (await must(bina, 'post', `/chat/conversations/${ids.ZalChatDirect}/messages`, { content: 'ZalStory', clientMessageId: randomUUID() })).id;
  ids.ZalChatPicture = (await must(asha, 'post', `/chat/conversations/${ids.ZalChatGroup}/attachments`, { content: 'ZalChatPicture', clientMessageId: randomUUID(), mimeType: 'image/png', dataBase64: PNG })).id;

  for (const [title, scope, extra] of [['ZalNoticeAll', 'ALL', {}], ['ZalNoticeGeneration', 'GENERATION', { generation: 3 }], ['ZalNoticeBranch', 'BRANCH', { branchId: f.branchId }]] as const) {
    ids[title] = (await must(chief, 'post', '/notifications/broadcasts', { requestId: randomUUID(), title, body: `${title} body`, scope, ...extra })).id;
  }

  const roots = async (title: string, topic: string, scope: string) => {
    ids[title] = (await must(asha, 'post', '/our-roots/texts', { topic, text: title, toldBy: 'ZalTeller', scope })).id;
    const d = await must(chief, 'get', `/cultural/content/documents/${ids[title]}`);
    await must(chief, 'post', `/cultural/content/documents/${ids[title]}/transition`, { version: d.version, revision: d.revision.revision, action: 'APPROVE' });
  };
  await roots('ZalTextBranch', 'VILLAGE', 'BRANCH');
  await roots('ZalTextGotra', 'KULDEVTA', 'GOTRA');

  ids.ZalArticle = await id('INSERT INTO cultural_documents(slug) VALUES($1) RETURNING id', ['zal-article']);
  await db.query(`INSERT INTO cultural_revisions(document_id,revision,state,author_id,reviewer_id,approved_by,approved_at,published_at,title_nepali,title_english,content_nepali,category,provenance)
    VALUES($1,1,'PUBLISHED',$2,$3,$4,now(),now(),'ZalArticle','ZalArticle','ZalArticle text','HISTORY','Made-up source')`, [ids.ZalArticle, asha.userId, bina.userId, chief.userId]);
  await db.query('UPDATE cultural_documents SET published_revision=1 WHERE id=$1', [ids.ZalArticle]);
  ids.ZalOldArticle = await id("INSERT INTO cultural_articles(slug,title_nepali,content_nepali,category,lifecycle_state,published_at) VALUES('zal-old','ZalOldArticle','ZalOldArticle','HISTORY','PUBLISHED',NOW()) RETURNING id");
  // The only question there is, so it is this week's: family A's admin has rewritten the list.
  await db.query('DELETE FROM cultural_weekly_questions');
  ids.ZalQuestion = await id("INSERT INTO cultural_weekly_questions(sort_order,text_nepali,text_english) VALUES(1,'ZalQuestion','ZalQuestion') RETURNING id");
  ids.ZalStory = await id(`INSERT INTO elder_question_answers(question_id,question_message_id,answer_message_id,conversation_id,elder_user_id,elder_person_id,asker_user_id,audience,kept_at)
    VALUES($1,$2,$3,$4,$5,$6,$7,'RELATIVES',NOW()) RETURNING id`, [ids.ZalQuestion, ids.ZalMessage, ids.ZalAnswer, ids.ZalChatDirect, bina.userId, bina.personId, asha.userId]);

  for (const home of open) {
    ids.ZalHome = await id(`INSERT INTO household_locations(owner_user_id,person_id,branch_id,title,district,municipality,approx_latitude,approx_longitude,visibility,map_consent,status)
      VALUES($1,$2,$3,'ZalHome','ZalDistrict','ZalTown',28.2,83.9,'PUBLIC_AGGREGATE',TRUE,'APPROVED') RETURNING id`, [home.userId, home.personId, f.branchId]);
  }

  ids.ZalAsked = (await must(asha, 'post', '/change-requests', { type: 'ADD_CHILD', targetPersonId: asha.personId, reason: 'ZalReason', proposedChanges: { primaryNameEnglish: 'ZalAsked Zalkul' } })).id;
  ids.ZalClaim = await id("INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth) VALUES($1,$2,'PENDING_TIER1','ZalClaim',TRUE) RETURNING id",
    [father, await f.account(null, Role.REGISTERED_USER)]);
  await db.query('INSERT INTO shraddha_people(person_id,remember) VALUES($1,TRUE)', [grandfather]);
  ids.ZalRemembered = await id("INSERT INTO shraddha_days(person_id,year_bs,calendar,date_ad,place,audience,entered_by) VALUES($1,2083,'AD',(NOW()+INTERVAL '4 days')::date,'ZalRiver','RELATIVES',$2) RETURNING id", [grandfather, asha.userId]);
  await db.query("INSERT INTO person_memorials(person_id,created_from_change_request_id,biography) VALUES($1,$2,'ZalMemorial')", [grandfather, ids.ZalAsked]);
  const pair = [father, grandfather].sort();
  ids.ZalDuplicate = await id("INSERT INTO duplicate_candidates(person_a_id,person_b_id,confidence_score,detection_signals) VALUES($1,$2,0.8,'{}') RETURNING id", pair);
  const invited = { channel: 'sms', destination: '+9779841999001' };
  ids.ZalInvite = (await must(asha, 'post', '/auth/access-invites', invited)).id;
  await f.moduleRef.get(ImageDerivativesService).processPending(10);
  await db.query("UPDATE persons SET birth_date_ad=(NOW()+INTERVAL '2 days' - INTERVAL '70 years')::date WHERE id=$1", [father]);

  const familyA: string = (await db.query('SELECT family_id FROM persons WHERE id=$1', [chief.personId])).rows[0].family_id;
  await db.query("UPDATE family_memberships SET role='OWNER' WHERE account_id=$1 AND family_id=$2", [chief.userId, familyA]);
  const waitingAccount = await f.account(null, Role.REGISTERED_USER);
  ids.ZalUnplaced = await id(`INSERT INTO unplaced_memberships(account_id,family_id,inviter_user_id,inviter_person_id,status)
    VALUES($1,$2,$3,$4,'WAITING') RETURNING id`, [waitingAccount, familyA, chief.userId, chief.personId]);
  const approvedClaim = await id(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
    VALUES($1,$2,'APPROVED','ZalAloneClaim',TRUE) RETURNING id`, [open[0].personId, open[0].userId]);
  ids.ZalAloneDecision = await id(`INSERT INTO sole_admin_decisions(family_id,claim_id,account_id,person_id,decided_by)
    VALUES($1,$2,$3,$4,$5) RETURNING id`, [familyA, approvedClaim, open[0].userId, open[0].personId, chief.userId]);

  const A = { family: familyA, branch: f.branchId, grandfather, father, asha, bina, chief, open: open[0], invited, ids };
  const labels = new Map<string, string>([
    [A.branch, 'ZalBranch'], [grandfather, 'ZalGrandfather'], [father, 'ZalFather'], [asha.personId, 'ZalAsha'], [bina.personId, 'ZalBina'], [chief.personId, 'ZalChief'],
    [open[0].personId, 'ZalOpen'], [open[1].personId, 'ZalOpenTwo'], [open[2].personId, 'ZalOpenThree'],
    ...[asha, bina, chief, ...open].map((r): [string, string] => [r.userId, 'an account of family A']),
    ...Object.entries(ids).map(([label, value]): [string, string] => [value, label]),
  ]);
  /** What of family A an answer shows. An id that was in the question is no news. */
  const seenIn = (text: string, asked = ''): string[] => {
    const found = new Set((text.match(/Zal[A-Z]\w*/g) ?? []).filter((word) => !asked.includes(word)));
    for (const [value, label] of labels) if (text.includes(value) && !asked.includes(value)) found.add(label);
    return [...found].sort();
  };

  const close = async () => {
    await f.close();
    fs.rmSync(storage, { recursive: true, force: true });
    for (const [key, value] of before) if (value === undefined) delete process.env[key]; else process.env[key] = value;
  };
  return { f, db, app: f.app, call, must, id, A, B, planted: [...new Set(labels.values()), 'ZalComment', 'ZalMemorial', 'ZalRiver', 'ZalStreet', 'ZalWork', 'ZalVillage', 'ZalShrine', 'ZalGotra'], seenIn, close };
}

export type TwoFamilies = Awaited<ReturnType<typeof twoFamilies>>;
