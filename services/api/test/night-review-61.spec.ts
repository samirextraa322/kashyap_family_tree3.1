import type { Pool, PoolClient } from 'pg';
import { DatabaseService } from '../src/database/database.service';
import { SeveralBackfillService } from '../src/database/several-backfill.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import * as names from '../src/common/names/member-names';
import * as direct from '../src/modules/chat/direct-chat-safety';
import * as community from '../src/modules/community/community-notice-eligibility';
import * as wall from '../src/database/repositories/branch-wall';
import * as calendar from '../src/modules/calendar/calendar-eligibility';
import * as calendarEvents from '../src/modules/calendar';
import * as requests from '../src/modules/notifications/request-notices';
import * as joined from '../src/modules/notifications/relative-joined-notices';
import * as asking from '../src/modules/notifications/asking-notices';

const actor = '00000000-0000-4000-8000-000000000001';

describe('NIGHT-61 regression checks', () => {
  afterEach(() => {
    jest.restoreAllMocks();
    jest.useRealTimers();
  });

  it('NIGHT-61-06 NotificationInboxService.list runs five detail reads at most two at a time', async () => {
    jest.spyOn(direct, 'eligibleDirectConversationIds').mockResolvedValue([]);
    jest.spyOn(community, 'postAnswers').mockResolvedValue(new Map());
    jest.spyOn(wall, 'branchHidden').mockResolvedValue({ accounts: [], persons: [] } as Awaited<ReturnType<typeof wall.branchHidden>>);
    jest.spyOn(calendar, 'syncLateClaimerCalendarInbox').mockResolvedValue();

    let active = 0;
    let peak = 0;
    const track = async <T>(value: T): Promise<T> => {
      active++;
      peak = Math.max(peak, active);
      await new Promise(resolve => setImmediate(resolve));
      active--;
      return value;
    };

    jest.spyOn(names, 'memberNames').mockImplementation(() => track(new Map()));
    jest.spyOn(calendarEvents, 'eventNoticeDetails').mockImplementation(() => track(new Map()));
    jest.spyOn(requests, 'requestNotices').mockImplementation(() => track(new Map()));
    jest.spyOn(joined, 'relativeJoinedTexts').mockImplementation(() => track(new Map()));
    jest.spyOn(asking, 'askingNotices').mockImplementation(() => track(new Map()));

    const query = jest.fn(async (sql: string) => ({
      rows: sql.includes('unread_count')
        ? [
            {
              id: 'event-1',
              category: 'EVENT',
              action: 'CALENDAR_EVENT_UPDATED',
              calendar_event_id: actor,
              event_actor_id: actor,
              message: 'Fictional event',
              unread_count: 0,
            },
          ]
        : sql.includes('count(DISTINCT')
        ? [{ count: 0 }]
        : [],
    }));

    const result = await new NotificationInboxService({ query } as unknown as DatabaseService).list(actor);
    expect(result.items).toHaveLength(1);
    expect(query).toHaveBeenCalledTimes(1);
    expect(peak).toBeLessThanOrEqual(2);
  });

  it('NIGHT-61-09a DatabaseService invalidates cached deadline on set_config(statement_timeout)', async () => {
    const rawQuery = jest.fn().mockResolvedValue({ rows: [] });
    const rawClient = { query: rawQuery, release: jest.fn() } as unknown as PoolClient;
    const pool = { connect: jest.fn().mockResolvedValue(rawClient) } as unknown as Pool;
    const db = Reflect.construct(DatabaseService, []) as DatabaseService;
    Object.assign(db, { pool, isMemoryDb: false });

    const first = await db.getClient();
    await first.query("SELECT set_config('statement_timeout', '1234', false)");
    first.release();

    const second = await db.getClient();
    second.release();

    expect(rawQuery).toHaveBeenCalledWith('RESET statement_timeout');
  });

  it('NIGHT-61-09b SeveralBackfillService backs off to 10s during initial workAfter delay', async () => {
    jest.useFakeTimers();
    const setTimeoutSpy = jest.spyOn(global, 'setTimeout');
    const config = { role: 'all', severalFamilies: { enabled: false, backfillsReady: false } } as never;
    const db = { getIsMemoryDb: () => false } as unknown as DatabaseService;
    const service = new SeveralBackfillService(db, config);
    jest.spyOn(service, 'tick').mockResolvedValue(false);

    service.onApplicationBootstrap();
    // Advance past the initial 5s startup delay while workAfter (60-180s) is still in the future.
    await jest.advanceTimersByTimeAsync(5_000);
    await Promise.resolve();
    await Promise.resolve();

    const delays = setTimeoutSpy.mock.calls.map(call => Number(call[1]));
    expect(delays[delays.length - 1]).toBe(10_000);
    await service.onModuleDestroy();
  });
});
