import * as request from 'supertest';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { twoFamilyFixture, TwoFamilyFixture } from './support/two-family-fixture';
import { privacyRollback } from './support/privacy-rollback';
import { readFileSync } from 'fs';
import { join } from 'path';
import { liveRoutes } from './support/privacy-matrix';

interface ReleasedCall { methods?: string[]; routeTemplates?: string[] }
interface ReleaseInventory { builds: Array<{ build: number; commit: string; result: string; calls: string[] }>; calls: Record<string, ReleasedCall> }
interface RouteProbe {
  method: 'get' | 'post' | 'patch' | 'put' | 'delete'; path: string;
  parameterValues: Record<string, string>; body?: Record<string, unknown>; query: Record<string, string>;
}
const releases = JSON.parse(readFileSync(join(__dirname, 'fixtures/r12-released-mobile.json'), 'utf8')) as ReleaseInventory;
const manifest = JSON.parse(readFileSync(join(__dirname, 'support/privacy-routes.json'), 'utf8')) as RouteProbe[];
const templates = Object.values(releases.calls).flatMap(call => (call.routeTemplates ?? [])
  .filter(path => path.split('/').every(part => !part.includes(':') || part === ':value'))
  .flatMap(path => (call.methods ?? []).map(method => ({ method: method.toLowerCase(), path }))));
const probes = manifest.filter(route => templates.some(template => template.method === route.method &&
  template.path.split('/').length === route.path.split('/').length &&
  template.path.split('/').every((part, i) => part === route.path.split('/')[i] || part.startsWith(':') && route.path.split('/')[i].startsWith(':'))));

// Existing fields consumed by old clients must remain present; new fields are additive.
function retainsShape(oldValue: unknown, newValue: unknown): void {
  if (Array.isArray(oldValue)) {
    expect(Array.isArray(newValue)).toBe(true);
    const current = newValue as unknown[];
    expect(current.length).toBeGreaterThanOrEqual(oldValue.length);
    for (const [index, value] of oldValue.entries()) {
      if (value !== null && typeof value === 'object' && 'id' in value) {
        const match = current.find(item => item !== null && typeof item === 'object' && 'id' in item && item.id === value.id);
        expect(match).toBeDefined(); retainsShape(value, match);
      } else if (typeof value !== 'object') {
        expect(current).toContain(value);
      } else {
        retainsShape(value, current[index]);
      }
    }
  } else if (oldValue !== null && typeof oldValue === 'object') {
    expect(newValue).not.toBeNull(); expect(typeof newValue).toBe('object');
    for (const [key, value] of Object.entries(oldValue)) {
      expect(Object.prototype.hasOwnProperty.call(newValue, key)).toBe(true);
      retainsShape(value, (newValue as Record<string, unknown>)[key]);
    }
  }
}

