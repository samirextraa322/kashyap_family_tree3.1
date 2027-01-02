import { readFileSync } from 'fs';
import { dirname, join, resolve } from 'path';
import { runInNewContext } from 'vm';
import { ModuleKind, ScriptTarget, transpileModule } from 'typescript';
import { runFamilyRequest, familySqlScopeEnabled } from '../src/common/family/request-place';

// Verbatim 868ba6ed sources. Imports resolve from their original production paths.
function load(file: string, before: boolean, overrides: Record<string, unknown> = {}): Record<string, unknown> {
  const original = resolve(__dirname, '../src', file);
  const source = readFileSync(before ? join(__dirname, 'fixtures', `r13-before-${file.split('/').at(-1)!.replace('.ts', '')}.txt`) : original, 'utf8');
  const exports: Record<string, unknown> = {};
  runInNewContext(transpileModule(source, { compilerOptions: {
    module: ModuleKind.CommonJS, target: ScriptTarget.ES2022, experimentalDecorators: true,
  } }).outputText + (file.endsWith('family-circles.service.ts') ? '\nexports.stat122Around = aroundPersonSql;' : ''), { exports, Buffer, Map, Set, Date, process, setInterval, clearInterval,
    require: (name: string) => overrides[name] ?? require(name.startsWith('.') ? resolve(dirname(original), name) : name),
  });
  return exports;
}
type Query = ReturnType<typeof jest.fn>;
interface Service { [key: string]: unknown }
function service(exports: Record<string, unknown>, name: string, properties: Service): Service {
  return Object.assign(Object.create((exports[name] as { prototype: object }).prototype), properties) as Service;
}
async function compare(run: (before: boolean, query: Query) => Promise<unknown>) {
  const spies = [jest.fn().mockResolvedValue({ rows: [] }), jest.fn().mockResolvedValue({ rows: [] })];
  const old = await runFamilyRequest(() => run(true, spies[0]));
  const current = await runFamilyRequest(() => run(false, spies[1]));
  expect(current).toEqual(old);
  expect(spies[1].mock.calls.map(call => [stat122Sql(call[0]), ...call.slice(1)])).toEqual(spies[0].mock.calls);
  expect(spies[0]).toHaveBeenCalled();
}
const circleFile = 'modules/genealogy/privacy/family-circles.service.ts';
const wallFile = 'database/repositories/branch-wall.ts';
const linkFile = 'modules/genealogy/link.service.ts';
const inboxFile = 'modules/notifications/notification-inbox.service.ts';
const noticeFile = 'modules/community/community-notice-eligibility.ts';

// STAT-122 deliberately replaces these two walks with fenced endpoint probes. Keep the
// surrounding switch-off SQL/parameters exact. Real old/new row parity lives in stat-122.integration.spec.ts.
let stat122Replacements: [string, string][] | undefined;
function stat122Sql(sql: string): string {
  if (!stat122Replacements) {
    const around = (before: boolean) => (load(circleFile, before).stat122Around as () => string)();
    const membership = (before: boolean) => {
      const text = (load(wallFile, before).branchMembershipCtes as (families: string) => string)('');
      return text.slice(text.indexOf('bdown(branch_id'));
    };
    stat122Replacements = [[around(false), around(true)], [membership(false), membership(true)]];
  }
  for (const [current, before] of stat122Replacements) {
    sql = sql.replaceAll(current, before).replaceAll(current.replaceAll("'", "''"), before.replaceAll("'", "''"));
  }
  return sql;
}


