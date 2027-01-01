import * as request from 'supertest';
import { startedFamilies, StartedFamilies } from './helpers/started-families';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';

describe('TARGET-78 a notice about a household branch leads to that branch', () => {
  let t: BranchFamily;
  let pokhara: string;
  let dharan: string;

  /** The notice as the server sends it: its line in the list and the answer to a tap on the phone. */
  const send = async (who: Who, action: string, branchId: string) => {
    const record = (await t.db.query(
      `SELECT * FROM audit_outbox WHERE action=$1 AND entity_id=$2 AND new_value->'recipientIds' ? $3 ORDER BY created_at DESC LIMIT 1`,
      [action, branchId, who.userId])).rows[0];
    await t.f.app.get(NotificationDispatcherService).processRecord(record);
    return { outbox: record.id as string, delivery: await push(who, record.id, action) };
  };
  const push = async (who: Who, outbox: string, action: string) => (await t.db.query(
    `INSERT INTO notification_dispatches(outbox_id,recipient_user_id,channel,event_type,payload,delivery_status)
     VALUES($1,$2,'PUSH',$3,'{}','SENT') ON CONFLICT DO NOTHING RETURNING id`, [outbox, who.userId, action])).rows[0]?.id as string ?? outbox;
  /** A notice written by hand, for recipients and sources that the app itself would never pair. */
  const forged = async (who: Who, action: string, entityType: string, entityId: string) => {
    const outbox = await t.id(`INSERT INTO audit_outbox(action,entity_type,entity_id,actor_id,status,notification_status,new_value)
      VALUES($1,$2,$3,$4,'PENDING','PENDING','{}') RETURNING id`, [action, entityType, entityId, t.who.Pokowner.userId]);
    await t.db.query(`INSERT INTO notification_inbox(outbox_id,recipient_user_id,category,action,message,destination)
      VALUES($1,$2,'WORKFLOW',$3,'A made-up notice','/family')`, [outbox, who.userId, action]);
    return { outbox, delivery: await push(who, outbox, action) };
  };
  const line = async (who: Who, outbox: string) => {
    const list = await t.must(who, 'get', '/notifications?limit=50');
    const id = (await t.db.query('SELECT id FROM notification_inbox WHERE outbox_id=$1 AND recipient_user_id=$2', [outbox, who.userId])).rows[0].id;
    return list.items.find((item: { id: string }) => item.id === id);
  };
  const target = (who: Who, delivery: string) => t.must(who, 'get', `/notifications/deliveries/${delivery}/target`);
  const exact = (id: string) => ({ kind: 'branch', id, familyId: t.family });
  const neutral = async (who: Who, sent: { outbox: string; delivery: string }, branchId: string) => {
    const item = await line(who, sent.outbox);
    expect(item.destination).toBe('/family');
    expect(item).not.toHaveProperty('branch');
    const answer = await target(who, sent.delivery);
    expect(answer).toEqual({ kind: 'family' });
    for (const said of [JSON.stringify(item), JSON.stringify(answer)]) {
      expect(said).not.toContain(branchId);
      expect(said).not.toMatch(/Pokhara|Dharan|Prv/);
    }
  };

  beforeAll(async () => {
    t = await branchFamily('target_78');
    ({ pokhara, dharan } = await t.branches());
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvadmin });
  }, 240000);
  afterAll(async () => { await t?.close(); });

  it('the person made an admin is led to that branch, and an older app still to My family', async () => {
    const sent = await send(t.who.Prvadmin, 'FAMILY_BRANCH_ADMIN_ADDED', dharan);
    const item = await line(t.who.Prvadmin, sent.outbox);
    expect(item.destination).toBe('/family');
    expect(item.branch).toEqual(exact(dharan));
    expect(await target(t.who.Prvadmin, sent.delivery)).toEqual({ kind: 'family', branch: exact(dharan) });
    await t.must(t.who.Prvadmin, 'get', `/family-branches/${dharan}`);
  });

  it('a private branch: the owner outside it gets the id alone, as the branch page itself allows', async () => {
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
    const sent = await send(t.who.Pokowner, 'FAMILY_BRANCH_PRIVATE', dharan);
    const item = await line(t.who.Pokowner, sent.outbox);
    expect(item.branch).toEqual(exact(dharan));
    expect(JSON.stringify(item)).not.toMatch(/Dharan|Prv/);
    await t.must(t.who.Pokowner, 'get', `/family-branches/${dharan}`);
  });

  it('a notice of another kind, or one that names no branch, stays as it was', async () => {
    await neutral(t.who.Maina, await forged(t.who.Maina, 'FAMILY_ADMIN_ADDED', 'FAMILY_BRANCH', pokhara), pokhara);
    await neutral(t.who.Maina, await forged(t.who.Maina, 'FAMILY_BRANCH_MOVED', 'FAMILY', pokhara), pokhara);
  });

  it('somebody of another family, and another family\'s branch, get nothing', async () => {
    await neutral(t.who.outsider, await forged(t.who.outsider, 'FAMILY_BRANCH_MOVED', 'FAMILY_BRANCH', pokhara), pokhara);
    const other = await t.id("INSERT INTO families(name_english) VALUES('Zalo family') RETURNING id");
    const foreign = await t.id("INSERT INTO family_branches(id,family_id,name_english,created_by) VALUES(gen_random_uuid(),$1,'Dharan foreign',$2) RETURNING id",
      [other, t.who.outsider.userId]);
    await neutral(t.who.Maina, await forged(t.who.Maina, 'FAMILY_BRANCH_MOVED', 'FAMILY_BRANCH', foreign), foreign);
  });

  it('somebody who has left the family is not led in, though the notice was theirs', async () => {
    const sent = await forged(t.who.Poksis, 'FAMILY_BRANCH_MOVED', 'FAMILY_BRANCH', pokhara);
    expect((await line(t.who.Poksis, sent.outbox)).branch).toEqual(exact(pokhara));
    await t.db.query("UPDATE family_memberships SET status='ENDED', person_id=NULL, ended_at=NOW() WHERE account_id=$1", [t.who.Poksis.userId]);
    await neutral(t.who.Poksis, sent, pokhara);
    expect((await t.call(t.who.Poksis, 'get', `/family-branches/${pokhara}`)).status).toBe(404);
  });

  it('a branch put away is not opened, and with branches switched off none is', async () => {
    const sent = await forged(t.who.Maina, 'FAMILY_BRANCH_MOVED', 'FAMILY_BRANCH', pokhara);
    process.env.FAMILY_BRANCHES_ENABLED = 'false';
    try { await neutral(t.who.Maina, sent, pokhara); } finally { process.env.FAMILY_BRANCHES_ENABLED = 'true'; }
    expect((await line(t.who.Maina, sent.outbox)).branch).toEqual(exact(pokhara));
    await t.must(t.who.Pokowner, 'post', `/family-branches/${pokhara}/archive`);
    await neutral(t.who.Maina, sent, pokhara);
  });
});

