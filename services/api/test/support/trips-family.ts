import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { privacyApp } from './privacy-app';
import { requestQueryBudget } from '../../src/database/request-query-budget';

/** A made-up family of 60 people with accounts, posts, events, chats and notices. */
export async function tripsFamily(name: string) {
  process.env.FAMILIES_START_ENABLED = 'true';
  const f = await privacyApp(name, app => app.use(requestQueryBudget));
  const q = <T = { id: string }>(sql: string, values: unknown[] = []) => f.db.query(sql, values).then(r => r.rows as T[]);
  const person = async (first: string, gender: string, generation: number) => {
    const id = (await q(`INSERT INTO persons(gender,living_status,branch_id,generation,birth_date_ad,profile_visibility)
      VALUES($1,'LIVING',$2,$3,$4,'VERIFIED_COMMUNITY') RETURNING id`,
      [gender, f.branchId, generation + 1, `${1930 + generation * 20}-03-0${1 + generation}`]))[0].id;
    await q(`INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
      VALUES($1,'en',$2,'Fictional',$3,true)`, [id, first, `${first} Fictional`]);
    return id;
  };
  const parent = (p: string, c: string) => q(`INSERT INTO parent_links(parent_id,child_id,parent_type,confidence)
    VALUES($1,$2,'BIOLOGICAL','VERIFIED')`, [p, c]);
  const spouses = (a: string, b: string) => q(`INSERT INTO spouse_links(person_id,spouse_id,status,confidence)
    VALUES($1,$2,'CURRENT','VERIFIED')`, [a, b]);

  // Four generations: one couple, 4 children with spouses, 12 grandchildren with spouses, 26 great-grandchildren = 60.
  const people: string[] = [];
  let n = 0;
  const couple = async (generation: number) => {
    const a = await person(`Member${++n}`, 'MALE', generation), b = await person(`Member${++n}`, 'FEMALE', generation);
    people.push(a, b);
    await spouses(a, b);
    return [a, b] as const;
  };
  const children = async (of: readonly string[], child: string) => { for (const p of of) await parent(p, child); };
  const top = await couple(0);
  const second: (readonly [string, string])[] = [], third: (readonly [string, string])[] = [];
  for (let i = 0; i < 4; i++) { const c = await couple(1); await children(top, c[0]); second.push(c); }
  for (let i = 0; i < 12; i++) { const c = await couple(2); await children(second[i % 4], c[0]); third.push(c); }
  for (let i = 0; i < 26; i++) {
    const id = await person(`Member${++n}`, i % 2 ? 'FEMALE' : 'MALE', 3);
    people.push(id);
    await children(third[i % 12], id);
  }

  const userOf = async (personId: string, role: 'MEMBER' | 'ADMIN') => {
    const user = await f.account();
    await q('UPDATE user_accounts SET person_id=$2,family_photo_initialized=true WHERE id=$1', [user, personId]);
    await q('UPDATE persons SET claimed_user_id=$2,is_claimed=true WHERE id=$1', [personId, user]);
    await q(`INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'VERIFIED_MEMBER',$2)`, [user, f.branchId]);
    await q(`INSERT INTO family_memberships(account_id,family_id,person_id,role)
      SELECT $1,family_id,id,$3 FROM persons WHERE id=$2
      ON CONFLICT (account_id,family_id) DO UPDATE SET role=EXCLUDED.role,person_id=EXCLUDED.person_id`, [user, personId, role]);
    if (role === 'ADMIN') await q(`INSERT INTO user_roles(user_id,role,branch_id,family_grant) VALUES($1,'BRANCH_ADMIN',$2,true)`, [user, f.branchId]);
    return user;
  };
  const member = await userOf(third[0][0], 'MEMBER');
  const admin = await userOf(second[0][0], 'ADMIN');
  const others: { user: string; person: string }[] = [];
  for (const p of [second[1][0], second[2][0], third[1][0], third[2][0], third[4][0], third[5][0], third[8][0], third[0][1]]) {
    others.push({ user: await userOf(p, 'MEMBER'), person: p });
  }

  for (let i = 0; i < 15; i++) {
    const post = (await q(`INSERT INTO community_posts(author_user_id,title,content,category,status,audience)
      VALUES($1,$2,'Fictional content','DISCUSSION','PUBLISHED','EVERYONE') RETURNING id`, [others[i % 8].user, `Fictional post ${i}`]))[0].id;
    for (let c = 0; c < 3; c++) await q('INSERT INTO community_comments(post_id,author_user_id,content) VALUES($1,$2,$3)', [post, others[(i + c + 1) % 8].user, 'Fictional comment']);
  }
  let event = '';
  for (let i = 0; i < 10; i++) {
    event = (await q(`INSERT INTO calendar_events(host_user_id,title,event_type,audience_scope,is_public,starts_at)
      VALUES($1,$2,'GENERAL_EVENT','PUBLIC',true,NOW() + make_interval(days => $3)) RETURNING id`,
      [i % 3 === 0 ? member : others[i % 8].user, `Fictional event ${i}`, i + 2]))[0].id;
    await q(`INSERT INTO event_invitations(event_id,invited_user_id) VALUES($1,$2),($1,$3) ON CONFLICT DO NOTHING`, [event, member, admin]);
  }

  const tokens = { member: await f.token(member), admin: await f.token(admin) };
  const otherTokens: string[] = [];
  for (const other of others) otherTokens.push(await f.token(other.user));
  const server = f.app.getHttpServer();
  const post = async (token: string, path: string, body: object) => {
    const response = await request(server).post(path).set('Authorization', `Bearer ${token}`).send(body);
    if (response.status >= 300) throw new Error(`fixture ${path}: ${response.status} ${response.body?.errorCode ?? response.body?.message}`);
    return response.body as { id: string };
  };
  let chat = '';
  for (let i = 0; i < 4; i++) {
    const { id } = await post(tokens.member, '/chat/conversations', { type: 'DIRECT', personId: others[i].person });
    for (let m = 0; m < 4; m++) await post(m % 2 ? tokens.member : otherTokens[i], `/chat/conversations/${id}/messages`, { content: `Fictional line ${m}`, clientMessageId: randomUUID() });
  }
  const group = await post(tokens.member, '/chat/conversations', { type: 'GROUP', title: 'Made-up group', memberPersonIds: [others[4].person, others[5].person, third[0][0] === others[6].person ? others[7].person : others[6].person] });
  chat = group.id;
  for (let m = 0; m < 20; m++) await post(m % 3 ? otherTokens[4] : tokens.member, `/chat/conversations/${chat}/messages`, { content: `Fictional group line ${m}`, clientMessageId: randomUUID() });

  return { ...f, tokens, ids: { member: third[0][0], relative: third[3][0], chat, event }, people };
}