describe('R13 shared services: switch-off parity with 868ba6ed', () => {
  beforeEach(() => expect(familySqlScopeEnabled()).toBe(false));
  // TRIPS-99 changed the SQL of forPerson on purpose: the links and the facts about the people in them now come
  // in one statement (the one the calendar already used) instead of two, one trip to the database less on every
  // page. The answer and consent projection must still equal the old two reads.
  // TRIPS-103: the two reach settings come in that statement too, so it takes only the person and the verified flag.
  it.each([true, false])('circles forPerson verified=%s: same consent projection from one statement', async verified => {
    const links = [{ kind: 'P', a: 'parent', b: 'me' }, { kind: 'P', a: 'parent', b: 'sibling' }];
    const subjects = ['me', 'parent', 'sibling'].map(id => ({ id, profile_visibility: id === 'sibling' ? 'PRIVATE' : 'VERIFIED_COMMUNITY', deceased: false, living_minor: false, show_in_family_line: true }));
    const run = async (before: boolean, query: Query) => {
      const obj = service(load(circleFile, before), 'FamilyCirclesService', {
        db: { query }, settings: { familyReach: async () => ({ relativesGenerations: 2, lineGenerations: null }) },
      });
      return runFamilyRequest(() => (obj.forPerson as (id: string, verified: boolean) => Promise<unknown>)('me', verified));
    };
    const old = jest.fn(async (sql: string) => ({ rows: sql.startsWith('SELECT p.id, p.profile_visibility') ? subjects : links }));
    const reach = [{ setting_key: 'visibility.relatives_generations', value: 2 }, { setting_key: 'visibility.family_line_generations', value: 0 }];
    const now = jest.fn(async (_sql: string, _params: unknown[]) => ({ rows: [{ reach, links, subjects }] }));
    expect(await run(false, now as unknown as Query)).toEqual(await run(true, old as unknown as Query));
    expect(old).toHaveBeenCalledTimes(2);
    expect(now).toHaveBeenCalledTimes(1);
    expect(now.mock.calls[0][1]).toEqual(['me', verified]);
  });
  it.each([true, false])('circles viewersOf withLine=%s: SQL, parameters and response', async withLine => {
    await compare(async (before, query) => {
      query.mockImplementation(async (sql: string) => ({ rows: sql.startsWith('SELECT p.id, p.profile_visibility')
        ? [{ id: 'parent', profile_visibility: 'VERIFIED_COMMUNITY', deceased: false, living_minor: false, show_in_family_line: true }]
        : [{ kind: 'P', a: 'parent', b: 'me' }] }));
      const obj = service(load(circleFile, before), 'FamilyCirclesService', {
        db: { query }, settings: { familyReach: async () => ({ relativesGenerations: 2, lineGenerations: 5 }) },
      });
      return (obj.viewersOf as (...args: unknown[]) => Promise<unknown>)('parent', ['me', 'stranger', 'me'], undefined, { withLine });
    });
  });
  it.each([false, true])('link list allRelations=%s: SQL, parameters and response', async allRelations => {
    await compare(async (before, query) => {
      query.mockImplementation(async () => ({ rows: ['parent', 'child'].map(side => ({
        id: `fictional-${side}-request`, kind: 'sibling', parent_account_id: side === 'parent' ? 'fictional-account' : 'fictional-other',
        proposer_account_id: side === 'parent' ? 'fictional-account' : 'fictional-other',
        parent_person_id: 'fictional-parent', child_person_id: null, created_person_id: null,
        child_account_id: 'fictional-child', child_name: 'Fictional Child', parent_names: { en: 'Fictional Parent' },
        common_parent_names: [null, { en: 'Fictional Shared Parent' }], review_reason: 'fictional-review', status: 'proposed',
        created_at: '2027-01-01T00:00:00Z', updated_at: '2027-01-01T00:00:00Z', expires_at: '2027-02-01T00:00:00Z',
      })) }));
      const obj = service(load(linkFile, before), 'LinkService', { db: { query } });
      return (obj.listMine as (...args: unknown[]) => Promise<unknown>)({ id: 'fictional-account' }, allRelations);
    });
  });
  it.each(['LINE', 'ALERT'] as const)('notice %s: SQL, parameters and relative eligibility', async kind => {
    await compare(async (before, query) => {
      query.mockImplementation(async (sql: string) => ({ rows: sql.startsWith('SELECT p.id FROM user_accounts')
        ? [{ id: 'author-person' }] : [
          { outbox_id: 'notice', post_id: 'post', title: 'Fictional Post', audience: 'EVERYONE', user_id: 'one', person_id: 'one-person', walled: false },
          { outbox_id: 'near-notice', post_id: 'near-post', title: 'Fictional Near Post', audience: 'RELATIVES', user_id: 'two', person_id: 'two-person', walled: false },
          { outbox_id: 'hidden-notice', post_id: 'hidden-post', title: 'Fictional Hidden Post', audience: 'RELATIVES', user_id: 'three', person_id: 'three-person', walled: false },
        ] }));
      return (load(noticeFile, before).postAnswers as (...args: unknown[]) => Promise<unknown>)({ query }, { viewersOf: async () => new Map([['two-person', {}]]) }, 'fictional-author', kind, 'fictional-notice');
    });
  });
  it('community moderation notice predicate retains exact SQL', () => {
    const old = load(noticeFile, true).communityNoticeEligibility as () => string;
    const current = load(noticeFile, false).communityNoticeEligibility as () => string;
    expect(current()).toBe(old());
  });
  it('branch wall: shared SQL exports retain exact default text', () => {
    const before = load(wallFile, true), current = load(wallFile, false);
    for (const name of ['hiddenPersonsSql', 'hiddenEventHostsSql', 'branchMembershipCtes', 'guardedAncestorsSql', 'hiddenChangeSql']) {
      const args = name === 'hiddenChangeSql' ? ['r', '$2', '$3'] : ['$1::uuid'];
      // PARENTS-92 added one key on purpose: the other parent of a child is hidden like any named person.
      const now = (current[name] as (...args: string[]) => string)(...args);
      if (name === 'hiddenChangeSql') expect(now).toContain("'secondParentPersonId'");
      expect(stat122Sql(now).replace(/,\s*'secondParentPersonId'/g, '')).toBe((before[name] as (...args: string[]) => string)(...args));
    }
  });
  it.each([false, true])('branchHidden private=%s: SQL, parameters and returned hidden sets', async walled => {
    await compare(async (before, query) => {
      query.mockImplementation(async (sql: string) => ({ rows: sql.startsWith('SELECT EXISTS(')
        ? [{ found: walled }] : [{ id: 'fictional-hidden-person', account: false }, { id: 'fictional-hidden-account', account: true }] }));
      const exports = load(wallFile, before, { './family-door': {
        ...require('../src/database/repositories/family-door'), connectedPeople: async () => new Map(),
      } });
      return (exports.branchHidden as (...args: unknown[]) => Promise<unknown>)({ query }, 'fictional-reader');
    });
  });
  it.each([undefined, '2027-01-01T00:00:00.000Z|11111111-1111-4111-8111-111111111111'])('inbox list: SQL, parameters, cursor and response (%s)', async cursor => {
    const overrides = {
      '../chat/direct-chat-safety': { eligibleDirectConversationIds: async () => ['fictional-direct'] },
      '../calendar/calendar-eligibility': { ...require('../src/modules/calendar/calendar-eligibility'), syncLateClaimerCalendarInbox: async () => undefined },
      '../community/community-notice-eligibility': { ...require('../src/modules/community/community-notice-eligibility'), postAnswers: async () => new Map() },
      './request-notices': { requestNotices: async () => new Map() },
      './relative-joined-notices': { relativeJoinedTexts: async () => new Map() },
      './asking-notices': { ASKING_ACTIONS: [], askingNotices: async () => new Map() },
    };
    const queries = [jest.fn(), jest.fn()];
    const responses: unknown[] = [];
    for (const [index, before] of [true, false].entries()) {
      const query = queries[index];
      query.mockImplementation(async (sql: string) => ({ rows: sql.startsWith('SELECT count(') ? [{ count: 2 }] : [
        { id: 'fictional-inbox', category: 'WORKFLOW', action: 'CLAIM_APPROVED', message: 'Fictional update', destination: '/claims', created_at: '2027-01-01T00:00:00Z', read_at: null,
          ...(before ? {} : { unread_count: 2 }) },
        { id: 'fictional-older', category: 'WORKFLOW', action: 'CLAIM_APPROVED', message: 'Older update', destination: '/claims', created_at: '2026-12-31T00:00:00Z', read_at: null,
          ...(before ? {} : { unread_count: 2 }) },
      ] }));
      const obj = service(load(inboxFile, before, overrides), 'NotificationInboxService', {
        db: { query, queryPrepared: () => { throw new Error('Inbox must use ordinary parameterised queries'); } },
        // NOTICE-112: behind() now answers with the hidden people as well as the hidden accounts.
        behind: async () => before ? ['fictional-hidden'] : { accounts: ['fictional-hidden'], persons: [] },
        remembranceNames: async () => new Map(),
      });
      responses.push(await runFamilyRequest(() =>
        (obj.list as (...args: unknown[]) => Promise<unknown>)('fictional-reader', '1', cursor)));
    }
    expect(responses[1]).toEqual(responses[0]);
    expect(responses[1]).toMatchObject({ unreadCount: 2, nextCursor: '2027-01-01T00:00:00.000Z|fictional-inbox' });
    expect(queries[0]).toHaveBeenCalledTimes(2);
    expect(queries[1]).toHaveBeenCalledTimes(1);
    const pageParams = ['fictional-reader', cursor ? '2027-01-01T00:00:00.000Z' : null,
      cursor ? '11111111-1111-4111-8111-111111111111' : null, 2,
      ['fictional-direct'], [], ['fictional-hidden']];
    expect(queries[0].mock.calls[0][1]).toEqual(pageParams);
    expect(queries[0].mock.calls[1][1]).toEqual(['fictional-reader', ...pageParams.slice(4)]);
    // One more parameter since NOTICE-112: the lines about a person that stay back, none here.
    expect(queries[1].mock.calls[0][1]).toEqual([...pageParams, []]);
  });
});
