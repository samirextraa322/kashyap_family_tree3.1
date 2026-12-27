import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';

/** A tapped notice that asks a family admin to decide opens "To review", not the inbox. */
describe('Where a family admin’s notice leads', () => {
  const delivery = '11111111-1111-4111-8111-111111111111';
  const target = (event_type: string) => new NotificationInboxService(
    { query: async () => ({ rows: [{ event_type, outbox_id: null, entity_id: null }] }) } as never,
  ).resolveDeliveryTarget('22222222-2222-4222-8222-222222222222', delivery);

  it.each(['JOIN_CLAIM_FOR_ADMIN', 'FAMILY_ADD_FOR_ADMIN'])('%s', async (action) => {
    await expect(target(action)).resolves.toEqual({ kind: 'toReview' });
  });
});
