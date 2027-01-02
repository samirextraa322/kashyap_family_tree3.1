import { randomUUID } from 'crypto';
import { readFileSync } from 'fs';
import { join } from 'path';
import { transpileModule, ModuleKind } from 'typescript';
import { accountMinorSql, livingMinorSql } from '../src/common/privacy/known-minor';
import { organizerSeesSql } from '../src/modules/calendar/calendar-audience-presets';
import { FamilyFixture, familyFixture } from './helpers/family-fixture';

interface Originals { circles: string; branch: string; kinshipEdges: string; kinship: string; audience: string; preset: string }
interface Statement { name: string; sql: string; values: unknown[]; ordered?: boolean }
interface CircleBuilders {
  viewerLinksSql(family: string, bounded: boolean): string;
  aroundPersonSql(family: string, bounded: boolean): string;
  severalCircleDataSql(): string;
}
const original = JSON.parse(readFileSync(join(__dirname, 'helpers/stat-122/old-statements.json'), 'utf8')) as Originals;
const source = (path: string) => readFileSync(join(__dirname, '../src', path), 'utf8');
const circlePath = 'modules/genealogy/privacy/family-circles.service.ts';
const branchPath = 'database/repositories/branch-wall.ts';
const kinshipPath = 'modules/genealogy/privacy/kinship-read.ts';
const audiencePath = 'modules/calendar/calendar-audience.service.ts';
const presetPath = 'modules/calendar/calendar-audience-presets.ts';

/** Evaluate the actual SQL templates without exporting private builders just for a test.
 * The snapshots are the pre-repair templates, retained as text independently of production. */
function evaluate<T>(text: string, scope: Record<string, unknown>): T {
  const js = transpileModule(text.replace(/export (const |function )/g, '$1'), { compilerOptions: { module: ModuleKind.CommonJS } }).outputText;
  return new Function(...Object.keys(scope), js)(...Object.values(scope)) as T;
}
function template(text: string, start: string, end: string): string {
  const at = text.indexOf(start);
  if (at < 0 || text.indexOf(end, at) < 0) throw new Error(`SQL template marker missing: ${start}`);
  return text.slice(at, text.indexOf(end, at) + 1);
}
// JSON aggregates in several-place circles are sets, with no SQL ordering contract.
function canonical(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(canonical).sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b)));
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).sort(([a], [b]) => a.localeCompare(b)).map(([key, item]) => [key, canonical(item)]));
  return value;
}
const multiset = (rows: unknown[]) => rows.map(row => JSON.stringify(canonical(row))).sort();

