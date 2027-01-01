import { randomUUID } from 'crypto';
import { branchFamily, type BranchFamily, type Who } from './helpers/branch-family';
import { RedisService } from '../src/redis/redis.service';

const DB_NAME = process.env.TEST_DB_NAME || 'kashyap_test';

/** SAFE-82: review of the changes since the last check. Every name is made up. */
describe('SAFE-82 undoing a refusal', () => {
  let bf: BranchFamily;
  const before: Record<string, string | undefined> = {};

  beforeAll(async () => {
    for (const key of ['FAMILY_CODE_JOIN_ENABLED', 'ACCESS_INVITE_HASH_KEY']) before[key] = process.env[key];
    process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
    process.env.ACCESS_INVITE_HASH_KEY = 'x'.repeat(40);
    bf = await branchFamily(DB_NAME);
    const redis = bf.f.moduleRef.get(RedisService, { strict: false });
    jest.spyOn(redis, 'isReady').mockReturnValue(true);
    // Code-entry budgets only: always inside the budget.
    jest.spyOn(redis, 'eval').mockResolvedValue([1, 0] as never);
  }, 180000);

  afterAll(async () => {
    await bf?.close();
    for (const [key, value] of Object.entries(before)) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
  });

  const applicant = async (label: string) => {
    const userId = await bf.f.account(
      { personalProfile: { fullName: `${label} Madeup`, nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1990-01-01' } } });
    return { userId, token: await bf.f.token(userId) };
  };
  /** Enters the issuer's code and asks to be added as a child of that person. */
  const ask = async (who: { token: string }, issuer: Who, relative: string) => {
    const entered = (await bf.must(issuer, 'post', '/genealogy/family-codes')).code as string;
    await bf.must(who as Who, 'post', '/family-code-join/preview', { code: entered });
    const asked = await bf.must(who as Who, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: relative, relationToRelative: 'CHILD', proposedName: 'Newcomer Madeup', proposedNameLanguage: 'en',
    });
    return { id: asked.id as string };
  };
  const refuse = (id: string) => bf.must(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${id}/decide`, { decision: 'DECLINE' });
  const undo = (id: string) => bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${id}/undo-decline`);
  const status = async (id: string) => (await bf.db.query('SELECT status FROM family_code_join_requests WHERE id=$1', [id])).rows[0].status;

  it('is not stopped by, and says nothing about, a request waiting in another family', async () => {
    const who = await applicant('Elsewhere');
    const here = await ask(who, bf.who.Poksis, bf.p.Poksis);
    const there = await ask(who, bf.who.outsider, bf.who.outsider.personId);
    await refuse(here.id);
    const res = await undo(here.id);
    expect({ status: res.status, errorCode: res.body.errorCode }).toEqual({ status: 200, errorCode: undefined });
    expect(await status(here.id)).toBe('WAITING');
    expect(await status(there.id)).toBe('WAITING');
  });

  it('is still stopped by a newer request waiting in the same family', async () => {
    const who = await applicant('Again');
    const first = await ask(who, bf.who.Poksis, bf.p.Poksis);
    await refuse(first.id);
    await ask(who, bf.who.Kamal, bf.p.Kamal);
    const res = await undo(first.id);
    expect({ status: res.status, errorCode: res.body.errorCode }).toEqual({ status: 409, errorCode: 'HAS_OTHER_REQUEST' });
  });

  it('does not bring a request back after the person asked again and then withdrew', async () => {
    const who = await applicant('Gaveup');
    const first = await ask(who, bf.who.Poksis, bf.p.Poksis);
    await refuse(first.id);
    const second = await ask(who, bf.who.Kamal, bf.p.Kamal);
    await bf.must(who as Who, 'post', `/family-code-join/requests/${second.id}/withdraw`);
    const listed = await bf.must(bf.who.Pokowner, 'get', `/family-code-join/admin/families/${bf.family}/requests?refused=true`);
    expect(listed.items.map((item: { id: string }) => item.id)).not.toContain(first.id);
    const res = await undo(first.id);
    expect(res.status).toBe(409);
    expect(await status(first.id)).toBe('DECLINED');
    const use = await bf.db.query('SELECT ended_at FROM family_code_uses WHERE account_id=$1', [who.userId]);
    expect(use.rows.every((row: { ended_at: Date | null }) => row.ended_at !== null)).toBe(true);
  });

  it('lets exactly one of two undos at the same moment through', async () => {
    const who = await applicant('Twice');
    const first = await ask(who, bf.who.Poksis, bf.p.Poksis);
    await refuse(first.id);
    const results = await Promise.all([undo(first.id), undo(first.id)]);
    expect(results.map((r) => r.status).sort()).toEqual([200, 409]);
  });

  it('keeps somebody only waiting away from duplicate reports and from others in the account copy', async () => {
    const who = await applicant('Waiting');
    await ask(who, bf.who.Poksis, bf.p.Poksis);
    const report = await bf.call(who, 'post', '/genealogy/duplicates/reports', { personAId: bf.p.Poksis, personBId: randomUUID() });
    expect(report.status).toBe(404);
    const copy = await bf.call(who, 'get', '/profile/export');
    expect(copy.status).toBe(200);
    expect(JSON.stringify(copy.body)).not.toContain('Poksis');
  });
});
