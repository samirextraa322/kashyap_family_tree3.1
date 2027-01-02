import type { PoolClient } from 'pg';
import { Role } from '@kashyap/contracts';
import type { GenealogyLinkRepository } from '../src/database/repositories/genealogy-link.repository';
import { applyAddition } from '../src/modules/change-requests/apply-addition';
import { assertSecondParent } from '../src/modules/change-requests/second-parent';
import { validateProposal } from '../src/modules/change-requests/proposal-validation';
import { namesHidden } from '../src/database/repositories/branch-wall';

const first = '10000000-0000-4000-8000-000000000001';
const second = '10000000-0000-4000-8000-000000000002';
const child = '10000000-0000-4000-8000-000000000003';
function fixture(options: { missing?: boolean; differentFamily?: boolean; spouseRemoved?: boolean; third?: boolean; cycle?: boolean } = {}) {
  const writes: unknown[][] = [];
  const query = jest.fn(async (sql: string, params: unknown[] = []) => {
    // Inserts first: they hold a family sub-select that reads like the lookups below.
    if (sql.includes('INSERT INTO persons')) return { rows: [{ id: child }] };
    if (sql.includes('INSERT INTO parent_links')) { writes.push(params); return { rows: [] }; }
    if (sql.includes('SELECT id, family_id FROM persons p')) return { rows: options.missing ? [] : [
      { id: first, family_id: 'family' }, { id: second, family_id: options.differentFamily ? 'other' : 'family' },
    ] };
    if (sql.includes('SELECT id FROM spouse_links')) return { rows: options.spouseRemoved ? [] : [{ id: 'spouse' }] };
    if (sql.includes('SELECT family_id FROM persons')) return { rows: [{ family_id: 'family' }] };
    if (sql.includes('SELECT parent_id FROM parent_links')) return { rows: options.third ? [{ parent_id: 'third' }] : [] };
    if (sql.includes('SELECT branch_id FROM persons')) return { rows: [{ branch_id: 'branch' }] };
    return { rows: [] };
  });
  const cycle = jest.fn().mockResolvedValue(options.cycle ?? false);
  return { client: { query } as unknown as PoolClient, query, writes,
    links: { checkWouldCreateCycle: cycle } as unknown as GenealogyLinkRepository, cycle };
}
const input = (secondParentPersonId?: string) => ({
  requestType: 'ADD_CHILD', changes: { primaryNameEnglish: 'Fictional Child', secondParentPersonId },
  targetPerson: { id: first, branch_id: 'branch', generation: 1 }, changeRequestId: 'request',
  actor: { id: 'reviewer', roles: [Role.SUPER_ADMIN] },
});

describe('PARENTS-92 explicit second parent', () => {
  it('makes both links in the caller transaction', async () => {
    const f = fixture();
    expect(await applyAddition(f.client, f.links, input(second))).toBe(child);
    expect(f.writes.map((p) => p.slice(0, 2))).toEqual([[first, child], [second, child]]);
  });
  it('keeps an old app without the field at one parent and no extra check', async () => {
    const f = fixture();
    await applyAddition(f.client, f.links, input());
    expect(f.writes.map((p) => p.slice(0, 2))).toEqual([[first, child]]);
    expect(f.query.mock.calls.some(([sql]) => sql.includes('FROM spouse_links'))).toBe(false);
  });
  it.each([
    { missing: true }, { differentFamily: true }, { spouseRemoved: true }, { third: true }, { cycle: true },
  ])('refuses unavailable, another family, removed spouse, third parent or loop: %j', async (options) => {
    const f = fixture(options);
    await expect(applyAddition(f.client, f.links, {
      ...input(second), changes: { childPersonId: child, secondParentPersonId: second },
    })).rejects.toMatchObject({
      response: { errorCode: options.third ? 'CHILD_HAS_TWO_PARENTS' : 'SECOND_PARENT_UNAVAILABLE' },
    });
    expect(f.writes).toEqual([]);
  });
  it('rechecks the spouse edge at application after a valid submission', async () => {
    const f = fixture();
    await assertSecondParent(f.client, f.links, first, { secondParentPersonId: second });
    const removed = fixture({ spouseRemoved: true });
    await expect(applyAddition(removed.client, removed.links, input(second))).rejects.toThrow();
    expect(removed.writes).toEqual([]);
  });
  it('checks the shape without treating a selected parent as an existing child', () => {
    expect(() => validateProposal('ADD_CHILD', first, { secondParentPersonId: second })).toThrow('name is required');
    expect(() => validateProposal('ADD_CHILD', first, { primaryNameEnglish: 'Fictional Child', secondParentPersonId: 'bad' })).toThrow('person ID');
    expect(() => validateProposal('EDIT_PERSON', first, { secondParentPersonId: second })).toThrow('only supported');
  });
});

describe('PARENTS-92 private branches', () => {
  it('treats the other parent like any other named person behind a private branch', () => {
    expect(namesHidden(
      { requester_user_id: 'asker', target_person_id: first, proposed_changes: { secondParentPersonId: second } },
      { persons: [second], accounts: [] } as never,
    )).toBe(true);
  });
});
