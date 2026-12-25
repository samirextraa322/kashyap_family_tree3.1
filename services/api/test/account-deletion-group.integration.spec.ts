import * as request from 'supertest';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

/** Made-up people only. */
describe('A family group whose owner deletes the account', () => {
  let f: FamilyFixture;
  const http = () => request(f.app.getHttpServer());
  const as = async (m: { userId: string }) => ({ Authorization: `Bearer ${await f.token(m.userId)}` });
  beforeAll(async () => { f = await familyFixture('group_owner_gone'); }, 60000);
  afterAll(async () => { await f?.close(); });

  it('still has somebody who can look after it', async () => {
    const [owner, first, second] = [await f.member('Owner Fictional'), await f.member('First Fictional'), await f.member('Second Fictional')];
    for (const m of [first, second]) await f.parent(owner.personId, m.personId);
    const group = (await http().post('/chat/conversations').set(await as(owner))
      .send({ type: 'GROUP', title: 'Made-up group', memberPersonIds: [first.personId, second.personId] }).expect(201)).body.id as string;
    await f.db.query("UPDATE user_accounts SET deletion_requested_at=NOW()-INTERVAL '31 days',deletion_effective_at=NOW()-INTERVAL '1 hour' WHERE id=$1", [owner.userId]);
    expect(await f.app.get(AccountDeletionService).runDue()).toMatchObject({ completed: 1 });
    const looksAfter = [];
    for (const m of [first, second]) if ((await http().get(`/chat/conversations/${group}`).set(await as(m)).expect(200)).body.isOwner) looksAfter.push(m.userId);
    expect(looksAfter).toHaveLength(1);
  });
});
