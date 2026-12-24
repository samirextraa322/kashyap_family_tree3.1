import type { DatabaseService } from '../src/database/database.service';
import {
  floorCount,
  HowItIsGoingService,
  safePercent,
} from '../src/modules/analytics/how-it-is-going.service';

describe('HowItIsGoingService (PLAY-READY)', () => {
  it('suppresses small counts between 1 and 4 as "fewer than 5"', () => {
    expect(floorCount(0)).toEqual({ count: 0, display: '0', suppressed: false });
    for (const n of [1, 2, 3, 4]) {
      expect(floorCount(n)).toEqual({ count: null, display: 'fewer than 5', suppressed: true });
    }
    expect(floorCount(5)).toEqual({ count: 5, display: '5', suppressed: false });
    expect(floorCount(42)).toEqual({ count: 42, display: '42', suppressed: false });
  });

  it('suppresses percentages when numerator, denominator, or remainder is between 1 and 4', () => {
    expect(safePercent(0, 0)).toBeNull();
    expect(safePercent(3, 10)).toBeNull();
    expect(safePercent(7, 10)).toBeNull();
    expect(safePercent(5, 10)).toBe(50);
    expect(safePercent(0, 10)).toBe(0);
    expect(safePercent(10, 10)).toBe(100);
    expect(safePercent(4, 4)).toBeNull();
  });

  it('returns six honest metrics with privacy floor and no names', async () => {
    const query = jest.fn()
      .mockResolvedValueOnce({ rows: [{ invited: '12', joined_7d: '3' }] })
      .mockResolvedValueOnce({ rows: [{ active: '14' }] })
      .mockResolvedValueOnce({ rows: [{ opt_in: '2' }] })
      .mockResolvedValueOnce({ rows: [{ events: '1', invited: '20', replied: '12' }] })
      .mockResolvedValueOnce({ rows: [{ active_55: '4', known_ad: '9' }] })
      .mockResolvedValueOnce({ rows: [{ open_count: '7', median_hours: '18.45', oldest_hours: '72.12' }] })
      .mockResolvedValueOnce({
        rows: [
          { key: 'claims', open_count: '5', median_hours: '12.34', oldest_hours: '72.12' },
          { key: 'event_reports', open_count: '2', median_hours: '4.0', oldest_hours: '5.5' },
        ],
      });

    const service = new HowItIsGoingService({ query } as unknown as DatabaseService);
    const data = await service.summary();

    expect(data.privacyFloor).toBe(5);
    expect(data.invitedJoined7d.invited.display).toBe('12');
    expect(data.invitedJoined7d.joinedWithin7Days).toEqual({ count: null, display: 'fewer than 5', suppressed: true });
    expect(data.invitedJoined7d.percent).toBeNull();
    expect(data.weeklyActiveMembers.activeLast7Days.display).toBe('14');
    expect(data.weeklyActiveMembers.estimated).toBe(true);
    expect(data.householdsConnected.known).toBe(false);
    expect(data.householdsConnected.optInMapHouseholds.display).toBe('fewer than 5');
    expect(data.eventReplies3dBefore.eventsCounted.display).toBe('fewer than 5');
    expect(data.eventReplies3dBefore.percent).toBe(60);
    expect(data.weeklyActiveOver55.activeLast7Days.display).toBe('fewer than 5');
    expect(data.weeklyActiveOver55.knownBirthDateMembers.display).toBe('9');
    expect(data.requestWaitHours.totalOpen.display).toBe('7');
    expect(data.requestWaitHours.medianHours).toBe(18.5);
    expect(data.requestWaitHours.oldestHours).toBe(72.1);
    expect(data.requestWaitHours.queues[1].open.display).toBe('fewer than 5');
    expect(data.requestWaitHours.queues[1].medianHours).toBeNull();
    expect(JSON.stringify(data)).not.toMatch(/"(firstName|fullName|email|phone|userId|personId)"/);
  });
});
