import { randomUUID } from 'crypto';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilySendingService } from '../src/modules/change-requests/family-sending.service';
import { startedFamilies, StartedFamilies } from './helpers/started-families';

/** FIX-106: a family sending and a single addition by the same member never hold the two locks crosswise. */
describe('A sending and a single addition at once (PostgreSQL)', () => {
  let t: StartedFamilies;
  beforeAll(async () => { t = await startedFamilies('fix_106_sending_lock'); }, 120000);
  afterAll(async () => { if (t) await t.close(); });

  /** Until `n` of this database's connections wait for a named lock. */
  const queued = async (n: number) => {
    for (let i = 0; i < 400; i++) {
      const found = (await t.db.query(`SELECT count(*)::int AS n FROM pg_locks WHERE locktype = 'advisory' AND NOT granted
        AND database = (SELECT oid FROM pg_database WHERE datname = current_database())`)).rows[0].n;
      if (found >= n) return;
      await new Promise((resolve) => setTimeout(resolve, 10));
    }
    throw new Error('Nobody queued for the lock');
  };

  it('both go through when the other member leaves while the sending waits', async () => {
    const owner = await t.start('Nima Madeup');
    const other = await t.member(owner.branch, 'Sonam Madeup');
    const sending = t.f.moduleRef.get(FamilySendingService, { strict: false });
    const single = t.f.moduleRef.get(ChangeRequestsService);
    let both: Promise<PromiseSettledResult<unknown>[]> | undefined;

    await t.db.transaction(async (holder) => {
      // The member's own lock is taken elsewhere for a moment, so the sending stops at it.
      await holder.query("SELECT pg_advisory_xact_lock(hashtext('family-add:' || $1))", [owner.who.userId]);
      const first = sending.send(owner.who.userId, {
        sendingId: randomUUID(),
        people: [{ key: 'c', relation: 'CHILD', primaryNameEnglish: 'Pema Madeup', gender: 'MALE', livingStatus: 'LIVING' }],
      });
      first.catch(() => undefined);
      await queued(1);
      // The only other member leaves: the sender is now a founder who is alone.
      await t.db.query('DELETE FROM family_memberships WHERE account_id = $1', [other.userId]);
      const second = single.submitRequest(owner.who.userId, {
        type: 'ADD_CHILD' as never, targetPersonId: owner.who.personId, reason: 'Fictional',
        proposedChanges: { primaryNameEnglish: 'Dawa Madeup', gender: 'FEMALE', livingStatus: 'LIVING' },
      });
      second.catch(() => undefined);
      both = Promise.allSettled([first, second]);
      await queued(2);
    });

    const done = await both!;
    expect(done.map((r) => (r.status === 'rejected' ? String((r.reason as Error).message) : r.status)))
      .toEqual(['fulfilled', 'fulfilled']);
  }, 60000);
});
