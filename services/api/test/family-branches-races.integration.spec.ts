import { endMembership, startMembership } from '../src/database/repositories/families';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';

/** Two people at once, and somebody who stopped being of the family. */
describe('A private branch: changes that meet, and admins who have gone', () => {
  let t: BranchFamily;
  let pokhara: string;
  let dharan: string;

  beforeEach(async () => {
    t = await branchFamily('family_branches_races');
    ({ pokhara, dharan } = await t.branches());
    for (const name of ['Prvadmin', 'Prvtwo']) await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p[name] });
  }, 240000);
  afterEach(async () => { await t?.close(); });

  type Ask = [who: Who, method: 'post' | 'delete', url: string, body?: object];
  /** Both wait for the family's row, held on a connection of its own, and then run in this order. */
  const inTurn = async (first: Ask, second: Ask) => {
    const waiting = async (n: number) => {
      for (let tries = 0; tries < 200; tries++) {
        const found = (await t.db.query("SELECT count(*)::int AS n FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'")).rows[0].n;
        if (found >= n) return;
        await new Promise((done) => setTimeout(done, 20));
      }
      throw new Error('the request did not come to wait');
    };
    const sent: Array<Promise<{ status: number }>> = [];
    await t.db.transaction(async (tx) => {
      await tx.query('SELECT 1 FROM families WHERE id = $1 FOR UPDATE', [t.family]);
      for (const [who, method, url, body] of [first, second]) {
        sent.push(t.call(who, method, url, body).then((res) => res));
        await waiting(sent.length);
      }
    });
    return (await Promise.all(sent)).map((res) => res.status);
  };
  const state = async (id: string) => (await t.db.query('SELECT status, is_private FROM family_branches WHERE id = $1', [id])).rows[0];
  const close = (): Ask => [t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true }];
  const remove = (): Ask => [t.who.Pokowner, 'delete', `/family-branches/${dharan}/admins/${t.p.Prvadmin}`];
  const join = (): Ask => [t.who.Pokowner, 'post', `/family-branches/${dharan}/join`, { intoBranchId: pokhara }];
  const archive = (): Ask => [t.who.Pokowner, 'post', `/family-branches/${dharan}/archive`];

  it('the owner removing an admin and that admin closing the branch take turns', async () => {
    expect(await inTurn(remove(), close())).toEqual([200, 403]);
    expect(await state(dharan)).toMatchObject({ is_private: false });
  });

  it('closing first, the owner can no longer remove that admin', async () => {
    expect(await inTurn(close(), remove())).toEqual([200, 403]);
    expect(await state(dharan)).toMatchObject({ is_private: true });
  });

  it('a join or putting away queued behind closing is refused', async () => {
    expect(await inTurn(close(), join())).toEqual([200, 409]);
    expect((await t.call(t.who.Pokowner, 'post', `/family-branches/${dharan}/archive`)).status).toBe(409);
    expect(await state(dharan)).toMatchObject({ status: 'ACTIVE', is_private: true });
  });

  it('closing queued behind a join or putting away closes nothing', async () => {
    expect(await inTurn(join(), close())).toEqual([200, 404]);
    expect(await state(dharan)).toMatchObject({ status: 'JOINED', is_private: false });
    expect(await state(pokhara)).toMatchObject({ is_private: false });
  });

  it('putting away queued first', async () => {
    expect(await inTurn(archive(), close())).toEqual([200, 404]);
  });

  it('an admin whose join was taken back is not an admin again on joining once more', async () => {
    const mine = async () => (await t.must(t.who.Prvadmin, 'get', `/family-branches/${dharan}`)).isAdmin;
    expect(await mine()).toBe(true);
    await t.db.transaction(async (tx) => {
      await endMembership(tx, t.who.Prvadmin.userId, t.p.Prvadmin);
      await startMembership(tx, t.who.Prvadmin.userId, t.p.Prvadmin);
    });
    expect(await mine()).toBe(false);
  });

  it('nor does taking back a later change bring that admin back', async () => {
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/archive`);
    await t.db.transaction(async (tx) => {
      await endMembership(tx, t.who.Prvadmin.userId, t.p.Prvadmin);
      await startMembership(tx, t.who.Prvadmin.userId, t.p.Prvadmin);
    });
    const { changes } = await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branch-changes`);
    await t.must(t.who.Pokowner, 'post', `/family-branch-changes/${changes[0].changeId}/undo`);
    expect((await t.must(t.who.Prvadmin, 'get', `/family-branches/${dharan}`)).isAdmin).toBe(false);
    expect((await t.must(t.who.Prvtwo, 'get', `/family-branches/${dharan}`)).isAdmin).toBe(true);
  });

  /** A private branch whose admins have stepped down, and one of its members offering. */
  const offered = async () => {
    await t.must(...close());
    for (const name of ['Prvtwo', 'Prvadmin'] as const) await t.must(t.who[name], 'delete', `/family-branches/${dharan}/admins/${t.p[name]}`);
    await t.must(t.who.Prvcousin, 'post', `/family-branches/${dharan}/admin-offers`);
    const { offers } = await t.must(t.who.Pokowner, 'get', `/family-branches/${dharan}/admin-offers`);
    return offers[0].offerId as string;
  };
  const admins = async () => (await t.db.query('SELECT account_id FROM family_branch_admins WHERE branch_id = $1', [dharan])).rows.map((r) => r.account_id);

  it('an offer accepted twice at once makes one admin, once', async () => {
    const offer = await offered();
    const accept: Ask = [t.who.Pokowner, 'post', `/family-branches/${dharan}/admin-offers/${offer}/accept`];
    expect(await inTurn(accept, accept)).toEqual([200, 409]);
    expect(await admins()).toEqual([t.who.Prvcousin.userId]);
  });

  it('an offer accepted while ownership is being handed over is decided by who owns the family then', async () => {
    const offer = await offered();
    process.env.FAMILIES_START_ENABLED = 'true';
    try {
      const hand: Ask = [t.who.Pokowner, 'post', `/families/${t.family}/owner`, { personId: t.p.Poksis }];
      expect(await inTurn(hand, [t.who.Pokowner, 'post', `/family-branches/${dharan}/admin-offers/${offer}/accept`])).toEqual([200, 403]);
    } finally { delete process.env.FAMILIES_START_ENABLED; }
    expect(await admins()).toEqual([]);
  });
});
