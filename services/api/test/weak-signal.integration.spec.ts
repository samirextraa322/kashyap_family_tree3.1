import { ChangeRequestType } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

// WEAK-SIGNAL: a repeated or doubled send makes one thing, in the real database. Fictional people only.
describe('WEAK-SIGNAL: a send repeated on a bad line (PostgreSQL)', () => {
  let f: FamilyFixture;
  beforeAll(async () => { f = await familyFixture('weak_signal'); }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  const count = async (sql: string, values: unknown[]) => Number((await f.db.query(`SELECT count(*) AS n FROM ${sql}`, values)).rows[0].n);
  const post = (token: string, path: string, body: object) =>
    request(f.app.getHttpServer()).post(path).set('Authorization', `Bearer ${token}`).send(body);

  it('a post and a comment', async () => {
    const [one, two] = [await f.member('Ram Test'), await f.member('Sita Test')];
    const [a, b] = [await f.token(one.userId), await f.token(two.userId)];
    const clientPostId = randomUUID();
    const body = { title: 'Fictional post', content: 'Fictional words', category: 'DISCUSSION', branchId: f.branchId, clientPostId };
    const answers = await Promise.all([1, 2, 3].map(() => post(a, '/community/posts', body)));
    expect(answers.map((r) => r.status)).toEqual([201, 201, 201]);
    expect(new Set(answers.map((r) => r.body.id)).size).toBe(1);
    expect(await count('community_posts WHERE author_user_id=$1', [one.userId])).toBe(1);
    // The same number from somebody else is their own post.
    const other = await post(b, '/community/posts', body).expect(201);
    expect(other.body.id).not.toBe(answers[0].body.id);

    await f.db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id=$1", [answers[0].body.id]);
    const comment = { content: 'Fictional comment', clientCommentId: randomUUID() };
    const path = `/community/posts/${answers[0].body.id}/comments`;
    const said = await Promise.all([1, 2, 3].map(() => post(a, path, comment)));
    expect(said.map((r) => r.status)).toEqual([201, 201, 201]);
    expect(await count('community_comments WHERE post_id=$1', [answers[0].body.id])).toBe(1);
  });

  it('an added relative asks the family once', async () => {
    const [mother, son] = [
      await f.member('Mother Test', { gender: 'FEMALE', birth: '1962-01-01' }), await f.member('Son Test', { birth: '1988-01-01' })];
    await f.parent(mother.personId, son.personId);
    const token = await f.token(son.userId);
    const clientRequestId = randomUUID();
    const body = { type: ChangeRequestType.ADD_PARENT, targetPersonId: son.personId, reason: 'Fictional', clientRequestId,
      proposedChanges: { primaryNameEnglish: 'Father Test', gender: 'MALE', livingStatus: 'DECEASED', birthYearBs: 2015 } };
    const answers = await Promise.all([1, 2, 3].map(() => post(token, '/change-requests', body)));
    expect(answers.map((r) => r.status)).toEqual([201, 201, 201]);
    expect(new Set(answers.map((r) => r.body.id)).size).toBe(1);
    expect(await count('genealogy_change_requests WHERE requester_user_id=$1', [son.userId])).toBe(1);
    expect(await count("audit_outbox WHERE actor_id=$1 AND action='FAMILY_ADD_TO_CONFIRM'", [son.userId])).toBe(1);
  });
});