describe('STAT-122 endpoint walks without table statistics (PostgreSQL)', () => {
  let f: FamilyFixture;
  beforeAll(async () => {
    f = await familyFixture('stat_122');
    for (const table of ['persons', 'parent_links', 'spouse_links', 'person_names']) {
      await f.db.query(`ALTER TABLE ${table} SET (autovacuum_enabled = false)`);
    }
    // Deliberately no ANALYZE, planner switches, feature switches or new indexes.
  }, 120000);
  afterAll(async () => { await f?.close(); });

  async function seed(size: number, mixed: boolean) {
    const ids = Array.from({ length: size }, () => randomUUID());
    await f.db.query(`INSERT INTO persons (id,gender,living_status,branch_id,generation,profile_visibility,version)
      SELECT id,'UNKNOWN','DECEASED',$2,1,'PUBLIC',1 FROM unnest($1::uuid[]) t(id)`, [ids, f.branchId]);
    await f.db.query(`INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
      SELECT id,'en','Fictional','STAT','Fictional STAT '||ord,TRUE
      FROM unnest($1::uuid[]) WITH ORDINALITY t(id,ord)`, [ids]);
    // A shallow wide tree keeps the old depth-state walks bounded while exercising many endpoints.
    const children = mixed ? ids.slice(1, -30) : ids.slice(1);
    const parents = children.map((_, i) => ids[i < 20 ? 0 : 1 + (i % 20)]);
    await f.db.query(`INSERT INTO parent_links(parent_id,child_id,parent_type,confidence)
      SELECT a,b,'BIOLOGICAL','VERIFIED' FROM unnest($1::uuid[],$2::uuid[]) t(a,b)`, [parents, children]);
    await f.db.query(`INSERT INTO spouse_links(person_id,spouse_id,status,confidence)
      SELECT a,b,'CURRENT','VERIFIED' FROM unnest($1::uuid[],$2::uuid[]) t(a,b)`,
    [size >= 10000 ? ids.slice(0, 5000) : ids.slice(30, 50), size >= 10000 ? ids.slice(5000) : ids.slice(50, 70)]);
    const family = (await f.db.query<{ family_id: string }>('SELECT family_id FROM persons WHERE id=$1', [ids[0]])).rows[0].family_id;
    for (const [root, privateBranch] of [[ids[0], false], [ids[5], true]] as const) {
      const branch = (await f.db.query<{ id: string }>(`INSERT INTO family_branches(family_id,name_english,is_private)
        VALUES($1,'Fictional STAT Branch',$2) RETURNING id`, [family, privateBranch])).rows[0].id;
      await f.db.query(`INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,TRUE)`, [root, branch, family]);
    }
    if (mixed) {
      // Two paths to the same person; remarriages in both endpoint orientations, current/cancelled/divorced status.
      await f.db.query(`INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES($1,$2,'ADOPTIVE','VERIFIED')`, [ids[2], ids[25]]);
      await f.db.query(`INSERT INTO spouse_links(person_id,spouse_id,status,confidence) VALUES
        ($1,$2,'CURRENT','VERIFIED'),($3,$1,'WIDOWED','VERIFIED'),($1,$4,'CANCELLED','VERIFIED'),
        ($5,$1,'DIVORCED','VERIFIED'),($1,$6,'CURRENT','UNVERIFIED')`, [ids[0], ...ids.slice(-5)]);
      // Spouses outside descent, and their parents/siblings, exercise the circle doors and branch spouse rules.
      await f.db.query(`INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES
        ($1,$2,'BIOLOGICAL','VERIFIED'),($1,$3,'BIOLOGICAL','VERIFIED')`, [ids[280], ids[295], ids[281]]);
      await f.db.query('UPDATE persons SET is_archived=TRUE WHERE id=ANY($1::uuid[])', [ids.slice(70, 80)]);
      await f.db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=ANY($1::uuid[])", [ids.slice(80, 90)]);
      await f.db.query("UPDATE persons SET living_status='LIVING',is_minor_protected=TRUE WHERE id=ANY($1::uuid[])", [ids.slice(90, 100)]);
      await f.db.query("UPDATE parent_links SET confidence='UNVERIFIED' WHERE child_id=ANY($1::uuid[])", [ids.slice(100, 110)]);
    }
    return { ids, family };
  }

  function statements(old: boolean, root: string, family: string): Statement[] {
    const c = source(circlePath);
    const circles = evaluate<CircleBuilders>(`${old ? original.circles : c.slice(c.indexOf('const linksSql'), c.indexOf('interface LinkRow'))}
      ${c.slice(c.indexOf('export function severalCircleDataSql'), c.indexOf('/** Aggregate feed walks'))}
      return {viewerLinksSql,aroundPersonSql,severalCircleDataSql};`, { LINE_PEOPLE_CAP: 20000, livingMinorSql, accountMinorSql });
    const b = source(branchPath);
    const branch = evaluate<(families: string) => string>(`${old ? original.branch : b.slice(b.indexOf('const SURE_PARENT'), b.indexOf('/** One branch graph'))}
      return branchMembershipCtes;`, {});
    const k = source(kinshipPath);
    const kinship = evaluate<string>(`${old ? original.kinshipEdges : ''}\nreturn ${old ? original.kinship : template(k, '`WITH RECURSIVE', '`,\n      [viewerPersonId')};`, {});
    const a = source(audiencePath);
    const visible = evaluate<() => string>(`${a.slice(a.indexOf('const visible='), a.indexOf('interface InvitableRow'))}\nreturn visible;`, { livingMinorSql });
    const viewer = { userId: root, personId: root, roles: [], isVerifiedMember: true };
    const walked: unknown[] = [root, 500];
    const walkParams: unknown[] = [[root], true, root, 500];
    const scope = { visible, visibleSql: visible(), organizerSeesSql, viewer, walked, walkParams, params: { sourceFamilyId: family }, MAX_DESCENDANT_DEPTH: 12 };
    const audience = evaluate<string>(`return ${old ? original.audience : template(a, '`WITH RECURSIVE walk(id)', '`,walked)).rows')};`, scope);
    const p = source(presetPath);
    const preset = evaluate<string>(`return ${old ? original.preset : template(p, '`WITH RECURSIVE walk(id, depth)', '`,\n        walkParams,')};`, scope);
    const result: Statement[] = [];
    for (const bounded of [false, true]) {
      result.push({ name: `viewer circles bounded=${bounded}`, sql: circles.viewerLinksSql(`'${family}'::uuid`, bounded), values: [root, 4, 2, true] });
      result.push({ name: `reverse circles bounded=${bounded}`, sql: circles.aroundPersonSql(`'${family}'::uuid`, bounded), values: [root, 4] });
    }
    result.push({ name: 'several-place circles', sql: `SELECT circle.* FROM
      (SELECT $1::uuid AS person_id,$2::uuid AS family_id) m
      CROSS JOIN (SELECT 2 AS relatives_generations,4 AS line_generations) reach
      CROSS JOIN LATERAL (${circles.severalCircleDataSql()}) circle`, values: [root, family] });
    result.push({ name: 'branch membership', sql: `WITH RECURSIVE ${branch(`'${family}'::uuid`)} SELECT * FROM bmembers`, values: [] });
    result.push({ name: 'kinship distance', sql: kinship, values: [root, 4, 5000], ordered: true });
    result.push({ name: 'descendant audience', sql: audience, values: walked });
    result.push({ name: 'preset descendant audience', sql: preset, values: walkParams, ordered: true });
    return result;
  }

  it('STAT-122 each repaired statement avoids sequential scans of edge tables for 10,000 fictional people', async () => {
    const { ids, family } = await seed(10000, false);
    for (const statement of statements(false, ids[0], family)) {
      const plan = await f.db.query<Record<string, string>>(`EXPLAIN ${statement.sql}`, statement.values);
      expect({ statement: statement.name, plan: plan.rows.map(r => r['QUERY PLAN']).join('\n') }).toEqual({
        statement: statement.name, plan: expect.not.stringMatching(/Seq Scan on (parent_links|spouse_links)/),
      });
    }
  }, 60000);

  it('STAT-122 preserves sorted multisets and caller ordering on 300 mixed fictional people', async () => {
    const { ids, family } = await seed(300, true);
    // Include an archived anchor, a private anchor, a minor and an unknown anchor as well as the main root.
    for (const root of [ids[0], ids[5], ids[75], ids[85], ids[95], randomUUID()]) {
      const before = statements(true, root, family);
      const after = statements(false, root, family);
      for (let i = 0; i < before.length; i++) {
        const oldRows = (await f.db.query(before[i].sql, before[i].values)).rows;
        const newRows = (await f.db.query(after[i].sql, after[i].values)).rows;
        expect({ statement: after[i].name, rows: multiset(newRows) }).toEqual({ statement: before[i].name, rows: multiset(oldRows) });
        if (after[i].ordered) expect(newRows).toEqual(oldRows);
      }
    }
  }, 120000);
});