describe('TARGET-78 with several families', () => {
  let t: StartedFamilies, config: AppConfig;
  const before = process.env.FAMILY_BRANCHES_ENABLED;
  beforeAll(async () => {
    process.env.FAMILY_BRANCHES_ENABLED = 'true';
    t = await startedFamilies('target_78_several');
    config = t.f.app.get<AppConfig>(APP_CONFIG);
  }, 240000);
  afterAll(async () => {
    if (config) config.severalFamilies.enabled = false;
    await t?.close();
    if (before === undefined) delete process.env.FAMILY_BRANCHES_ENABLED; else process.env.FAMILY_BRANCHES_ENABLED = before;
  });

  it('leads to the branch only in its own family', async () => {
    const a = await t.start('Fictional Amber'), b = await t.start('Fictional Blue');
    const x = await t.member(a.branch, 'Fictional Echo A'), inB = await t.person(b.branch, 'Fictional Echo B');
    await t.db.transaction(async (tx) => {
      await tx.query("SET LOCAL kft.several_family_fixture='on'");
      await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2', [x.userId, inB]);
      await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)', [x.userId, b.family, inB]);
    });
    config.severalFamilies.enabled = true;
    const branch = (await t.db.query("INSERT INTO family_branches(id,family_id,name_english,created_by) VALUES(gen_random_uuid(),$1,'Blue house',$2) RETURNING id",
      [b.family, b.who.userId])).rows[0].id as string;
    const outbox = (await t.db.query(`INSERT INTO audit_outbox(action,entity_type,entity_id,actor_id,status,notification_status,new_value,family_id)
      VALUES('FAMILY_BRANCH_MOVED','FAMILY_BRANCH',$1,$2,'PENDING','PENDING','{}',$3) RETURNING id`, [branch, b.who.userId, b.family])).rows[0].id as string;
    await t.db.query(`INSERT INTO notification_inbox(outbox_id,recipient_user_id,category,action,message,destination,family_id)
      VALUES($1,$2,'WORKFLOW','FAMILY_BRANCH_MOVED','A made-up notice','/family',$3)`, [outbox, x.userId, b.family]);
    const delivery = (await t.db.query(`INSERT INTO notification_dispatches(outbox_id,recipient_user_id,channel,event_type,payload)
      VALUES($1,$2,'PUSH','FAMILY_BRANCH_MOVED','{}') RETURNING id`, [outbox, x.userId])).rows[0].id as string;
    const get = (family: string, url: string) => request(t.f.app.getHttpServer()).get(url)
      .set('Authorization', `Bearer ${x.token}`).set('x-family-id', family);
    const own = { kind: 'branch', id: branch, familyId: b.family };
    expect((await get(b.family, '/notifications').expect(200)).body.items.map((i: { branch?: unknown }) => i.branch)).toContainEqual(own);
    expect(JSON.stringify((await get(a.family, '/notifications').expect(200)).body)).not.toContain(branch);
    expect((await get(b.family, `/notifications/deliveries/${delivery}/target`).expect(200)).body).toMatchObject({ kind: 'family', branch: own });
    await get(a.family, `/notifications/deliveries/${delivery}/target`).expect(404);
    await get(b.family, `/family-branches/${branch}`).expect(200);
  });
});
