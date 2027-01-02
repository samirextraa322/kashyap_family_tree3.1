import * as request from 'supertest';
import { writeFileSync } from 'fs';
import type { Pool } from 'pg';
import { tripsFamily } from './support/trips-family';
import { tripKind, tripRecorder, tripsInARow, type Trip } from './support/trip-record';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';

const DELAY = Number(process.env.TRIPS99_DELAY ?? 65);
type Ids = Awaited<ReturnType<typeof tripsFamily>>['ids'];

/** What the phone asks for when each page opens (apps/mobile/lib/services and screens). */
const pages = (ids: Ids): Record<string, string[]> => {
  const person = `/genealogy/people/${ids.member}`;
  return {
    Home: ['/auth/mfa/status', '/profile/me', '/capabilities', '/families/mine', person, '/life/birthdays/upcoming?days=30',
      '/calendar/events', '/genealogy/link-requests?relations=all', '/change-requests/to-confirm', '/relative-invitations',
      '/chat/newly-joined', '/community/posts?limit=2', '/cultural/content/published',
      `${person}/tree?ancestorGenerations=2&descendantGenerations=2`, '/elder-answers/home',
      '/cultural/content/questions/this-week', '/community/audience', '/elder-answers/elders',
      '/notifications?limit=1', '/chat/conversations', '/genealogy/search?page=1&limit=20'],
    Events: ['/calendar/events', '/calendar/events?when=past', `/calendar/events/${ids.event}`],
    Tree: [person, `${person}/tree?ancestorGenerations=2&descendantGenerations=2`,
      `${person}/tree?ancestorGenerations=1&descendantGenerations=1`, '/change-requests/my-waiting'],
    Person: [`/genealogy/people/${ids.relative}`, `/chat/reach/${ids.relative}`],
    Community: ['/community/posts?queue=false&limit=10', '/community/audience'],
    Chats: ['/chat/conversations', '/profile/me'],
    'One chat': [`/chat/conversations/${ids.chat}/messages`, `/chat/conversations/${ids.chat}`],
    Notices: ['/notifications', '/notifications/broadcasts'],
    Profile: ['/profile/me', '/auth/mfa/status', '/families/mine', '/notifications/push-registration', '/auth/email/password'],
  };
};

interface Measured { trips: Trip[]; inARow: number; ms: number; status: number; body: string; }

describe('TRIPS-99 database trips of the pages the phone opens', () => {
  let f: Awaited<ReturnType<typeof tripsFamily>>;
  beforeAll(async () => { f = await tripsFamily('trips99'); }, 180000);
  afterAll(async () => { await f?.close(); });

  const measure = async (token: string, path: string, delay: number): Promise<Measured> => {
    const server = f.app.getHttpServer();
    const get = () => request(server).get(path).set('Authorization', `Bearer ${token}`);
    await get(); // warm connections, and any one-time catch-up writes
    const recorder = tripRecorder(Reflect.get(f.db, 'pool') as Pool, delay);
    try {
      const start = performance.now();
      const response = await get();
      const ms = performance.now() - start;
      await new Promise(resolve => setTimeout(resolve, delay + 30));
      const trips = recorder.take();
      return { trips, inARow: tripsInARow(trips), ms, status: response.status, body: response.text };
    } finally { recorder.stop(); }
  };

  /**
   * The ten requests the phone makes most. `inARow` is what the person waits for (one trip is 65 to 130 ms on the
   * test server); `total` is the work of the database connection. A change that raises either must say why here.
   */
  it('holds the number of trips of the ten most used requests and the three that were slowest', async () => {
    const config = f.app.get<AppConfig>(APP_CONFIG);
    config.severalFamilies.enabled = false;
    const person = `/genealogy/people/${f.ids.member}`;
    const budgets: [string, number, number][] = [
      ['/profile/me', 3, 4],
      ['/families/mine', 3, 3],
      [person, 10, 14],
      [`${person}/tree?ancestorGenerations=2&descendantGenerations=2`, 10, 10],
      ['/calendar/events', 4, 6],
      ['/community/posts?limit=2', 6, 6],
      ['/chat/conversations', 5, 7],
      [`/chat/conversations/${f.ids.chat}/messages`, 6, 6],
      ['/genealogy/search?page=1&limit=20', 5, 5],
      ['/change-requests/to-confirm', 3, 3],
      // TRIPS-103: the slowest requests that were left (15 of 16, 12 and 12 of 16 before).
      [`/calendar/events/${f.ids.event}`, 5, 7],
      ['/elder-answers/elders', 5, 5],
      [`/chat/reach/${f.ids.relative}`, 4, 4],
    ];
    const over: string[] = [];
    for (const [path, inARow, total] of budgets) {
      // A trip the request really makes is there every time; work on the side that falls into one measurement is not.
      const tooMany: string[] = [];
      for (let attempt = 0; attempt < 3; attempt++) {
        const m = await measure(f.tokens.member, path, DELAY);
        expect({ path, status: m.status }).toEqual({ path, status: 200 });
        if (m.inARow <= inARow && m.trips.length <= total) break;
        tooMany.push(`${path}: ${m.inARow} in a row of ${m.trips.length}, allowed ${inARow} of ${total}\n${
          m.trips.map(t => `  ${t.sql.replace(/\s+/g, ' ').slice(0, 110)}`).join('\n')}`);
      }
      if (tooMany.length === 3) over.push(tooMany[2]);
      else if (tooMany.length) console.warn(`Once too many, then within the budget: ${tooMany[0]}`);
    }
    expect(over).toEqual([]);
  }, 120000);

  /** Only when asked: TRIPS99_REPORT=<file> npx jest ... writes the whole table. */
  (process.env.TRIPS99_REPORT ? it : it.skip)('writes the table of every page', async () => {
    const out: Record<string, unknown>[] = [];
    for (const several of [false, true]) {
      f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled = several;
      f.app.get<AppConfig>(APP_CONFIG).severalFamilies.backfillsReady = true;
      for (const who of ['member', 'admin'] as const) {
        for (const [page, paths] of Object.entries(pages(f.ids))) {
          for (const path of paths) {
            const m = await measure(f.tokens[who], path, DELAY);
            const kinds: Record<string, number> = {};
            for (const t of m.trips) kinds[tripKind(t.sql)] = (kinds[tripKind(t.sql)] ?? 0) + 1;
            const t0 = Math.min(...m.trips.map(t => t.start));
            out.push({ several, who, page, path: path.replace(/[0-9a-f]{8}-[0-9a-f-]{27}/g, ':id'), status: m.status,
              total: m.trips.length, inARow: m.inARow, ms: Math.round(m.ms), kinds, body: m.body,
              sql: m.trips.map(t => `${Math.round(t.start - t0)}-${Math.round(t.end - t0)} ${t.sql.replace(/\s+/g, ' ').slice(0, 170)}`) });
          }
        }
      }
    }
    writeFileSync(process.env.TRIPS99_REPORT!, JSON.stringify(out, null, 1));
  }, 900000);
});
