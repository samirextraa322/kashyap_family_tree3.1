import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('GET /notifications/deliveries/:deliveryId/target (real PostgreSQL and HTTP)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let owner: { id: string; token: string; personId: string };
  let other: { id: string; token: string; personId: string };
  const auth = (u: { token: string }) => `Bearer ${u.token}`;

  const createPushDelivery = async (
    action: string,
    recipientUserId: string,
    entityType: string,
    entityId: string,
    actorId: string,
  ) => {
    const outbox = (
      await db.query<{ id: string }>(
        `INSERT INTO audit_outbox(action, entity_type, entity_id, actor_id, status, notification_status, new_value)
         VALUES($1, $2, $3, $4, 'PENDING', 'PENDING', $5::jsonb)
         RETURNING id`,
        [action, entityType, entityId, actorId, JSON.stringify({ eventVersion: 1 })],
      )
    ).rows[0];
    const dispatch = (
      await db.query<{ id: string }>(
        `INSERT INTO notification_dispatches(outbox_id, recipient_user_id, channel, event_type, payload, delivery_status)
         VALUES($1, $2, 'PUSH', $3, '{}'::jsonb, 'SENT')
         RETURNING id`,
        [outbox.id, recipientUserId, action],
      )
    ).rows[0];
    return { outboxId: outbox.id, deliveryId: dispatch.id };
  };

  beforeAll(async () => {
    iso = await createDisposableDatabase('push_target');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    await assertDatabaseIsolation(db, iso.dbName);

    async function member(phone: string, firstName: string) {
      const user = await module.get(UserRepository).findOrCreateByPhone(phone);
      const person = (
        await db.query<{ id: string }>(
          `INSERT INTO persons(gender, living_status, generation, birth_year_bs, is_claimed, claimed_user_id, profile_visibility)
           VALUES('FEMALE', 'LIVING', 3, 2040, TRUE, $1, 'VERIFIED_COMMUNITY') RETURNING id`,
          [user.id],
        )
      ).rows[0];
      await db.query(
        `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary)
         VALUES($1, 'en', $2, 'Adhikari', $3, TRUE)`,
        [person.id, firstName, `${firstName} Adhikari`],
      );
      await db.query('UPDATE user_accounts SET person_id = $2 WHERE id = $1', [user.id, person.id]);
      const session = await module.get(SessionRepository).createSession({
        userId: user.id,
        refreshTokenHash: randomUUID(),
        devicePlatform: 'WEB',
        ipAddress: '127.0.0.1',
        userAgent: 'push-target-fixture',
        expiresAt: new Date(Date.now() + 3600000),
      });
      const token = module.get(JwtService).sign(
        { sub: user.id, sid: session.id, phoneNumber: phone, tokenType: 'access' },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
      );
      return { id: user.id, token, personId: person.id };
    }

    owner = await member('+9779847392101', 'Sita');
    other = await member('+9779847392102', 'Hari');
    await db.query(
      "INSERT INTO user_roles(user_id, role) VALUES($1, 'VERIFIED_MEMBER'), ($2, 'VERIFIED_MEMBER')",
      [owner.id, other.id],
    );
  }, 60000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('requires authentication and sets private no-store cache headers', async () => {
    await request(app.getHttpServer())
      .get(`/notifications/deliveries/${randomUUID()}/target`)
      .expect(401);
  });

  it('returns identical 404 body for another account delivery, unknown UUID, and malformed id', async () => {
    const { deliveryId } = await createPushDelivery('LINK_REQUEST_PROPOSED', other.id, 'LINK_REQUEST', randomUUID(), owner.id);
    const foreignRes = await request(app.getHttpServer())
      .get(`/notifications/deliveries/${deliveryId}/target`)
      .set('Authorization', auth(owner))
      .expect(404);
    const unknownRes = await request(app.getHttpServer())
      .get(`/notifications/deliveries/${randomUUID()}/target`)
      .set('Authorization', auth(owner))
      .expect(404);
    const malformedRes = await request(app.getHttpServer())
      .get('/notifications/deliveries/not-a-uuid/target')
      .set('Authorization', auth(owner))
      .expect(404);

    expect(foreignRes.headers['cache-control']).toBe('private, no-store');
    expect(unknownRes.headers['cache-control']).toBe('private, no-store');
    expect(malformedRes.headers['cache-control']).toBe('private, no-store');
    expect(foreignRes.body).toEqual(unknownRes.body);
    expect(unknownRes.body).toEqual(malformedRes.body);
  });

  it('resolves exact chat target with no names/text and degrades to inbox when access is lost', async () => {
    const conversationId = (
      await db.query<{ id: string }>(
        `INSERT INTO chat_conversations(conversation_type, is_group, created_by, title)
         VALUES('DIRECT', false, $1, 'Private Fictional Chat Title') RETURNING id`,
        [other.id],
      )
    ).rows[0].id;
    await db.query(
      'INSERT INTO chat_participants(conversation_id, user_id) VALUES($1, $2), ($1, $3)',
      [conversationId, owner.id, other.id],
    );
    const messageId = (
      await db.query<{ id: string }>(
        `INSERT INTO chat_messages(conversation_id, sender_id, message_text)
         VALUES($1, $2, 'SECRET MESSAGE TEXT') RETURNING id`,
        [conversationId, other.id],
      )
    ).rows[0].id;
    const { deliveryId } = await createPushDelivery('CHAT_MESSAGE_CREATED', owner.id, 'chat_message', messageId, other.id);

    const okRes = await request(app.getHttpServer())
      .get(`/notifications/deliveries/${deliveryId}/target`)
      .set('Authorization', auth(owner))
      .expect(200);
    expect(okRes.headers['cache-control']).toBe('private, no-store');
    expect(okRes.body).toEqual({ kind: 'chat', id: conversationId });
    expect(JSON.stringify(okRes.body)).not.toContain('SECRET');
    expect(JSON.stringify(okRes.body)).not.toContain('Hari');

    // Blocking revokes access -> inbox
    await db.query('INSERT INTO chat_blocks(blocker_id, blocked_id) VALUES($1, $2)', [owner.id, other.id]);
    try {
      const blocked = await request(app.getHttpServer())
        .get(`/notifications/deliveries/${deliveryId}/target`)
        .set('Authorization', auth(owner))
        .expect(200);
      expect(blocked.body).toEqual({ kind: 'inbox' });
    } finally {
      await db.query('DELETE FROM chat_blocks WHERE blocker_id = $1 AND blocked_id = $2', [owner.id, other.id]);
    }

    // Leaving conversation revokes access -> inbox
    await db.query('UPDATE chat_participants SET left_at = NOW() WHERE conversation_id = $1 AND user_id = $2', [conversationId, owner.id]);
    const left = await request(app.getHttpServer())
      .get(`/notifications/deliveries/${deliveryId}/target`)
      .set('Authorization', auth(owner))
      .expect(200);
    expect(left.body).toEqual({ kind: 'inbox' });
  });

  it('sends a change of who runs the family to the family page', async () => {
    const { deliveryId } = await createPushDelivery('FAMILY_ADMIN_ADDED', owner.id, 'FAMILY', randomUUID(), other.id);
    const res = await request(app.getHttpServer())
      .get(`/notifications/deliveries/${deliveryId}/target`)
      .set('Authorization', auth(owner))
      .expect(200);
    expect(res.body).toEqual({ kind: 'family' });
  });

  it('resolves exact event target and degrades to inbox when invitation is revoked', async () => {
    const eventId = (
      await db.query<{ id: string }>(
        `INSERT INTO calendar_events(host_user_id, title, event_type, audience_scope, starts_at, version)
         VALUES($1, 'Private Fictional Ceremony', 'GENERAL_EVENT', 'INVITED_ONLY', NOW() + INTERVAL '2 days', 1)
         RETURNING id`,
        [other.id],
      )
    ).rows[0].id;
    await db.query(
      `INSERT INTO event_invitations(event_id, invited_user_id, invited_person_id, rsvp_status)
       VALUES($1, $2, $3, 'INVITED')`,
      [eventId, owner.id, owner.personId],
    );
    const { outboxId, deliveryId } = await createPushDelivery('CALENDAR_EVENT_CREATED', owner.id, 'CALENDAR_EVENT', eventId, other.id);
    await db.query(
      `INSERT INTO calendar_notification_recipients(outbox_id, user_id, event_id, event_version)
       VALUES($1, $2, $3, 1)`,
      [outboxId, owner.id, eventId],
    );

    const okRes = await request(app.getHttpServer())
      .get(`/notifications/deliveries/${deliveryId}/target`)
      .set('Authorization', auth(owner))
      .expect(200);
    expect(okRes.headers['cache-control']).toBe('private, no-store');
    expect(okRes.body).toEqual({ kind: 'event', id: eventId });
    expect(JSON.stringify(okRes.body)).not.toContain('Ceremony');

    // Revoking invitation loses access -> inbox
    await db.query('UPDATE event_invitations SET revoked_at = NOW() WHERE event_id = $1 AND invited_user_id = $2', [eventId, owner.id]);
    const revokedRes = await request(app.getHttpServer())
      .get(`/notifications/deliveries/${deliveryId}/target`)
      .set('Authorization', auth(owner))
      .expect(200);
    expect(revokedRes.body).toEqual({ kind: 'inbox' });
  });

  it('resolves link request deliveries to familyConnections and generic notices to inbox', async () => {
    const link = await createPushDelivery('LINK_REQUEST_PROPOSED', owner.id, 'LINK_REQUEST', randomUUID(), other.id);
    const linkRes = await request(app.getHttpServer())
      .get(`/notifications/deliveries/${link.deliveryId}/target`)
      .set('Authorization', auth(owner))
      .expect(200);
    expect(linkRes.body).toEqual({ kind: 'familyConnections' });
    for (const [action, kind] of [['FAMILY_ADD_TO_CONFIRM', 'familyConnections'], ['CHANGE_REQUEST_CONFIRMED_BY_RELATIVE', 'myRequests']]) {
      const added = await createPushDelivery(action, owner.id, 'CHANGE_REQUEST', randomUUID(), other.id);
      const res = await request(app.getHttpServer()).get(`/notifications/deliveries/${added.deliveryId}/target`)
        .set('Authorization', auth(owner)).expect(200);
      expect(res.body).toEqual({ kind });
    }

    const claim = await createPushDelivery('CLAIM_SUBMIT', owner.id, 'PROFILE_CLAIM', randomUUID(), owner.id);
    const claimRes = await request(app.getHttpServer())
      .get(`/notifications/deliveries/${claim.deliveryId}/target`)
      .set('Authorization', auth(owner))
      .expect(200);
    expect(claimRes.body).toEqual({ kind: 'inbox' });
  });
});
