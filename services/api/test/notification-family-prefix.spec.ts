import { DatabaseService } from '../src/database/database.service';
import { registerFamilySqlPolicy } from '../src/common/family/request-place';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';

describe('family names in notices (f864ba75)', () => {
  it.each([
    { enabled: false, name: 'Fictional', prefix: '' },
    { enabled: true, name: '', prefix: '' },
    { enabled: true, name: '   ', prefix: '' },
    { enabled: true, name: undefined, prefix: '' },
    { enabled: true, name: ' Fictional ', prefix: 'Fictional: ' },
  ])('uses a nonempty family name only with several families on: $enabled / $name', async ({ enabled, name, prefix }) => {
    const unregister = registerFamilySqlPolicy(() => enabled);
    const query = jest.fn().mockResolvedValue({ rows: [] });
    const inbox = new NotificationInboxService({ query } as unknown as DatabaseService);
    try {
      await inbox.record({ id: 'fictional-outbox', action: 'NOTIFICATION_BROADCAST_CREATED', family_id: 'fictional-family', family_name: name }, 'fictional-recipient', {});
      const message: unknown = query.mock.calls[0][1][4];
      expect(typeof message).toBe('string');
      expect(message).not.toMatch(/^\s*:/);
      if (prefix) expect(message).toEqual(expect.stringContaining(prefix));
      else expect(message).not.toMatch(/Fictional:/);
    } finally { unregister(); }
  });
});
