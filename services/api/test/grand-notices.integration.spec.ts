import type sharpFactory from 'sharp';

// eslint-disable-next-line @typescript-eslint/no-require-imports
const sharp: typeof sharpFactory = require('sharp');
import request = require('supertest');
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { pushKind } from '../src/modules/notifications/push-kinds';
import { grandFamilies, GrandFamilies, GrandFamily } from './helpers/grand-families';
import { Who } from './helpers/started-families';

/**
 * Where the notices of joined families lead, who may still have them, and the big family's picture. Every name is
 * made up.
 */
describe('Common ancestor: notices and the shared picture', () => {
  let t: GrandFamilies;
  let A: GrandFamily, B: GrandFamily, C: GrandFamily;
  let dispatcher: NotificationDispatcherService;
  let adminB: Who;
  let joinId: string;
  let group: string;
  let photo: string;
  const simulated = process.env.ALLOW_SIMULATED_NOTIFICATIONS;

  const post = (who: Who, url: string, body: object) => t.call(who, 'post', url, body);
  const must = (who: Who, url: string, body: object) => t.must(who, 'post', url, body);
  const notices = async (action: string) => (await t.db.query('SELECT * FROM audit_outbox WHERE action = $1 ORDER BY created_at', [action])).rows;
  const send = async (outbox: { id: string }) => {
    await dispatcher.processRecord(outbox);
    return (await t.db.query("SELECT recipient_user_id AS id FROM notification_dispatches WHERE outbox_id = $1 AND channel = 'PUSH'", [outbox.id]))
      .rows.map((r) => r.id as string).sort();
  };
  const place = (f: GrandFamily) => ({ 'x-family-id': f.family });
  const get = (who: Who, f: GrandFamily, url: string) =>
    request(t.f.app.getHttpServer()).get(url).set('authorization', `Bearer ${who.token}`).set(place(f));
  const line = async (who: Who, f: GrandFamily, action: string) =>
    {
    const res = await get(who, f, '/notifications?limit=50');
    expect([res.status, res.body.message]).toEqual([200, undefined]);
    return res.body.items.find((i: { action: string }) => i.action === action);
  };
  const target = async (who: Who, f: GrandFamily, outbox: { id: string }) =>
    (await get(who, f, `/notifications/deliveries/${outbox.id}/target`)).body;
  const role = (who: Who, f: GrandFamily, value: string) =>
    t.db.query('UPDATE family_memberships SET role = $3 WHERE account_id = $1 AND family_id = $2', [who.userId, f.family, value]);

  beforeAll(async () => {
    process.env.ALLOW_SIMULATED_NOTIFICATIONS = 'true';
    t = await grandFamilies('grand_notices');
    A = await t.family('Anju Zalkul');
    B = await t.family('Bina Bemrai');
    C = await t.family('Chet Dorvan');
    adminB = await t.admin(B, 'Helper Bemrai');
    dispatcher = t.f.app.get(NotificationDispatcherService, { strict: false });
    photo = (await sharp({ create: { width: 20, height: 20, channels: 3, background: '#837445' } }).png().toBuffer()).toString('base64');
    for (const who of [A.who, B.who, adminB]) {
      await t.db.query(`INSERT INTO notification_preferences (user_id, push_enabled, sms_enabled, email_enabled)
        VALUES ($1, TRUE, FALSE, FALSE) ON CONFLICT (user_id) DO UPDATE SET push_enabled = TRUE`, [who.userId]);
    }
    const devA = await t.person(A.branch, 'Devendra Zalkul'), devB = await t.person(B.branch, 'Devendra Bemrai');
    const asked = await must(A.who, '/family-joins', { familyId: A.family, ancestorPersonId: devA });
    joinId = asked.joinId;
    await must(B.who, '/family-joins/accept', { familyId: B.family, token: asked.token, ancestorPersonId: devB, agreeToCompare: true });
  }, 240000);
  afterAll(async () => {
    await t?.close();
    if (simulated === undefined) delete process.env.ALLOW_SIMULATED_NOTIFICATIONS;
    else process.env.ALLOW_SIMULATED_NOTIFICATIONS = simulated;
  });

  it('a join notice leads to the join, and its wall is asked at the sending and at the tap', async () => {
    const [answered] = await notices('FAMILY_JOIN_ANSWERED');
    expect(await send(answered)).toEqual([A.who.userId]);
    expect(await line(A.who, A, 'FAMILY_JOIN_ANSWERED')).toMatchObject({ joinId, familyId: A.family });
    expect(await target(A.who, A, answered)).toMatchObject({ kind: 'familyJoin', id: joinId, familyId: A.family });
    expect(pushKind('FAMILY_JOIN_ANSWERED')).toBe('family_join');

    // No admin any more: the tap leads to the list only.
    await role(A.who, A, 'MEMBER');
    expect((await target(A.who, A, answered)).kind).toBe('inbox');
    await role(A.who, A, 'OWNER');
    process.env.FAMILY_COMMON_ANCESTOR_ENABLED = 'false';
    try { expect((await target(A.who, A, answered)).kind).toBe('inbox'); } finally { process.env.FAMILY_COMMON_ANCESTOR_ENABLED = 'true'; }

    // Made while B's admin ran the family, sent after: not sent to them.
    await must(A.who, `/family-joins/${joinId}/compare-consent`, { familyId: A.family, agree: true });
    await must(A.who, `/family-joins/${joinId}/approve`, { familyId: A.family });
    const [toApprove] = await notices('FAMILY_JOIN_TO_APPROVE');
    expect(toApprove.new_value.recipientIds).toEqual([B.who.userId, adminB.userId].sort());
    await role(adminB, B, 'MEMBER');
    expect(await send(toApprove)).toEqual([B.who.userId]);
    await role(adminB, B, 'ADMIN');
    await must(B.who, `/family-joins/${joinId}/approve`, { familyId: B.family });
    group = (await t.db.query('SELECT target_group_id AS id FROM family_joins WHERE id = $1', [joinId])).rows[0].id;
  });

  it('the shared picture: proposed by one owner, seen by the other owners, then by the whole big family', async () => {
    const url = `/family-groups/${group}/picture`;
    const input = (f: GrandFamily) => ({ familyId: f.family, mimeType: 'image/png', dataBase64: photo });
    expect((await post(adminB, url, input(B))).status).toBe(403);
    expect((await post(C.who, url, input(C))).status).toBe(404);
    expect((await post(A.who, url, { ...input(A), dataBase64: 'bm90LWEtcG5n' })).status).toBe(400);
    const { pictureAssetId } = await must(A.who, url, input(A));
    const saved = (await t.db.query('SELECT bucket, family_group_picture_group_id AS g FROM media_assets WHERE id = $1', [pictureAssetId])).rows[0];
    expect(saved).toEqual({ bucket: 'private-family-pictures', g: group });
    const read = (who: Who, f: GrandFamily) => get(who, f, `${url}?familyId=${f.family}&assetId=${pictureAssetId}&variant=original`).then((r) => r.status);
    // Stored but not proposed: shown to nobody.
    expect([await read(A.who, A), await read(B.who, B)]).toEqual([409, 409]);
    // It is nobody's own photo either.
    await expect(t.db.query('UPDATE user_accounts SET avatar_asset_id = $2 WHERE id = $1', [A.who.userId, pictureAssetId])).rejects.toThrow(/cannot be reused/);
    expect((await get(A.who, A, `/profiles/photos/${pictureAssetId}`)).status).toBe(404);

    const made = await must(A.who, `/family-groups/${group}/proposals`, { familyId: A.family, kind: 'PICTURE', pictureAssetId });
    expect([await read(A.who, A), await read(B.who, B), await read(adminB, B), await read(C.who, C)]).toEqual([200, 200, 409, 404]);
    const [proposed] = await notices('FAMILY_GROUP_PROPOSAL_MADE');
    expect(await send(proposed)).toEqual([B.who.userId]);
    expect(await target(B.who, B, proposed)).toMatchObject({ kind: 'familyGroup', id: group, familyId: B.family });
    expect(pushKind('FAMILY_GROUP_PROPOSAL_MADE')).toBe('family_join');
    await role(B.who, B, 'ADMIN');
    expect((await target(B.who, B, proposed)).kind).toBe('inbox');
    await role(B.who, B, 'OWNER');

    await must(B.who, `/family-groups/${group}/proposals/${made.proposals[0].proposalId}/approve`, { familyId: B.family });
    expect([await read(A.who, A), await read(adminB, B), await read(C.who, C)]).toEqual([200, 200, 404]);
    // The next picture takes its place, and the old one goes.
    const next = await must(B.who, url, input(B));
    const second = await must(B.who, `/family-groups/${group}/proposals`, { familyId: B.family, kind: 'PICTURE', pictureAssetId: next.pictureAssetId });
    await must(A.who, `/family-groups/${group}/proposals/${second.proposals[0].proposalId}/approve`, { familyId: A.family });
    expect([await read(adminB, B), (await t.db.query('SELECT retention_status FROM media_assets WHERE id = $1', [pictureAssetId])).rows[0].retention_status])
      .toEqual([409, 'DELETED']);
  });
});
