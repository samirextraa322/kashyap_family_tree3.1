import { branchFamily, BranchFamily, Who } from './helpers/branch-family';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';

describe('Notices about people of a private branch stay inside it', () => {
  let t: BranchFamily;
  let dharan: string;
  let event: string;
  const start = new Date(Date.now() + 5 * 86_400_000);
  const got = async (who: Who, action: string) => (await t.db.query(
    `SELECT 1 FROM notification_inbox n JOIN audit_outbox o ON o.id = n.outbox_id
      WHERE n.recipient_user_id = $1 AND o.action = $2 AND o.entity_id = $3`, [who.userId, action, event])).rows.length;
  const send = async (action: string) => {
    const dispatcher = t.f.app.get(NotificationDispatcherService);
    const records = (await t.db.query('SELECT * FROM audit_outbox WHERE entity_id = $1 AND action = $2', [event, action])).rows;
    expect(records.length).toBeGreaterThan(0);
    for (const record of records) await dispatcher.processRecord(record);
  };

  beforeAll(async () => {
    t = await branchFamily('family_branches_notices');
    ({ dharan } = await t.branches());
    for (const name of ['Prvadmin', 'Prvtwo']) await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p[name] });
    // Made while the branch was open, so the other branch was on its list.
    event = (await t.must(t.who.Prvadmin, 'post', '/calendar/events', {
      title: 'PrvEvent', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY', startsAt: start.toISOString(),
      reminderOffsets: [60], invitedUserIds: [t.who.Poksis.userId, t.who.Prvtwo.userId],
    })).id;
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
  }, 240000);
  afterAll(async () => { await t?.close(); });

  it('the news of an event reaches its own people and not the other branch', async () => {
    await send('CALENDAR_EVENT_CREATED');
    expect(await got(t.who.Prvtwo, 'CALENDAR_EVENT_CREATED')).toBe(1);
    expect(await got(t.who.Poksis, 'CALENDAR_EVENT_CREATED')).toBe(0);
  });

  it('nor do the reminders that fall due later, in one batch', async () => {
    await t.f.app.get(CalendarDeliveryService).emitDueReminders(new Date(start.getTime() - 30 * 60_000));
    await send('CALENDAR_EVENT_REMINDER_DUE');
    expect(await got(t.who.Prvtwo, 'CALENDAR_EVENT_REMINDER_DUE')).toBe(1);
    expect(await got(t.who.Poksis, 'CALENDAR_EVENT_REMINDER_DUE')).toBe(0);
  });
});