/** T15: signed 50, 52–56 use the same unscoped transports. See the source manifest. */
describe('T15 signed mobile requests without x-family-id', () => {
  let f: TwoFamilyFixture;
  const previousStart = process.env.FAMILIES_START_ENABLED;
  beforeAll(async () => { process.env.FAMILIES_START_ENABLED = 'true'; f = await twoFamilyFixture('released_mobile'); }, 60000);
  afterAll(async () => { await f?.close(); if (previousStart === undefined) delete process.env.FAMILIES_START_ENABLED; else process.env.FAMILIES_START_ENABLED = previousStart; });
  const send = (method: 'get' | 'post' | 'patch' | 'put' | 'delete', path: string, body?: object) =>
    request(f.app.getHttpServer())[method](path)
      .set('Authorization', `Bearer ${f.accounts.a.token}`).send(body);

  it('T15 source mapping covers every supplied build, excluding failed 51 from the released fleet', () => {
    expect(releases.builds.map(build => build.build)).toEqual([56, 55, 54, 53, 52, 51, 50]);
    expect(releases.builds.filter(build => build.result === 'success').map(build => build.build)).toEqual([56, 55, 54, 53, 52, 50]);
    for (const build of releases.builds) {
      expect(build.commit).toMatch(/^[a-f0-9]{40}$/);
      expect(build.calls.length).toBeGreaterThan(300);
      for (const key of build.calls) expect(releases.calls[key]).toBeDefined();
    }
    expect(probes.length).toBeGreaterThan(150);
    const live = liveRoutes(f);
    for (const route of probes) expect(live).toContain(`${route.method} ${route.path}`);
  });

  // These are differential route probes, alongside the positive real-payload workflows below.
  // A precondition/feature refusal in both modes is not counted as a successful app workflow.
  it.each(probes)('T15 unscoped route parity: $method $path', async route => {
    const ids = f.sides[0].ids;
    const expand = (value: string) => value.replace(/\$([A-Za-z]+)/g, (_, key: string) => ids[key] ?? f.unknown);
    const path = route.path.replace(/:(\w+)/g, (_, key: string) => {
      if (key === 'language') return 'en';
      if (key === 'variant') return 'thumbnail';
      return ids[route.parameterValues[key] ?? key] ?? f.unknown;
    });
    const answers: Array<{ status: number; body: unknown }> = [];
    for (const enabled of [false, true]) {
      f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled = enabled;
      await privacyRollback(f, async () => {
        const probeBody = route.path === '/profile/profile' ? { occupation: 'Fictional released work' } : route.body ?? {};
        const body = JSON.parse(expand(JSON.stringify(probeBody))) as object;
        const result = await send(route.method, path, body).query(route.query);
        answers.push({ status: result.status, body: result.body as unknown });
      });
    }
    if (answers[0].status < 300) {
      expect(answers[1].status).toBe(answers[0].status);
      retainsShape(answers[0].body, answers[1].body);
    } else {
      expect(answers[1].status).toBeLessThan(500);
    }
  });

  it.each([false, true])('T15 one-place reads retain real local records, switch %s', async enabled => {
    f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled = enabled;
    const ids = f.sides[0].ids;
    const paths = [
      '/profile/me', '/profile/privacy', '/profile/preferences', '/notifications/preferences',
      '/genealogy/search?query=AONLY&page=1&limit=20', '/genealogy/branches',
      `/genealogy/people/${ids.a}`, `/genealogy/people/${ids.a}/tree?ancestors=2&descendants=2`,
      '/community/posts', '/community/posts?q=AONLY&limit=20', '/community/audience',
      `/community/posts/${ids.postId}`, `/community/posts/${ids.postId}/comments`,
      `/community/posts/${ids.postId}/comments/browse`, `/community/posts/${ids.postId}/reactions`,
      '/calendar/events', '/calendar/events?when=past', '/calendar/browse?q=AONLY',
      `/calendar/events/${ids.eventId}`, `/calendar/events/${ids.eventId}/roster`,
      `/calendar/events/${ids.eventId}/history`, `/calendar/events/${ids.eventId}/photos`,
      '/chat/conversations', '/chat/blocks', '/notifications?limit=1', '/notifications/follows',
      '/notifications/broadcasts', '/claims/mine?paged=true', '/change-requests',
      '/change-requests/to-confirm', '/change-requests/my-waiting',
      '/families/mine', '/auth/sessions', '/auth/mfa/status', '/cultural/content/published',
      '/life/birthdays/upcoming', '/life/shraddha/upcoming',
    ];
    for (const path of paths) {
      const result = await send('get', path);
      expect({ path, status: result.status, error: result.body.errorCode }).toEqual({ path, status: 200 });
      if (path.startsWith('/genealogy/search')) {
        expect(result.body.total).toBeGreaterThan(0);
        expect(result.body.items.some((p: { id: string }) => p.id === ids.a)).toBe(true);
      }
      if (path === '/calendar/events') expect(result.body.some((e: { id: string }) => e.id === ids.eventId)).toBe(true);
      if (path === '/community/posts') expect(result.body.some((p: { id: string }) => p.id === ids.postId)).toBe(true);
      if (path === '/profile/me') expect(JSON.stringify(result.body)).toContain(ids.a);
    }
  });

  it.each([false, true])('T15 released profile keeps ordinary branch assignment and branch post works, switch %s', async enabled => {
    f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled = enabled;
    const profile = await send('get', '/profile/me').expect(200);
    expect(profile.body.roleAssignments).toContainEqual({ role: 'VERIFIED_MEMBER', branchId: f.sides[0].ids.branchId });
    await privacyRollback(f, async () => {
      await send('post', '/community/posts', {
        title: 'Fictional branch post', content: 'Fictional words', category: 'DISCUSSION', branchId: f.sides[0].ids.branchId,
        clientPostId: '10000000-0000-4000-8000-000000000003',
      }).expect(201);
      await send('post', '/community/posts', {
        title: 'Fictional unavailable branch', content: 'Fictional words', category: 'DISCUSSION', branchId: f.sides[1].ids.branchId,
      }).expect(403);
    });
  });

  it.each([false, true])('T15 one-place released write bodies are accepted, switch %s', async enabled => {
    f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled = enabled;
    await privacyRollback(f, async () => {
      const operations: Array<['post' | 'put' | 'patch', string, object]> = [
        ['patch', '/profile/profile', { occupation: 'Fictional work', education: 'Fictional school', biography: 'Fictional words', currentAddress: 'Fictional address', privacy: { profileVisibility: 'PUBLIC', contactVisibility: 'PUBLIC', addressVisibility: 'PUBLIC' } }],
        ['put', '/profile/privacy', { profileVisibility: 'PUBLIC', contactVisibility: 'PUBLIC', addressVisibility: 'PUBLIC' }],
        ['patch', '/notifications/preferences', { inAppEnabled: true, workflowEnabled: true, chatEnabled: true, familyEventsEnabled: true }],
        ['post', '/notifications/follows', { targetType: 'IMMEDIATE_FAMILY' }],
        ['post', '/notifications/read-all', {}],
        ['put', `/community/posts/${f.sides[0].ids.postId}/like`, { liked: true }],
        ['post', `/community/posts/${f.sides[0].ids.postId}/comments`, { content: 'Fictional released comment' }],
        ['post', '/community/posts', { title: 'Fictional released post', content: 'Fictional words', category: 'DISCUSSION', audience: 'EVERYONE', clientPostId: '10000000-0000-4000-8000-000000000001' }],
        ['post', '/calendar/events', { title: 'Fictional released event', eventType: 'GENERAL_EVENT', audienceScope: 'PUBLIC', startsAt: new Date(Date.now() + 86400000).toISOString(), creationKey: '10000000-0000-4000-8000-000000000002' }],
      ];
      for (const [method, path, body] of operations) {
        const result = await send(method, path, body);
        expect({ method, path, status: result.status, error: result.body.errorCode }).toEqual({ method, path, status: method === 'post' ? 201 : 200 });
      }
    });
  });
});
