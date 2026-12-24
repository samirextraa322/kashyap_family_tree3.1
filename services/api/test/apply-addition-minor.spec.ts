import { Role } from '@kashyap/contracts';
import type { PoolClient } from 'pg';
import { applyAddition } from '../src/modules/change-requests/apply-addition';
import type { GenealogyLinkRepository } from '../src/database/repositories/genealogy-link.repository';

function mockClient() {
  const inserts: Array<{ sql: string; params: unknown[] }> = [];
  const client = {
    query: jest.fn(async (sql: string, params: unknown[] = []) => {
      if (sql.includes('INSERT INTO persons')) {
        inserts.push({ sql, params });
        return { rows: [{ id: 'child-new-id', branch_id: 'branch-1' }] };
      }
      if (sql.includes('SELECT branch_id FROM persons')) {
        return { rows: [{ branch_id: 'branch-1' }] };
      }
      return { rows: [], rowCount: 1 };
    }),
  } as unknown as PoolClient;
  const linkRepo = {
    checkWouldCreateCycle: jest.fn().mockResolvedValue(false),
  } as unknown as GenealogyLinkRepository;
  return { client, linkRepo, inserts };
}

const adminActor = {
  id: 'admin-1',
  roles: [Role.SUPER_ADMIN],
  roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: 'branch-1' }],
};

describe('applyAddition minor protection on admin approval (SAFE-GAPS #1)', () => {
  it('marks a living child without a birth date as protected', async () => {
    const { client, linkRepo, inserts } = mockClient();
    await applyAddition(client, linkRepo, {
      requestType: 'ADD_CHILD',
      changes: { primaryNameEnglish: 'No Date Child', gender: 'FEMALE', livingStatus: 'LIVING' },
      targetPerson: { id: 'parent-1', branch_id: 'branch-1', generation: 1 },
      changeRequestId: 'gcr-1',
      actor: adminActor,
    });
    expect(inserts).toHaveLength(1);
    expect(inserts[0].params[11]).toBe(true);
  });

  it('marks a child with omitted livingStatus and omitted birth date as protected', async () => {
    const { client, linkRepo, inserts } = mockClient();
    await applyAddition(client, linkRepo, {
      requestType: 'ADD_CHILD',
      changes: { primaryNameEnglish: 'Default Status Child' },
      targetPerson: { id: 'parent-1', branch_id: 'branch-1', generation: 1 },
      changeRequestId: 'gcr-2',
      actor: adminActor,
    });
    expect(inserts).toHaveLength(1);
    expect(inserts[0].params[11]).toBe(true);
  });

  it('marks a child with an under-18 BS birth date as protected', async () => {
    const { client, linkRepo, inserts } = mockClient();
    await applyAddition(client, linkRepo, {
      requestType: 'ADD_CHILD',
      changes: { primaryNameEnglish: 'Young BS Child', birthDateBs: '2075-01-01' },
      targetPerson: { id: 'parent-1', branch_id: 'branch-1', generation: 1 },
      changeRequestId: 'gcr-3',
      actor: adminActor,
    });
    expect(inserts).toHaveLength(1);
    expect(inserts[0].params[11]).toBe(true);
  });

  it('leaves a child with an adult AD birth date unprotected', async () => {
    const { client, linkRepo, inserts } = mockClient();
    await applyAddition(client, linkRepo, {
      requestType: 'ADD_CHILD',
      changes: { primaryNameEnglish: 'Adult Child', birthDateAd: '1990-01-01' },
      targetPerson: { id: 'parent-1', branch_id: 'branch-1', generation: 1 },
      changeRequestId: 'gcr-4',
      actor: adminActor,
    });
    expect(inserts).toHaveLength(1);
    expect(inserts[0].params[11]).toBe(false);
  });

  it('leaves a deceased child without a birth date unprotected', async () => {
    const { client, linkRepo, inserts } = mockClient();
    await applyAddition(client, linkRepo, {
      requestType: 'ADD_CHILD',
      changes: { primaryNameEnglish: 'Deceased Child', livingStatus: 'DECEASED' },
      targetPerson: { id: 'parent-1', branch_id: 'branch-1', generation: 1 },
      changeRequestId: 'gcr-5',
      actor: adminActor,
    });
    expect(inserts).toHaveLength(1);
    expect(inserts[0].params[11]).toBe(false);
  });

  it('marks a new child added via ADD_PARENT_LINK with isChild=true as protected when undated', async () => {
    const { client, linkRepo, inserts } = mockClient();
    await applyAddition(client, linkRepo, {
      requestType: 'ADD_PARENT_LINK',
      changes: { primaryNameEnglish: 'Link Child', isChild: true },
      targetPerson: { id: 'parent-1', branch_id: 'branch-1', generation: 1 },
      changeRequestId: 'gcr-6',
      actor: adminActor,
    });
    expect(inserts).toHaveLength(1);
    expect(inserts[0].params[11]).toBe(true);
  });

  it('does not mark an undated parent added via ADD_PARENT as minor protected', async () => {
    const { client, linkRepo, inserts } = mockClient();
    await applyAddition(client, linkRepo, {
      requestType: 'ADD_PARENT',
      changes: { primaryNameEnglish: 'Undated Parent' },
      targetPerson: { id: 'child-1', branch_id: 'branch-1', generation: 2 },
      changeRequestId: 'gcr-7',
      actor: adminActor,
    });
    expect(inserts).toHaveLength(1);
    expect(inserts[0].params[11]).toBe(false);
  });
});
